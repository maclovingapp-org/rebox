// Renders Rebox's screens to PNG files with made-up mail, without showing a window or taking focus.
//   swift run ReboxSnapshots <folder> [app icon.png]
import AppKit
import ReboxCore
import ReboxSamples
@testable import ReboxUI
import SwiftUI

let folder = URL(filePath: CommandLine.arguments.dropFirst().first ?? "snapshots")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
NSApplication.shared.setActivationPolicy(.prohibited)
Prefs.register()
if CommandLine.arguments.count > 2 { NSApp.applicationIconImage = NSImage(contentsOfFile: CommandLine.arguments[2]) }

/// Draws as the active window without ever being on screen.
final class ActiveWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

@MainActor
func sample() async throws -> AppState {
    func ago(_ minutes: Double) -> Date { Date(timeIntervalSinceNow: -minutes * 60) }
    let urgent = InboxLabel(id: "l1", name: "Urgent", color: "#E5484D"), billing = InboxLabel(id: "l2", name: "Billing", color: "#3E63DD")
    func thread(_ id: String, _ inbox: String, _ from: String, _ subject: String, _ minutes: Double, read: Bool = true, count: Int = 1, labels: [InboxLabel] = [], file: Bool = false, folder: Folder = .inbox) -> MailThread {
        MailThread(id: id, subject: subject, from: from, to: ["support@northwind.example"], labels: labels, emailCount: count, hasAttachment: file, read: read, receivedAt: ago(minutes), folder: folder, account: UUID(), inboxID: inbox)
    }
    func message(_ id: String, _ from: String, _ text: String, _ minutes: Double, out: Bool = false, files: [Attachment] = []) -> ThreadMessage {
        ThreadMessage(id: id, direction: out ? .outbound : .inbound, from: from, to: [out ? "Maya Chen <maya@lumen.example>" : "support@northwind.example"], subject: "", html: nil, text: text, attachments: files, receivedAt: ago(minutes))
    }
    let one = FakeResend(), two = FakeResend()
    one.labelList = [urgent, billing]
    one.inboxList = [Inbox(id: "i1", name: "Support", emailAddress: "support@northwind.example", unread: 2), Inbox(id: "i2", name: "Billing", emailAddress: "billing@northwind.example", unread: 1)]
    two.inboxList = [Inbox(id: "i3", emailAddress: "hello@harborlight.example", unread: 0)]
    one.threadList = [
        thread("a", "i1", "Maya Chen <maya@lumen.example>", "Export stops at 500 rows", 4, read: false, count: 3, labels: [urgent], file: true),
        thread("b", "i2", "Jonas Weber <jonas@fjord.example>", "Question about our October invoice", 38, read: false, labels: [billing]),
        thread("c", "i1", "Priya Nair <priya@atlas.example>", "Can we add two more seats?", 95, read: false),
        thread("d", "i1", "Tom Okafor <tom@brightside.example>", "Thanks, that fixed it", 60 * 5, count: 4),
        thread("f", "i2", "Elena Rossi <elena@verde.example>", "Change of billing address", 60 * 30, labels: [billing, urgent], file: true),
        thread("g", "i1", "Sam Whitfield <sam@cobalt.example>", "Feature request: scheduled reports with a rather long subject line that has to be cut off", 60 * 52),
        thread("x", "i1", "Sofia Duarte <sofia@mar.example>", "Old question", 60 * 90, folder: .archive),
    ]
    two.threadList = [thread("e", "i3", "Hana Ito <hana@kumo.example>", "Photos for the spring menu", 60 * 26, count: 2, file: true)]
    one.messageLists = [
        "a": [
            message("m1", "Maya Chen <maya@lumen.example>", "Hi,\n\nWhen I export our customer list, the file always stops at 500 rows. We have about 1,200. Is there a limit?\n\nMaya", 60 * 3),
            message("m2", "Support <support@northwind.example>", "Hi Maya,\n\nThere shouldn’t be. Could you send us the file you get, and tell us which browser you’re using?\n\nAlex, Northwind Support", 60 * 2, out: true),
            message("m3", "Maya Chen <maya@lumen.example>", "Of course, it’s attached. I’m using Safari, but a colleague sees the same in Chrome.\n\nWe need the full list for a mailing on Friday, so a workaround would help too: https://lumen.example/status\n\nThanks,\nMaya", 4,
                    files: [Attachment(id: "f1", filename: "customers-export.csv", size: 48_200, contentType: "text/csv"), Attachment(id: "f2", filename: "Screenshot.png", size: 812_000, contentType: "image/png")]),
        ],
        "b": [message("n1", "Jonas Weber <jonas@fjord.example>", "Our October invoice lists five seats, but we only have four. Could you check?", 38)],
        "c": [message("o1", "Priya Nair <priya@atlas.example>", "We’re growing! Please add two seats from the first of the month.", 95)],
        "d": [message("p1", "Tom Okafor <tom@brightside.example>", "Works perfectly now. Appreciate the quick help.", 300)],
        "f": [message("q1", "Elena Rossi <elena@verde.example>", "Please use the attached address from now on.", 1800)],
        "g": [message("r1", "Sam Whitfield <sam@cobalt.example>", "It would help us a lot if reports could be sent every Monday.", 3000)],
    ]
    two.messageLists = ["e": [message("s1", "Hana Ito <hana@kumo.example>", "Here are the first twelve. The rest follow tomorrow.", 1560)]]
    func email(_ id: String, _ from: String, _ to: String, _ subject: String, _ minutes: Double, _ event: String?) -> LogEmail {
        LogEmail(id: id, direction: event == nil ? .received : .sent, from: from, to: [to], subject: subject, createdAt: ago(minutes), lastEvent: event, account: UUID())
    }
    one.emailList = [
        email("e1", "Northwind <no-reply@northwind.example>", "maya@lumen.example", "Your weekly summary", 2, "delivered"),
        email("e2", "Maya Chen <maya@lumen.example>", "support@northwind.example", "Re: Export stops at 500 rows", 4, nil),
        email("e3", "Northwind <no-reply@northwind.example>", "old@nowhere.example", "Confirm your address", 20, "bounced"),
        email("e4", "Northwind <no-reply@northwind.example>", "jonas@fjord.example", "Receipt 2041", 41, "opened"),
        email("e5", "Northwind <no-reply@northwind.example>", "priya@atlas.example", "Maintenance on Sunday", 70, "scheduled"),
        email("e6", "Northwind <no-reply@northwind.example>", "sam@cobalt.example", "Reset your password", 60 * 8, "delivery_delayed"),
    ]
    one.bodyList = ["e1": EmailBody(html: nil, text: "Hello Maya,\n\nThis week your team finished 42 tasks, 8 more than last week.\n\nNorthwind")]
    let model = MailModel(store: MailStore(url: nil), keys: MemoryKeyStore(), defaults: MemoryDefaults()) { $0 == "re_northwind" ? one : two }
    try await model.addAccount(name: "Northwind", key: "re_northwind")
    try await model.addAccount(name: "Harbor Light", key: "re_harborlight")
    await model.waitForSync()
    return AppState(model: model)
}

