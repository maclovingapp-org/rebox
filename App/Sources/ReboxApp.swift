import AppKit
import MaclovingKit
import MaclovingOnboarding
import ReboxCore
import ReboxUI
import SwiftUI

@main
struct ReboxApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    /// Nil in check runs, which must never look for updates.
    private let macloving = CheckRun.isActive ? nil : Macloving(appSlug: "rebox")

    var body: some Scene {
        let state = delegate.state
        Window("Rebox", id: "main") {
            MainWindow().environment(state)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1240, height: 780)
        .defaultLaunchBehavior(CheckRun.isActive ? .suppressed : .automatic)
        .commands {
            if let macloving { MaclovingCommands(macloving: macloving) }
            ReboxCommands(state: state)
            MaclovingOnboardingCommand(style: Onboarding.style, pages: { Onboarding.pages(state) })
        }

        WindowGroup("Message", id: "compose", for: UUID.self) { $id in
            ComposeWindow(id: id).environment(state)
        }
        .defaultSize(width: 680, height: 620)
        .restorationBehavior(.disabled)
        .commandsRemoved()

        Settings {
            SettingsView().environment(state)
        }
    }
}

private struct MainWindow: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        MainView()
            .maclovingOnboarding(style: Onboarding.style, pages: { Onboarding.pages(state) })
            .onAppear {
                state.showComposer = { openWindow(id: "compose", value: $0) }
                state.showMain = { openWindow(id: "main") }
            }
    }
}

private struct ComposeWindow: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let id: UUID?

    var body: some View {
        if let id, let composer = state.composers[id] {
            ComposeView(composer: composer)
        } else {
            Color.clear.onAppear { dismiss() }
        }
    }
}

@MainActor
enum Onboarding {
    /// Rebox's own look: flat grey, orange and mono labels.
    static var style: OnboardingStyle {
        var style = OnboardingStyle()
        style.titleFont = .system(size: 24, weight: .semibold)
        style.messageFont = .regular
        style.itemTitleFont = .strong
        style.bodyFont = .small
        style.noteFont = .small
        style.keyFont = .heading
        style.primaryText = Palette.ink
        style.secondaryText = Palette.secondary
        style.accent = Palette.accent
        style.groupBackground = Palette.surface
        style.separator = Palette.hairline
        style.cornerRadius = 2
        style.background = AnyView(Palette.ground)
        style.primaryButton = OnboardingButtonStyle(FlatButtonStyle(.primary))
        style.secondaryButton = OnboardingButtonStyle(FlatButtonStyle())
        return style
    }

    static func pages(_ state: AppState) -> [OnboardingPage] {
        [
            .welcome(title: "Welcome to Rebox", message: "Read and answer your Resend email on your Mac.", items: [
                OnboardingItem(symbol: "tray.2", title: "All your inboxes", detail: "Every inbox from every Resend account, in one list."),
                OnboardingItem(symbol: "envelope.stack", title: "All emails", detail: "Everything your team sent or received, with delivery status."),
                OnboardingItem(symbol: "arrow.triangle.2.circlepath", title: "Always current", detail: "Rebox checks for mail every few seconds."),
            ]),
            .custom(id: "account", title: "Connect Resend", message: "An API key from Resend lets Rebox read and send your mail.", symbol: OnboardingSymbol("key.fill"), content: {
                OnboardingAccounts().environment(state)
            }),
            .done(title: "You’re Ready", message: "Press ⌘N to write a message, or ⇧⌘N to check for mail now.", items: [
                OnboardingItem(symbol: "gearshape", title: "Add more accounts", detail: "Choose Rebox > Settings, then Accounts."),
            ], finishTitle: "Open Inbox"),
        ]
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state: AppState

    override init() {
        Prefs.register()
        let folder = URL.applicationSupportDirectory.appending(path: "Rebox", directoryHint: .isDirectory)
        state = AppState(model: MailModel(store: MailStore(url: folder.appending(path: "Mail.sqlite"))))
        super.init()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        if CheckRun.isActive { NSApp.setActivationPolicy(.prohibited) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if CheckRun.isActive { CheckRun.start(state); return }
        Task { await state.start() }
        Task { [state] in
            for await unread in Observations({ state.model.totalUnread }) { Self.showBadge(unread) }
        }
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { Self.showBadge(self.state.model.totalUnread) } }
        }
    }

    private static func showBadge(_ unread: Int) {
        let label = unread > 0 && UserDefaults.standard.bool(forKey: Prefs.dockBadge) ? unread.formatted() : nil
        if NSApp.dockTile.badgeLabel != label { NSApp.dockTile.badgeLabel = label }
    }

    // Closing the window leaves Rebox running, so new mail is still announced.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard state.hasUnsentMessages else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Quit without sending your message?"
        alert.informativeText = "What you’ve written hasn’t been sent or saved."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Quit Anyway").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}

/// Writes pictures of the onboarding without showing anything, for `script/check_app.sh`. Debug builds only.
@MainActor
enum CheckRun {
    #if DEBUG
    nonisolated static let isActive = CommandLine.arguments.contains("-ReboxSnapshots")

    static func start(_ state: AppState) {
        Task {
            do {
                let folder = URL(filePath: UserDefaults.standard.string(forKey: "ReboxSnapshots") ?? "")
                let files = try MaclovingOnboarding.writeSnapshots(style: Onboarding.style, to: folder, pages: { Onboarding.pages(state) })
                print("Wrote \(files.count) pictures")
                exit(0)
            } catch {
                print("FAIL \(error)")
                exit(1)
            }
        }
    }
    #else
    nonisolated static let isActive = false
    static func start(_ state: AppState) {}
    #endif
}
