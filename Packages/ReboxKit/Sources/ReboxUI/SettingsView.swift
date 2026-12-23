import ReboxCore
import ServiceManagement
import SwiftUI
import UserNotifications

public struct SettingsView: View {
    enum Page: String, CaseIterable, Identifiable {
        case accounts, syncing, notifications, reading, writing
        var id: Self { self }

        var title: String { rawValue.capitalized }

        var symbol: String {
            switch self {
            case .accounts: "person.crop.circle"
            case .syncing: "arrow.triangle.2.circlepath"
            case .notifications: "bell"
            case .reading: "envelope.open"
            case .writing: "square.and.pencil"
            }
        }

        /// What settings search matches.
        var keywords: String {
            switch self {
            case .accounts: "accounts resend api key team add remove rename inbox"
            case .syncing: "syncing check for new mail every seconds automatic manual background open at login"
            case .notifications: "notifications alerts dock badge unread count"
            case .reading: "reading remote images tracking privacy mark as read"
            case .writing: "writing signature compose"
            }
        }
    }

    @State private var page: Page
    @State private var search = ""
    @FocusState private var searchFocused: Bool

    public init() { _page = State(initialValue: .accounts) }
    public init(pageNamed name: String) { _page = State(initialValue: Page(rawValue: name) ?? .accounts) }

    public var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 216)
            Palette.hairline.frame(width: 1).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: page.symbol).font(.system(size: 16)).accessibilityHidden(true)
                    Text(page.title).font(.title).textCase(.uppercase).accessibilityAddTraits(.isHeader)
                }
                .padding(.horizontal, 20)
                .frame(height: Metrics.headerHeight)
                Hairline()
                content
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .font(.regular)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .background(Palette.ground)
        .ignoresSafeArea()
        .containerBackground(Palette.ground, for: .window)
        .frame(width: 760, height: 500)
    }

    private var matches: [Page] {
        let words = search.split(separator: " ")
        return Page.allCases.filter { page in words.allSatisfy { page.keywords.localizedStandardContains($0) } }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 16) {
            SearchField(text: $search, label: "Search settings", focus: $searchFocused) { if let first = matches.first { page = first } }
            Hairline()
            VStack(spacing: 2) {
                ForEach(matches) { SettingsRow(page: $0, selection: $page) }
            }
            if matches.isEmpty { Text("No settings found").font(.small).foregroundStyle(Palette.secondary).padding(.horizontal, 8) }
            Spacer()
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.top, Metrics.trafficLightsInset)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .accounts: AccountSettings()
        case .syncing: SyncSettings()
        case .notifications: NotificationSettings()
        case .reading: ReadingSettings()
        case .writing: WritingSettings()
        }
    }
}

private struct SettingsRow: View {
    let page: SettingsView.Page
    @Binding var selection: SettingsView.Page
    @State private var isHovered = false

    var body: some View {
        let isSelected = selection == page
        Button { selection = page } label: {
            HStack(spacing: 10) {
                Image(systemName: page.symbol).font(.system(size: 14)).frame(width: Metrics.iconColumn)
                Text(page.title).font(isSelected ? .strong : .regular)
                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected ? Palette.ink : Palette.secondary)
            .padding(.horizontal, 8)
            .frame(height: Metrics.rowHeight)
            .background(isSelected ? Palette.fill : isHovered ? Palette.hover : .clear, in: RoundedRectangle(cornerRadius: Metrics.radius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(selection == page ? .isSelected : [])
    }
}

/// A page of settings groups.
private struct SettingsPage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) { content }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Settings that belong together, with a hairline between them.
private struct SettingsGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id { Hairline() }
                    row.padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                }
            }
        }
        .boxed()
    }
}

/// A switch with its label on the left and an explanation under it.
private struct SettingsToggle: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                if let detail { Text(detail).font(.small).lineSpacing(2).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(FlatSwitchStyle())
    }
}

private struct AccountSettings: View {
    @Environment(AppState.self) private var state
    @State private var isAdding = false
    @State private var replacing: Account?
    @State private var removing: Account?

