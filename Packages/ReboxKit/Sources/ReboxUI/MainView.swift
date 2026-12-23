import ReboxCore
import SwiftUI

public struct MainView: View {
    @Environment(AppState.self) private var state
    @AppStorage(Prefs.listWidth) private var listWidth = 380.0

    public init() {}

    public var body: some View {
        @Bindable var state = state
        HStack(spacing: 0) {
            SidebarView()
                .frame(width: Metrics.sidebarWidth)
            Palette.hairline.frame(width: 1).accessibilityHidden(true)
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Palette.ground)
        .ignoresSafeArea()
        .containerBackground(Palette.ground, for: .window)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .frame(minWidth: 1000, minHeight: 560)
        .focusedSceneValue(\.isMailWindow, true)
        .sheet(isPresented: $state.isAddingAccount) { AddAccountView() }
    }

    @ViewBuilder private var detail: some View {
        if state.model.accounts.isEmpty {
            EmptyState(symbol: "tray", title: "Connect Resend", message: "Add a Resend account to see its inboxes and emails here.") {
                Button("Add Account…") { state.isAddingAccount = true }.buttonStyle(.flat(.primary))
            }
        } else {
            GeometryReader { proxy in
                let limits = Metrics.listWidths
                let width = min(max(listWidth, limits.lowerBound), max(limits.lowerBound, proxy.size.width - Metrics.detailMinimum))
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        ListHeader()
                        Hairline()
                        MailList()
                    }
                    .frame(width: width)
                    PaneDivider(width: $listWidth, current: width)
                    VStack(spacing: 0) {
                        DetailHeader()
                        Hairline()
                        DetailPane().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .overlay(alignment: .bottom) { NoticeBar().padding(.bottom, 16) }
        }
    }
}

/// A hairline that can be dragged to resize the list.
private struct PaneDivider: View {
    @Binding var width: Double
    let current: Double
    @State private var start: Double?

    var body: some View {
        Palette.hairline
            .frame(width: 1)
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .pointerStyle(.columnResize)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { value in
                            let origin = start ?? current
                            start = origin
                            width = min(max(origin + value.translation.width, Metrics.listWidths.lowerBound), Metrics.listWidths.upperBound)
                        }
                        .onEnded { _ in start = nil })
            }
            .zIndex(1)
            .accessibilityHidden(true)
    }
}

/// "Archived" with Undo, or what went wrong.
private struct NoticeBar: View {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let notice = state.model.notice
        ZStack {
            if let notice {
                HStack(spacing: 12) {
                    if notice.isError { Image(systemName: "exclamationmark.triangle").foregroundStyle(Palette.caution).accessibilityLabel("Problem") }
                    Text(notice.text).font(.small).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    if notice.canUndo { Button("Undo") { state.model.undoLastChange() }.buttonStyle(.flat) }
                    Button { state.model.notice = nil } label: { Image(systemName: "xmark").font(.system(size: 11)) }
                        .buttonStyle(.flat(.icon)).accessibilityLabel("Dismiss")
                }
                .padding(.leading, 14)
                .padding(.trailing, 6)
                .padding(.vertical, 6)
                .frame(maxWidth: 480)
                .fixedSize(horizontal: true, vertical: false)
                .boxed()
                .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)))
            }
        }
        .animation(.smooth(duration: 0.2), value: notice?.id)
        .task(id: notice?.id) {
            guard let notice else { return }
            AccessibilityNotification.Announcement(notice.text).post()
            try? await Task.sleep(for: .seconds(notice.isError ? 10 : 6))
            if !Task.isCancelled, state.model.notice?.id == notice.id { state.model.notice = nil }
        }
    }
}

private extension AppState {
    var showsThreadActions: Bool { if case .emails = model.mailbox { false } else { true } }
}

