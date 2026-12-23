import ReboxCore
import SwiftUI

/// The form for connecting a Resend account: in a sheet, and in onboarding.
public struct AccountForm: View {
    public enum Mode { case add, replaceKey(Account) }

    @Environment(AppState.self) private var state
    let mode: Mode
    var onDone: () -> Void
    @State private var name = ""
    @State private var key = ""
    @State private var error: String?
    @State private var isChecking = false
    @FocusState private var keyFocused: Bool
    @FocusState private var nameFocused: Bool

    public init(mode: Mode = .add, onDone: @escaping () -> Void) {
        self.mode = mode
        self.onDone = onDone
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                FieldLabel("API key")
                SecureField("API key", text: $key, prompt: Text(verbatim: ""))
                    .textFieldStyle(.plain)
                    .placeholder("re_…", isShown: key.isEmpty)
                    .modifier(FlatField(isFocused: keyFocused))
                    .focused($keyFocused)
                    .onSubmit(submit)
                    .accessibilityLabel("API key")
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("Needs Full access. It’s kept in your Keychain.").foregroundStyle(Palette.secondary)
                    Link(destination: URL(string: "https://resend.com/api-keys")!) { Text("Create a key").underline().foregroundStyle(Palette.accentText) }
                }
                .font(.small)
            }
            if case .add = mode {
                VStack(alignment: .leading, spacing: 8) {
                    FieldLabel("Name")
                    TextField("Name", text: $name, prompt: Text(verbatim: ""))
                        .textFieldStyle(.plain)
                        .placeholder("Optional, such as your company", isShown: name.isEmpty)
                        .modifier(FlatField(isFocused: nameFocused)).focused($nameFocused).onSubmit(submit).accessibilityLabel("Name")
                }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.small)
                    .foregroundStyle(Palette.bad)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                if isChecking { ProgressView().controlSize(.small) }
                Button(buttonTitle, action: submit)
                    .buttonStyle(.flat(.primary))
                    .disabled(isChecking || key.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .font(.regular)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .onAppear { keyFocused = true }
    }

    private var buttonTitle: String { if case .add = mode { "Connect" } else { "Replace Key" } }

    private func submit() {
        guard !isChecking else { return }
        isChecking = true
        error = nil
        Task {
            do {
                switch mode {
                case .add: try await state.model.addAccount(name: name, key: key)
                case let .replaceKey(account): try await state.model.replaceKey(key, for: account.id)
                }
                key = ""
                name = ""
                onDone()
            } catch {
                self.error = error.localizedDescription
                AccessibilityNotification.Announcement(error.localizedDescription).post()
            }
            isChecking = false
        }
    }
}

struct FieldLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.label).textCase(.uppercase).foregroundStyle(Palette.tertiary)
    }
}

struct AddAccountView: View {
    @Environment(\.dismiss) private var dismiss
    var mode = AccountForm.Mode.add

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(title).font(.heading).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.flat).keyboardShortcut(.cancelAction)
            }
            Hairline().padding(.horizontal, -20)
            AccountForm(mode: mode) { dismiss() }
        }
        .padding(20)
        .frame(width: 440)
        .background(Palette.ground)
    }

    private var title: String { if case let .replaceKey(account) = mode { "New Key for \(account.name)" } else { "Add Resend Account" } }
}

/// Onboarding's connect page: the form, then what's connected.
public struct OnboardingAccounts: View {
    @Environment(AppState.self) private var state
    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(state.model.accounts) { account in
                let count = state.model.inboxes[account.id]?.count ?? 0
                Label {
                    Text("\(account.name)  \(Text("\(count) \(count == 1 ? "inbox" : "inboxes")").foregroundStyle(Palette.secondary))")
                } icon: {
                    Image(systemName: "checkmark.circle").foregroundStyle(Palette.good)
                }
            }
            AccountForm {}
        }
        .font(.regular)
        .foregroundStyle(Palette.ink)
    }
}
