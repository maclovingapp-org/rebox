import ReboxCore
import SwiftUI

struct MailList: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var model = state.model
        let items = model.items
        if items.isEmpty {
            emptyState
        } else {
            List(selection: $model.selection) {
                ForEach(items) { item in
                    let isSelected = model.selection.contains(item.id)
                    row(item)
                        .environment(\.isOnFill, isSelected)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(RowBackground(isSelected: isSelected))
                }
                if model.canLoadMore {
                    HStack {
                        Spacer()
                        Button(model.isLoadingMore ? "Loading…" : "Load Older Mail") { Task { await model.loadMore() } }
                            .buttonStyle(.flat)
                            .disabled(model.isLoadingMore)
                        Spacer()
                    }
                    .padding(.vertical, 16)
                    .listRowSeparator(.hidden)
                    .selectionDisabled()
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: ItemID.self) { ids in
                menu(ids)
            } primaryAction: { ids in
                for case let .draft(key) in ids { if let draft = model.drafts[key] { state.edit(draft) } }
            }
            .onDeleteCommand { state.trashSelection() }
            .accessibilityLabel("Messages")
        }
    }

    @ViewBuilder private func row(_ item: ListItem) -> some View {
        switch item {
        case let .thread(thread): ThreadRow(thread: thread)
        case let .email(email): EmailRow(email: email)
        case let .draft(draft): DraftRow(draft: draft)
        }
    }

    @ViewBuilder private func menu(_ ids: Set<ItemID>) -> some View {
        let model = state.model
        let threads = ids.compactMap { if case let .thread(key) = $0 { model.threads[key] } else { nil } }
        let drafts = ids.compactMap { if case let .draft(key) = $0 { model.drafts[key] } else { nil } }
        let emails = ids.compactMap { if case let .email(key) = $0 { model.emails[key] } else { nil } }
        if !threads.isEmpty { ThreadMenu(threads: threads) }
        if let draft = drafts.first, drafts.count == 1 { Button("Edit Draft", systemImage: "pencil") { state.edit(draft) } }
        if let email = emails.first, emails.count == 1 {
            let address = MailAddress(email.direction == .sent ? email.to.first ?? "" : email.from).email
            Button("Copy Address", systemImage: "doc.on.doc") {
                Clipboard.copy(address)
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        let model = state.model
        if !model.search.isEmpty {
            EmptyState(symbol: "magnifyingglass", title: model.isSearching ? "Searching…" : "No Results",
                       message: model.isSearching ? nil : "Nothing matches “\(model.search)”.")
        } else if state.showsSyncing, model.lastSync == nil {
            EmptyState(symbol: "arrow.triangle.2.circlepath", title: "Getting your mail…")
        } else if let error = model.status.values.compactMap(\.error).first, model.lastSync == nil {
            EmptyState(symbol: "exclamationmark.triangle", title: "Couldn’t Get Mail", message: error) {
                Button("Try Again") { state.syncNow() }
            }
        } else if model.unreadOnly || model.labelFilter != nil {
            EmptyState(symbol: "line.3.horizontal.decrease", title: "Nothing Matches the Filter") {
                Button("Clear Filter") { model.unreadOnly = false; model.labelFilter = nil }
            }
        } else if model.mailbox == .folder(.inbox), model.inboxes.values.allSatisfy(\.isEmpty) {
            EmptyState(symbol: "tray", title: "No Inboxes Yet", message: "Create an inbox in Resend and it appears here. Every email you send or receive is under All Emails.") {
                Link("Open Resend Inboxes", destination: URL(string: "https://resend.com/inboxes")!)
            }
        } else {
            EmptyState(symbol: "tray", title: "Nothing Here")
        }
    }
}

/// A flat grey fill with an orange edge for selected rows, and a hairline under every row.
private struct RowBackground: View {
    let isSelected: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            isSelected ? Palette.fill : Palette.ground
            Hairline()
        }
        .overlay(alignment: .leading) { if isSelected { Palette.accent.frame(width: 3) } }
        .background(FlatTable())
    }
}

/// Turns off the table's own rounded selection, which would cover the row's.
private struct FlatTable: NSViewRepresentable {
    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ view: Finder, context: Context) { view.flatten() }

    final class Finder: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            flatten()
        }

        func flatten() {
            var view = superview
            while let current = view, !(current is NSTableView) { view = current.superview }
            guard let table = view as? NSTableView else { return }
            if table.selectionHighlightStyle != .none { table.selectionHighlightStyle = .none }
            if table.style != .plain { table.style = .plain }
            if table.intercellSpacing != .zero {
                table.intercellSpacing = .zero
                // The column was sized for the old spacing.
                table.sizeLastColumnToFit()
            }
        }
    }
}

/// Shared shape of every row: an avatar, a name and date, the subject, a snippet, and where it is.
private struct RowLayout<Trailing: View, Path: View>: View {
    let address: String
    var isUnread = false
    let name: String
    let date: Date
    let subject: String
    var snippet: String?
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var path: Path

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Avatar(initials: MailAddress(address).initials, isUnread: isUnread)
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(name).font(isUnread ? .heavy : .strong).foregroundStyle(Palette.ink).lineLimit(1)
                        Spacer(minLength: 2)
                        trailing
                        Text(date.listLabel).font(.tiny).foregroundStyle(Palette.tertiary).fixedSize()
                    }
                    Text(subject).font(isUnread ? .strong : .regular).foregroundStyle(isUnread ? Palette.accentText : Palette.ink).lineLimit(1)
                    if let snippet = snippet.map(MailText.tidy), !snippet.isEmpty {
                        Text(snippet).font(.small).lineSpacing(2).foregroundStyle(Palette.secondary).lineLimit(2)
                    }
                }
                path
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isUnread ? "Unread" : "")
    }
}