@MainActor
func shoot(_ name: String, size: CGSize, _ view: some View, dark: Bool, wait: Double = 0.8) async {
    let host = NSHostingView(rootView: view.snapshotMode().environment(\.colorScheme, dark ? .dark : .light).environment(\.appearsActive, true).frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)))
    host.frame = CGRect(origin: .zero, size: size)
    // Never ordered in, so nothing appears on screen.
    let window = ActiveWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    try? await Task.sleep(for: .seconds(wait))
    host.layoutSubtreeIfNeeded()
    guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
    host.cacheDisplay(in: host.bounds, to: bitmap)
    try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "\(name)-\(dark ? "dark" : "light").png"))
}

let state = try await sample()
let model = state.model
let key = model.threads.keys.first { $0.id == "a" }!
let main = CGSize(width: 1240, height: 780)
for dark in [false, true] {
    model.mailbox = .folder(.inbox)
    model.selection = [.thread(key)]
    await model.open(key)
    await shoot("inbox", size: main, MainView().environment(state), dark: dark)
    await shoot("inbox-small", size: CGSize(width: 1000, height: 560), MainView().environment(state), dark: dark)
    model.selection = []
    model.mailbox = .emails(account: nil, direction: nil)
    let email = model.emails.keys.first { $0.id == "e1" }!
    model.selection = [.email(email)]
    await model.openEmail(email)
    await shoot("emails", size: main, MainView().environment(state), dark: dark)
    model.mailbox = .inbox(ItemKey(account: model.accounts[0].id, id: "i1"))
    await shoot("one-inbox", size: main, MainView().environment(state), dark: dark)
    await shoot("compose", size: CGSize(width: 680, height: 560), ComposeView(composer: .reply(model, thread: model.threads[key]!, message: model.messages[key]!.last!, all: false, signature: "Alex\nNorthwind Support")).environment(state), dark: dark)
    await shoot("compose-new", size: CGSize(width: 680, height: 560), ComposeView(composer: .new(model)).environment(state), dark: dark)
    for page in SettingsView.Page.allCases { await shoot("settings-\(page.rawValue)", size: CGSize(width: 760, height: 500), SettingsView(pageNamed: page.rawValue).environment(state), dark: dark) }
    let empty = AppState(model: MailModel(store: MailStore(url: nil), keys: MemoryKeyStore(), defaults: MemoryDefaults()))
    await shoot("empty", size: main, MainView().environment(empty), dark: dark)
    await shoot("add-account", size: CGSize(width: 440, height: 340), AddAccountView().environment(empty), dark: dark)
}