/// The list's title, unread count, refresh and filter.
private struct ListHeader: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let model = state.model
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                title
                if unread > 0 { Badge(text: "\(unread.formatted()) NEW").accessibilityLabel("\(unread) unread") }
                Spacer(minLength: 4)
                HStack(spacing: 2) {
                    if showsFilter { filterMenu }
                    BarButton("Get New Mail", symbol: "arrow.clockwise") { state.syncNow() }
                }
            }
            .padding(.leading, Metrics.gutter)
            .padding(.trailing, 10)
            .frame(height: Metrics.headerHeight)
            if !path.isEmpty {
                Hairline()
                PathChip(parts: path)
                    .help(path.map(\.text).joined(separator: ", "))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Metrics.gutter)
                    .frame(height: 36)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.mailbox.title(model))
    }

    private var showsFilter: Bool { state.showsThreadActions && state.model.mailbox != .drafts && state.model.inboxView != .drafts }

    private var unread: Int {
        let model = state.model
        switch model.mailbox {
        case .folder(.inbox), .unread: return model.totalUnread
        case let .inbox(key) where model.inboxView == .folder(.inbox): return model.inbox(key)?.unread ?? 0
        default: return 0
        }
    }

    /// Which account and inbox the list belongs to, when it isn't all of them.
    private var path: [PathChip.Part] {
        let model = state.model
        switch model.mailbox {
        case let .inbox(key):
            return [model.account(key.account)?.name, model.inbox(key)?.emailAddress].compactMap { $0 }.map { PathChip.Part(text: $0) }
        case let .emails(account?, _):
            return [model.account(account)?.name].compactMap { $0 }.map { PathChip.Part(text: $0) }
        default:
            return []
        }
    }

    @ViewBuilder private var title: some View {
        let model = state.model
        if case .inbox = model.mailbox {
            @Bindable var model = model
            Menu {
                Picker("Folder", selection: $model.inboxView) {
                    ForEach(Folder.all, id: \.self) { Label($0.title, systemImage: $0.symbol).tag(InboxView.folder($0)) }
                    Label("Drafts", systemImage: "doc").tag(InboxView.drafts)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: 8) {
                    heading(model.inboxView.title, model.inboxView.symbol)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium)).foregroundStyle(Palette.tertiary)
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("Choose a folder")
            .accessibilityLabel("Folder: \(model.inboxView.title)")
        } else {
            heading(model.mailbox.title(model), model.mailbox.symbol)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func heading(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 16)).accessibilityHidden(true)
            Text(title).font(.title).textCase(.uppercase).lineLimit(1)
        }
        .foregroundStyle(Palette.ink)
    }

    private var filterMenu: some View {
        @Bindable var model = state.model
        let isFiltering = model.unreadOnly || model.labelFilter != nil
        return BarMenu(title: "Filter") {
            Toggle("Unread Only", isOn: $model.unreadOnly)
            if case let .inbox(key) = model.mailbox, let labels = model.labels[key], !labels.isEmpty {
                Section("Label") {
                    ForEach(labels) { label in
                        Toggle(label.name, isOn: Binding(get: { model.labelFilter?.id == label.id }, set: { model.labelFilter = $0 ? label : nil }))
                    }
                }
            }
            Divider()
            Button("Mark All as Read") { model.markAllRead() }
        } label: {
            Image(systemName: isFiltering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                .font(.system(size: 14))
                .foregroundStyle(isFiltering ? Palette.accentText : Palette.ink)
        }
        .accessibilityValue(isFiltering ? "On" : "Off")
    }
}

/// What can be done with the selected mail, and New Message.
private struct DetailHeader: View {
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: 2) {
            if state.showsThreadActions {
                threadActions
                Palette.hairline.frame(width: 1, height: 18).padding(.horizontal, 8).accessibilityHidden(true)
            }
            Group {
                BarButton("Reply", symbol: "arrowshape.turn.up.left") { state.reply() }
                if state.showsThreadActions { BarButton("Reply All", symbol: "arrowshape.turn.up.left.2") { state.reply(all: true) } }
                BarButton("Forward", symbol: "arrowshape.turn.up.right") { state.forward() }
            }
            .disabled(!state.canReply)
            Spacer(minLength: 8)
            Button { state.compose() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.pencil").font(.system(size: 13))
                    Text("New Message")
                }
            }
            .buttonStyle(.flat(.primary))
            .disabled(!state.canCompose)
            .help(state.canCompose ? "New Message" : "Sending needs an inbox or a verified domain in Resend")
            .accessibilityLabel("New Message")
        }
        .padding(.leading, 10)
        .padding(.trailing, Metrics.gutter)
        .frame(height: Metrics.headerHeight)
    }

    private var threadActions: some View {
        let model = state.model
        let threads = model.selectedThreads
        return Group {
            if !threads.isEmpty, threads.allSatisfy({ $0.folder != .inbox && $0.folder != .sent }) {
                BarButton("Move to Inbox", symbol: "tray.and.arrow.down") { model.moveToInbox(threads) }
            } else {
                BarButton("Archive", symbol: "archivebox") { model.archive(threads) }
            }
            BarButton("Move to Trash", symbol: "trash") { state.trashSelection() }
                .disabled(threads.allSatisfy { $0.folder == .trash } && !state.hasSelectedDrafts)
            BarMenu(title: "More") {
                ThreadMenu(threads: threads)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 14))
            }
        }
        .disabled(threads.isEmpty && !state.hasSelectedDrafts)
    }
}