private struct RowIcon: View {
    let symbol: String
    let label: String

    var body: some View {
        Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(Palette.tertiary).accessibilityLabel(label)
    }
}

private struct ThreadRow: View {
    @Environment(AppState.self) private var state
    let thread: MailThread

    var body: some View {
        let isSent = thread.folder == .sent
        RowLayout(address: (isSent ? thread.to.first : thread.from) ?? "", isUnread: !thread.read, name: name, date: thread.receivedAt,
                  subject: thread.subject.flatMap { $0.isEmpty ? nil : $0 } ?? "No subject", snippet: thread.snippet) {
            HStack(spacing: 5) {
                if thread.hasDraft { RowIcon(symbol: "pencil", label: "Has a draft") }
                if thread.hasAttachment { RowIcon(symbol: "paperclip", label: "Has an attachment") }
                if thread.emailCount > 1 {
                    Text(thread.emailCount.formatted()).font(.tiny).foregroundStyle(Palette.secondary).accessibilityLabel("\(thread.emailCount) messages")
                }
            }
        } path: {
            let parts = state.path(of: thread)
            if !parts.isEmpty { PathChip(parts: parts) }
        }
    }

    private var name: String {
        if thread.folder == .sent { return "To: " + thread.to.map { MailAddress($0).displayName }.joined(separator: ", ") }
        return thread.from.map { MailAddress($0).displayName } ?? "Unknown sender"
    }
}

extension AppState {
    /// The inbox, when the list mixes several, then the labels.
    func path(of thread: MailThread) -> [PathChip.Part] {
        var parts: [PathChip.Part] = []
        let showsInbox = if case .inbox = model.mailbox { false } else { true }
        if showsInbox, let inbox = model.inbox(of: thread) {
            parts.append(.init(text: inbox.title, color: color(of: ItemKey(account: thread.account, id: thread.inboxID))))
        }
        parts += thread.labels.prefix(2).map { .init(text: $0.name, color: Palette.label($0.color)) }
        if thread.labels.count > 2 { parts.append(.init(text: "+\(thread.labels.count - 2)")) }
        return parts
    }
}

private struct EmailRow: View {
    @Environment(AppState.self) private var state
    let email: LogEmail

    var body: some View {
        RowLayout(address: (email.direction == .sent ? email.to.first : email.from) ?? "", name: name, date: email.createdAt,
                  subject: email.subject.flatMap { $0.isEmpty ? nil : $0 } ?? "No subject") {
            if !email.attachments.isEmpty { RowIcon(symbol: "paperclip", label: "Has an attachment") }
        } path: {
            HStack(spacing: 6) {
                EventBadge(event: email.direction == .sent ? email.lastEvent ?? "sent" : "received")
                if state.model.accounts.count > 1, let account = state.model.account(email.account) {
                    PathChip(parts: [.init(text: account.name)])
                }
            }
        }
    }

    private var name: String {
        email.direction == .sent ? "To: " + email.to.map { MailAddress($0).displayName }.joined(separator: ", ") : MailAddress(email.from).displayName
    }
}

private struct DraftRow: View {
    let draft: Draft

    var body: some View {
        let recipients = draft.to.map { MailAddress($0).displayName }.joined(separator: ", ")
        RowLayout(address: draft.to.first ?? "", name: recipients.isEmpty ? "No recipients" : recipients, date: draft.updatedAt,
                  subject: draft.subject.flatMap { $0.isEmpty ? nil : $0 } ?? "No subject", snippet: draft.snippet) {
            if !draft.attachments.isEmpty { RowIcon(symbol: "paperclip", label: "Has an attachment") }
        } path: {}
    }
}

/// What happened to a sent email: Delivered, Bounced and so on.
struct EventBadge: View {
    @Environment(\.isOnFill) private var isOnFill
    let event: String

    var body: some View {
        let (title, symbol, color) = Self.look(event)
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10)).foregroundStyle(color)
            Text(title).font(.tiny).textCase(.uppercase).foregroundStyle(Palette.secondary).lineLimit(1)
        }
        .padding(.horizontal, 7)
        .frame(height: 20)
        .background(isOnFill ? Palette.ground : Palette.fill, in: RoundedRectangle(cornerRadius: Metrics.radius))
        .fixedSize()
        .accessibilityElement()
        .accessibilityLabel(title)
    }

    static func look(_ event: String) -> (String, String, Color) {
        switch event {
        case "delivered": ("Delivered", "checkmark.circle.fill", Palette.good)
        case "opened": ("Opened", "envelope.open.fill", Palette.good)
        case "clicked": ("Clicked", "cursorarrow.click", Palette.good)
        case "sent": ("Sent", "paperplane.fill", Palette.tertiary)
        case "received": ("Received", "arrow.down", Palette.tertiary)
        case "queued": ("Queued", "clock", Palette.tertiary)
        case "scheduled": ("Scheduled", "calendar.badge.clock", Palette.tertiary)
        case "canceled", "cancelled": ("Canceled", "slash.circle", Palette.tertiary)
        case "delivery_delayed": ("Delayed", "clock.badge.exclamationmark", Palette.caution)
        case "suppressed": ("Suppressed", "nosign", Palette.caution)
        case "bounced": ("Bounced", "arrow.uturn.left.circle.fill", Palette.bad)
        case "complained": ("Marked as spam", "exclamationmark.octagon.fill", Palette.bad)
        case "failed": ("Failed", "xmark.circle.fill", Palette.bad)
        default: (event.replacingOccurrences(of: "_", with: " ").capitalized, "circle", Palette.tertiary)
        }
    }
}
