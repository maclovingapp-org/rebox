import AppKit
import Network
import Observation
import ReboxCore
import SwiftUI
import UserNotifications

/// Ties the mail to the app: windows, commands and automatic syncing.
@MainActor
@Observable
public final class AppState {
    public let model: MailModel
    public private(set) var composers: [UUID: Composer] = [:]
    public var isAddingAccount = false
    /// Changes when ⌘F is pressed.
    public private(set) var findRequests = 0
    @ObservationIgnored public var showComposer: ((UUID) -> Void)?
    @ObservationIgnored public var showMain: (() -> Void)?
    @ObservationIgnored private var scheduler: SyncScheduler?
    @ObservationIgnored private let notifier = Notifier()

    public init(model: MailModel) { self.model = model }

    /// Loads local mail and starts syncing. Runs once.
    public func start() async {
        guard scheduler == nil else { return }
        let scheduler = SyncScheduler(model: model)
        self.scheduler = scheduler
        await model.load()
        model.onArrival = { [notifier, weak model] threads in
            guard let model else { return }
            notifier.announce(threads, model: model)
        }
        notifier.open = { [weak self] key in self?.reveal(key) }
        notifier.start()
        scheduler.start()
    }

    /// Shows a thread, from its notification.
    private func reveal(_ key: ItemKey) {
        NSApp.activate()
        showMain?()
        model.search = ""
        guard let thread = model.threads[key] else { return }
        model.mailbox = .inbox(ItemKey(account: key.account, id: thread.inboxID))
        model.inboxView = .folder(thread.folder)
        model.selection = [.thread(key)]
    }

    /// Automatic checks every few seconds stay quiet; only a first sync or one that was asked for shows progress.
    var showsSyncing: Bool { model.isSyncing && (isSyncingNow || model.lastSync == nil) }
    private var isSyncingNow = false

    public func syncNow() {
        model.syncAll(full: true)
        isSyncingNow = true
        Task {
            await model.waitForSync()
            isSyncingNow = false
        }
    }
    public func find() { findRequests += 1 }

    // MARK: Composing

    private var signature: String { UserDefaults.standard.string(forKey: Prefs.signature) ?? "" }

    private func show(_ composer: Composer) {
        composers[composer.id] = composer
        showComposer?(composer.id)
    }

    public func close(_ composer: Composer) { composers[composer.id] = nil }
    /// Whether quitting now would lose something.
    public var hasUnsentMessages: Bool { composers.values.contains { $0.isDirty || $0.isSending } }

    public var canCompose: Bool { !model.senders.isEmpty }
    public func compose(to: String = "") { if canCompose { show(.new(model, to: to, signature: signature)) } }
    public func edit(_ draft: Draft) { show(.edit(model, draft: draft)) }

    /// The one selected thread or email, if just one is.
    public var selected: ItemID? { model.selection.count == 1 ? model.selection.first : nil }

    /// The message Reply answers: the latest received one, or the latest if none was.
    private func answered(_ key: ItemKey) -> (MailThread, ThreadMessage)? {
        guard let thread = model.threads[key], let messages = model.messages[key], let last = messages.last else { return nil }
        return (thread, messages.last { $0.direction == .inbound } ?? last)
    }

    public var canReply: Bool {
        switch selected {
        case let .thread(key): model.messages[key]?.isEmpty == false
        case let .email(key): model.bodies[key] != nil
        default: false
        }
    }

    public func reply(all: Bool = false) {
        switch selected {
        case let .thread(key):
            if let (thread, message) = answered(key) { reply(to: message, in: thread, all: all) }
        case let .email(key):
            if let email = model.emails[key] { show(.reply(model, email: email, body: model.bodies[key], signature: signature)) }
        default: break
        }
    }

    public func reply(to message: ThreadMessage, in thread: MailThread, all: Bool) {
        show(.reply(model, thread: thread, message: message, all: all, signature: signature))
    }

    public func forward() {
        switch selected {
        case let .thread(key):
            if let thread = model.threads[key], let last = model.messages[key]?.last { forward(last, in: thread) }
        case let .email(key):
            if let email = model.emails[key] { show(.forward(model, email: email, body: model.bodies[key], signature: signature)) }
        default: break
        }
    }