extension AppState {
    var hasSelectedDrafts: Bool { model.selection.contains { if case .draft = $0 { true } else { false } } }

    public func trashSelection() {
        let drafts = model.selection.compactMap { if case let .draft(key) = $0 { model.drafts[key] } else { nil } }
        let threads = model.selectedThreads
        if !threads.isEmpty { model.trash(threads) }
        guard !drafts.isEmpty else { return }
        // Resend deletes drafts for good, so this asks first.
        let alert = NSAlert()
        alert.messageText = drafts.count == 1 ? "Delete this draft?" : "Delete \(drafts.count) drafts?"
        alert.informativeText = "Resend deletes drafts permanently. You can’t undo this."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.buttons[0].keyEquivalent = ""
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        let finish: (NSApplication.ModalResponse) -> Void = { [model] response in
            guard response == .alertFirstButtonReturn else { return }
            Task { for draft in drafts { await model.deleteDraft(draft) } }
        }
        if let window = NSApp.keyWindow { alert.beginSheetModal(for: window, completionHandler: finish) } else { finish(alert.runModal()) }
    }
}

/// Actions for threads: in the top bar's More menu and the list's context menu.
struct ThreadMenu: View {
    @Environment(AppState.self) private var state
    let threads: [MailThread]

    var body: some View {
        let model = state.model
        if threads.contains(where: { !$0.read }) {
            Button("Mark as Read", systemImage: "envelope.open") { model.mark(threads, read: true) }
        }
        if threads.contains(where: \.read) {
            Button("Mark as Unread", systemImage: "envelope.badge") { model.mark(threads, read: false) }
        }
        Divider()
        if threads.contains(where: { $0.folder != .inbox && $0.folder != .sent }) {
            Button("Move to Inbox", systemImage: "tray.and.arrow.down") { model.moveToInbox(threads) }
        }
        if threads.contains(where: { $0.folder != .archive }) {
            Button("Archive", systemImage: "archivebox") { model.archive(threads) }
        }
        if threads.contains(where: { $0.folder != .spam }) {
            Button("Mark as Spam", systemImage: "exclamationmark.octagon") { model.spam(threads) }
        }
        if threads.contains(where: { $0.folder != .trash }) {
            Button("Move to Trash", systemImage: "trash") { model.trash(threads) }
        }
        if threads.count == 1, let thread = threads.first {
            let labels = model.labels[ItemKey(account: thread.account, id: thread.inboxID)] ?? []
            if !labels.isEmpty {
                Divider()
                Menu("Labels", systemImage: "tag") {
                    ForEach(labels) { label in
                        Toggle(label.name, isOn: Binding(
                            get: { model.threads[thread.key]?.labels.contains { $0.id == label.id } ?? false },
                            set: { _ in model.toggle(label, on: thread) }
                        ))
                    }
                }
            }
        }
    }
}

extension Folder {
    var title: String {
        switch self {
        case .inbox: "Inbox"
        case .sent: "Sent"
        case .archive: "Archive"
        case .spam: "Spam"
        case .trash: "Trash"
        case .unknown: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .inbox: "tray"
        case .sent: "paperplane"
        case .archive: "archivebox"
        case .spam: "exclamationmark.octagon"
        case .trash: "trash"
        case .unknown: "folder"
        }
    }
}

extension InboxView {
    var title: String {
        switch self {
        case let .folder(folder): folder.title
        case .drafts: "Drafts"
        }
    }

    var symbol: String {
        switch self {
        case let .folder(folder): folder.symbol
        case .drafts: "doc"
        }
    }
}

extension Mailbox {
    var symbol: String {
        switch self {
        case .folder(.inbox): "tray.2"
        case let .folder(folder): folder.symbol
        case .unread: "envelope.badge"
        case .drafts: "doc"
        case .inbox: "tray"
        case .emails(_, nil): "envelope"
        case .emails(_, .received): "arrow.down.circle"
        case .emails(_, .sent): "arrow.up.circle"
        }
    }

    @MainActor func title(_ model: MailModel) -> String {
        switch self {
        case .folder(.inbox): "All Inboxes"
        case let .folder(folder): folder.title
        case .unread: "Unread"
        case .drafts: "Drafts"
        case let .inbox(key): model.inbox(key)?.title ?? "Inbox"
        case .emails(_, nil): "All Emails"
        case .emails(_, .received): "Received"
        case .emails(_, .sent): "Sent Emails"
        }
    }
}