    var body: some View {
        let model = state.model
        SettingsPage {
            ForEach(model.accounts) { account in
                SettingsGroup {
                    AccountNameField(account: account)
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        Text("Inboxes")
                        Spacer(minLength: 0)
                        let names = (model.inboxes[account.id] ?? []).map(\.emailAddress)
                        Text(names.isEmpty ? "None" : names.joined(separator: "\n"))
                            .font(.small).lineSpacing(4).foregroundStyle(Palette.secondary).multilineTextAlignment(.trailing).textSelection(.enabled)
                    }
                    if let error = model.status[account.id]?.error {
                        Label(error, systemImage: "exclamationmark.triangle").font(.small).foregroundStyle(Palette.bad).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) {
                        Spacer()
                        Button("Replace API Key…") { replacing = account }.buttonStyle(.flat)
                        Button("Remove…", role: .destructive) { removing = account }.buttonStyle(.flat(.destructive))
                    }
                }
            }
            SettingsGroup {
                HStack {
                    Text(model.accounts.isEmpty ? "No accounts yet" : "Connect another Resend team").foregroundStyle(Palette.secondary)
                    Spacer()
                    Button("Add Account…") { isAdding = true }.buttonStyle(.flat(.primary))
                }
            }
        }
        .sheet(isPresented: $isAdding) { AddAccountView() }
        .sheet(item: $replacing) { AddAccountView(mode: .replaceKey($0)) }
        .confirmationDialog("Remove “\(removing?.name ?? "")” from Rebox?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { account in
            Button("Remove", role: .destructive) { Task { await model.removeAccount(account.id) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its API key and downloaded mail are deleted from this Mac. Nothing changes in Resend.")
        }
    }
}

private struct AccountNameField: View {
    @Environment(AppState.self) private var state
    let account: Account
    @State private var name = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 16) {
            Text("Name").accessibilityHidden(true)
            TextField("Name", text: $name)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .focused($isFocused)
        }
            .onAppear { name = account.name }
            .onSubmit(save)
            .onChange(of: isFocused) { if !isFocused { save() } }
    }

    private func save() {
        state.model.rename(account.id, to: name)
        name = state.model.account(account.id)?.name ?? name
    }
}

private struct SyncSettings: View {
    @AppStorage(Prefs.syncInterval) private var interval = 5
    @AppStorage(Prefs.backgroundSync) private var background = true
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        SettingsPage {
            SettingsGroup {
                HStack(spacing: 16) {
                    Text("Check for new mail").accessibilityHidden(true)
                    Spacer(minLength: 0)
                    FlatPicker(title: "Check for new mail", current: Self.name(interval), selection: $interval) {
                        ForEach([5, 15, 60, 300], id: \.self) { Text(Self.name($0)).tag($0) }
                        Divider()
                        Text(Self.name(0)).tag(0)
                    }
                    .fixedSize()
                }
                SettingsToggle(title: "Keep checking in the background", detail: "Every 30 seconds or longer while you use other apps.", isOn: $background)
                    .disabled(interval == 0)
            }
            SettingsGroup {
                SettingsToggle(title: "Open Rebox at login", detail: loginError, isOn: Binding(get: { opensAtLogin }, set: setLogin))
            }
        }
    }

    private static func name(_ interval: Int) -> String {
        switch interval {
        case 0: "Manually"
        case 60: "Every minute"
        case 61...: "Every \(interval / 60) minutes"
        default: "Every \(interval) seconds"
        }
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch { loginError = error.localizedDescription }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct NotificationSettings: View {
    @Environment(\.openURL) private var openURL
    @AppStorage(Prefs.notifications) private var notifications = true
    @AppStorage(Prefs.dockBadge) private var badge = true
    @State private var isDenied = false

    var body: some View {
        SettingsPage {
            SettingsGroup {
                SettingsToggle(title: "Notify me about new mail", detail: "When a message arrives in one of your inboxes.", isOn: $notifications)
                if notifications, isDenied {
                    HStack(spacing: 16) {
                        Text("Notifications are turned off in System Settings.").font(.small).foregroundStyle(Palette.secondary)
                        Spacer(minLength: 0)
                        Button("Open System Settings") { openURL(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!) }.buttonStyle(.flat)
                    }
                }
                SettingsToggle(title: "Show the unread count on the Dock icon", isOn: $badge)
            }
        }
        .onChange(of: notifications) { if notifications { Task { _ = await Notifier.requestPermission(); await refresh() } } }
        .task {
            await refresh()
            // Catches up after a visit to System Settings.
            for await _ in NotificationCenter.default.notifications(named: NSApplication.didBecomeActiveNotification).map({ _ in () }) { await refresh() }
        }
    }

    private func refresh() async {
        guard Bundle.main.bundleIdentifier != nil else { return }
        isDenied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }
}

private struct ReadingSettings: View {
    @AppStorage(Prefs.remoteImages) private var remoteImages = false
    @AppStorage(Prefs.markRead) private var markRead = true

    var body: some View {
        SettingsPage {
            SettingsGroup {
                SettingsToggle(title: "Mark messages as read when opened", isOn: $markRead)
                SettingsToggle(title: "Always load remote images", detail: "Senders can use images to see when you open a message.", isOn: $remoteImages)
            }
        }
    }
}

private struct WritingSettings: View {
    @AppStorage(Prefs.signature) private var signature = ""

    var body: some View {
        SettingsPage {
            VStack(alignment: .leading, spacing: 8) {
                FieldLabel("Signature")
                TextEditor(text: $signature)
                    .font(.message)
                    .lineSpacing(4)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 10)
                    .frame(height: 140)
                    .boxed()
                    .accessibilityLabel("Signature")
                Text("Added to new messages, replies and forwards.").font(.small).foregroundStyle(Palette.secondary)
            }
        }
    }
}