    public func forward(_ message: ThreadMessage, in thread: MailThread) {
        show(.forward(model, thread: thread, message: message, signature: signature))
    }

    // MARK: Attachments

    public func save(_ attachment: Attachment, email: String, received: Bool, account: UUID) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = attachment.displayName.replacingOccurrences(of: "/", with: "-")
        Task {
            guard await panel.begin() == .OK, let url = panel.url else { return }
            do {
                let data = try await model.download(attachment, email: email, received: received, account: account)
                try data.write(to: url, options: .atomic)
            } catch { model.report(error) }
        }
    }
}

/// Keeps mail current: every few seconds while Rebox is in use, less often in the background, and right away
/// after waking, reconnecting or switching back to the app.
@MainActor
final class SyncScheduler {
    private let model: MailModel
    private var loop: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private let path = NWPathMonitor()
    private var isOnline = true
    private var activity: NSObjectProtocol?
    private var lastFull = Date.distantPast

    init(model: MailModel) { self.model = model }

    func start() {
        // Without this, App Nap would delay background checks by minutes.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Checking for new mail")
        observe(NotificationCenter.default, NSApplication.didBecomeActiveNotification)
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification)
        path.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                let returned = online && !self.isOnline
                self.isOnline = online
                if returned { self.restart() }
            }
        }
        path.start(queue: .main)
        restart()
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name) {
        observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restart() }
        })
    }

    /// Checks now, then keeps checking.
    private func restart() {
        loop?.cancel()
        loop = Task { [weak self] in
            var first = true
            while !Task.isCancelled {
                guard let self else { return }
                let interval = self.interval
                // "Manually" still checks once at launch, but not on every return to the app.
                if self.isOnline, interval != nil || (first && self.lastFull == .distantPast) { self.check() }
                first = false
                try? await Task.sleep(for: .seconds(interval ?? 5), tolerance: .seconds(0.5))
            }
        }
    }

    private func check() {
        let fullEvery: TimeInterval = NSApp.isActive ? 60 : 300
        let full = Date().timeIntervalSince(lastFull) >= fullEvery
        if full { lastFull = Date() }
        model.syncAll(full: full)
    }

    /// Seconds until the next check, or `nil` when there's no automatic syncing right now.
    private var interval: Double? {
        let defaults = UserDefaults.standard
        let chosen = defaults.double(forKey: Prefs.syncInterval)
        guard chosen > 0 else { return nil }
        if !NSApp.isActive, !defaults.bool(forKey: Prefs.backgroundSync) { return nil }
        var seconds = NSApp.isActive ? chosen : max(chosen, 30)
        // Ease off while every account is failing.
        let states = model.accounts.map { model.status[$0.id]?.error != nil }
        if !states.isEmpty, states.allSatisfy({ $0 }) { seconds = max(seconds, 60) }
        return seconds
    }
}

@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var open: ((ItemKey) -> Void)?
    private var isStarted = false

    func start() {
        // Notifications need a real app bundle.
        guard Bundle.main.bundleIdentifier != nil else { return }
        isStarted = true
        UNUserNotificationCenter.current().delegate = self
    }

    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func announce(_ threads: [MailThread], model: MailModel) {
        guard isStarted, UserDefaults.standard.bool(forKey: Prefs.notifications) else { return }
        for thread in threads.prefix(5) {
            let content = UNMutableNotificationContent()
            content.title = thread.from.map { MailAddress($0).displayName } ?? "New message"
            content.subtitle = thread.subject ?? "No subject"
            if let inbox = model.inbox(of: thread) { content.body = "To \(inbox.emailAddress)" }
            content.sound = .default
            content.threadIdentifier = thread.inboxID
            content.userInfo = ["account": thread.account.uuidString, "thread": thread.id]
            let request = UNNotificationRequest(identifier: "\(thread.account) \(thread.id)", content: content, trigger: nil)
            Task { _ = await Self.requestPermission(); try? await UNUserNotificationCenter.current().add(request) }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let account = (info["account"] as? String).flatMap(UUID.init), let thread = info["thread"] as? String else { return }
        await MainActor.run { open?(ItemKey(account: account, id: thread)) }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}
