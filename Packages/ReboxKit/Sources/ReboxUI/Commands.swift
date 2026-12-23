import ReboxCore
import SwiftUI

extension FocusedValues {
    @Entry var isMailWindow: Bool?
}

public struct ReboxCommands: Commands {
    let state: AppState
    // Message commands act on the mail window only, never while a message is being written.
    @FocusedValue(\.isMailWindow) private var isMailWindow

    public init(state: AppState) { self.state = state }

    public var body: some Commands {
        let model = state.model
        CommandGroup(replacing: .newItem) {
            Button("New Message") { state.compose() }.keyboardShortcut("n").disabled(!state.canCompose)
            Button("Add Account…") { state.showMain?(); state.isAddingAccount = true }
        }
        // The sidebar is always visible.
        CommandGroup(replacing: .sidebar) {}
        CommandGroup(after: .textEditing) {
            Button("Find in Mail") { state.find() }.keyboardShortcut("f")
        }
        CommandMenu("Mailbox") {
            Button("Get New Mail") { state.syncNow() }.keyboardShortcut("n", modifiers: [.command, .shift]).disabled(model.accounts.isEmpty)
            Divider()
            Button("All Inboxes") { model.mailbox = .folder(.inbox) }.keyboardShortcut("1")
            Button("Unread") { model.mailbox = .unread }.keyboardShortcut("2")
            Button("Drafts") { model.mailbox = .drafts }.keyboardShortcut("3")
            Button("Sent") { model.mailbox = .folder(.sent) }.keyboardShortcut("4")
            Button("All Emails") { model.mailbox = .emails(account: nil, direction: nil) }.keyboardShortcut("5")
            Divider()
            Button("Mark All as Read") { model.markAllRead() }
        }
        CommandMenu("Message") {
            let inMail = isMailWindow == true
            let threads = inMail ? model.selectedThreads : []
            let canReply = inMail && state.canReply
            Button("Reply") { state.reply() }.keyboardShortcut("r").disabled(!canReply)
            Button("Reply All") { state.reply(all: true) }.keyboardShortcut("r", modifiers: [.command, .shift]).disabled(!canReply)
            Button("Forward") { state.forward() }.keyboardShortcut("f", modifiers: [.command, .shift]).disabled(!canReply)
            Divider()
            if threads.isEmpty || threads.contains(where: { !$0.read }) {
                Button("Mark as Read") { model.mark(threads, read: true) }.keyboardShortcut("u", modifiers: [.command, .shift]).disabled(threads.isEmpty)
            } else {
                Button("Mark as Unread") { model.mark(threads, read: false) }.keyboardShortcut("u", modifiers: [.command, .shift])
            }
            Button("Archive") { model.archive(threads) }.keyboardShortcut("a", modifiers: [.command, .control]).disabled(threads.isEmpty)
            Button("Move to Inbox") { model.moveToInbox(threads) }.disabled(threads.allSatisfy { $0.folder == .inbox || $0.folder == .sent })
            Button("Mark as Spam") { model.spam(threads) }.keyboardShortcut("j", modifiers: [.command, .shift]).disabled(threads.isEmpty)
            Button("Move to Trash") { state.trashSelection() }.disabled(threads.isEmpty && !(inMail && state.hasSelectedDrafts))
            Divider()
            Button("Undo Last Move") { model.undoLastChange() }.keyboardShortcut("z", modifiers: [.command, .option]).disabled(!model.canUndo)
        }
    }
}
