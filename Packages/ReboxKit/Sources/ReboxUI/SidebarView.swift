import ReboxCore
import SwiftUI

struct SidebarView: View {
    @Environment(AppState.self) private var state
    @FocusState private var searchFocused: Bool

    var body: some View {
        @Bindable var model = state.model
        VStack(spacing: 0) {
            SearchField(text: $model.search, label: "Search mail", isBusy: model.isSearching, keys: ["⌘", "F"], focus: $searchFocused)
                .disabled(model.accounts.isEmpty)
                .padding(.horizontal, Metrics.gutter)
                .padding(.top, Metrics.trafficLightsInset)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 1) {
                        SidebarRow(title: "All Inboxes", mailbox: .folder(.inbox), count: model.totalUnread)
                        SidebarRow(title: "Unread", mailbox: .unread)
                        SidebarRow(title: "Drafts", mailbox: .drafts, count: model.drafts.count, countLabel: "drafts")
                        ForEach(Folder.all.filter { $0 != .inbox }, id: \.self) {
                            SidebarRow(title: $0.title, mailbox: .folder($0))
                        }
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        SidebarHeading("All Emails")
                        SidebarRow(title: "Everything", mailbox: .emails(account: nil, direction: nil))
                        SidebarRow(title: "Received", mailbox: .emails(account: nil, direction: .received))
                        SidebarRow(title: "Sent Emails", mailbox: .emails(account: nil, direction: .sent))
                    }
                    ForEach(model.accounts) { AccountSection(account: $0) }
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)
            Hairline()
            SidebarFooter()
        }
        .onChange(of: state.findRequests) { searchFocused = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Mailboxes")
    }
}

extension AppState {
    /// An inbox's colour in the sidebar and the list.
    func color(of inbox: ItemKey) -> Color {
        let keys = model.accounts.flatMap { account in (model.inboxes[account.id] ?? []).map { ItemKey(account: account.id, id: $0.id) } }
        return Palette.inbox(keys.firstIndex(of: inbox) ?? 0)
    }
}

private struct SidebarHeading: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.tiny)
            .textCase(.uppercase)
            .foregroundStyle(Palette.tertiary)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct AccountSection: View {
    @Environment(AppState.self) private var state
    let account: Account

    var body: some View {
        let model = state.model
        let status = model.status[account.id]
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                SidebarHeading(account.name)
                Spacer(minLength: 0)
                if let error = status?.error {
                    SettingsLink {
                        Image(systemName: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(Palette.caution)
                    }
                    .buttonStyle(.plain)
                    .help(error)
                    .accessibilityLabel("Problem with \(account.name): \(error)")
                    .padding(.trailing, 8)
                }
            }
            ForEach(model.inboxes[account.id] ?? []) { inbox in
                let key = ItemKey(account: account.id, id: inbox.id)
                SidebarRow(title: inbox.title, color: state.color(of: key), mailbox: .inbox(key), count: inbox.unread)
                    .help(inbox.emailAddress)
            }
            if model.inboxes[account.id]?.isEmpty == true {
                Text("No inboxes in Resend yet").font(.small).foregroundStyle(Palette.tertiary).padding(.horizontal, 8).padding(.vertical, 4)
            }
            SidebarRow(title: "All Emails", mailbox: .emails(account: account.id, direction: nil))
        }
    }
}

private struct SidebarRow: View {
    @Environment(AppState.self) private var state
    @Environment(\.appearsActive) private var appearsActive
    @State private var isHovered = false
    let title: String
    /// Shows a dot in this colour instead of the mailbox's symbol.
    var color: Color?
    let mailbox: Mailbox
    var count = 0
    var countLabel = "unread"

    var body: some View {
        let isSelected = state.model.mailbox == mailbox
        Button { state.model.mailbox = mailbox } label: {
            HStack(spacing: 10) {
                Group {
                    if let color { Circle().fill(color).frame(width: 8, height: 8) } else { Image(systemName: mailbox.symbol).font(.system(size: 14)) }
                }
                .frame(width: Metrics.iconColumn)
                Text(title).font(isSelected ? .strong : .regular).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if count > 0 { Text(count.formatted()).font(.tiny).foregroundStyle(isSelected ? Palette.accentText : Palette.secondary) }
            }
            .foregroundStyle(isSelected ? Palette.ink : Palette.secondary)
            .opacity(appearsActive ? 1 : 0.75)
            .padding(.horizontal, 8)
            .frame(height: Metrics.rowHeight)
            .background(isSelected ? Palette.fill : isHovered ? Palette.hover : .clear, in: RoundedRectangle(cornerRadius: Metrics.radius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(count > 0 ? "\(title), \(count) \(countLabel)" : title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct SidebarFooter: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let model = state.model
        VStack(alignment: .leading, spacing: 12) {
            if !model.accounts.isEmpty {
                HStack(spacing: 6) {
                    // Both states take the same space, so the text doesn't shift.
                    ZStack {
                        if state.showsSyncing {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: hasProblem ? "exclamationmark.circle" : "checkmark.circle").font(.system(size: 12)).foregroundStyle(hasProblem ? Palette.caution : Palette.tertiary)
                        }
                    }
                    .frame(width: 14, height: 14)
                    TimelineView(.periodic(from: .now, by: 10)) { context in
                        Text(statusText(now: context.date)).font(.small).foregroundStyle(Palette.secondary).lineLimit(1)
                    }
                }
                .padding(.horizontal, 8)
                .accessibilityElement(children: .combine)
            }
            Button { state.isAddingAccount = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "plus").font(.system(size: 12))
                    Text("Add Account")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.flat)
            .accessibilityLabel("Add Account")
        }
        .padding(Metrics.gutter)
    }

    private var hasProblem: Bool { state.model.status.values.contains { $0.error != nil } }

    private func statusText(now: Date) -> String {
        let model = state.model
        if hasProblem { return model.accounts.count == 1 ? "Couldn’t sync" : "Some accounts couldn’t sync" }
        guard let last = model.lastSync else { return state.showsSyncing ? "Syncing…" : "Not synced yet" }
        if now.timeIntervalSince(last) < 60 { return "Up to date" }
        return "Updated \(last.formatted(.relative(presentation: .named)))"
    }
}
