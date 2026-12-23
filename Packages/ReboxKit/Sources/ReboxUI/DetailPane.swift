import ReboxCore
import SwiftUI

struct DetailPane: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let model = state.model
        switch state.selected {
        case let .thread(key):
            if let thread = model.threads[key] { ThreadDetail(thread: thread).id(key) } else { nothing }
        case let .email(key):
            if let email = model.emails[key] { EmailDetail(email: email).id(key) } else { nothing }
        case let .draft(key):
            if let draft = model.drafts[key] { DraftDetail(draft: draft).id(key) } else { nothing }
        case nil:
            if model.selection.count > 1 {
                EmptyState(symbol: "square.stack", title: "\(model.selection.count.formatted()) Selected")
            } else {
                nothing
            }
        }
    }

    private var nothing: some View { EmptyState(symbol: "envelope", title: "No Message Selected") }
}

private struct ThreadDetail: View {
    @Environment(AppState.self) private var state
    @AppStorage(Prefs.markRead) private var markRead = true
    @State private var toggled: [String: Bool] = [:]
    let thread: MailThread

    var body: some View {
        let model = state.model
        let messages = model.messages[thread.key]
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(thread.subject.flatMap { $0.isEmpty ? nil : $0 } ?? "No subject")
                        .font(.hero)
                        .textSelection(.enabled)
                        .accessibilityAddTraits(.isHeader)
                    let parts = (thread.folder == .inbox ? [] : [PathChip.Part(text: thread.folder.title)]) + state.path(of: thread)
                    if !parts.isEmpty { PathChip(parts: parts) }
                }
                .padding(20)
                Hairline()
                if let messages {
                    ForEach(messages) { message in
                        let isLast = message.id == messages.last?.id
                        let isOpen = toggled[message.id] ?? (isLast || !message.read)
                        MessageItem(message: message, thread: thread, isOpen: isOpen, canCollapse: messages.count > 1) {
                            toggled[message.id] = !isOpen
                        }
                    }
                } else if let error = model.detailErrors[thread.key] {
                    LoadFailure(message: error) { Task { await model.open(thread.key) } }
                } else {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 60)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: thread.receivedAt) { await model.open(thread.key) }
        .task(id: "\(thread.read) \(thread.receivedAt)") {
            guard markRead, !thread.read else { return }
            // Passing through with the arrow keys doesn't count as reading.
            try? await Task.sleep(for: .seconds(0.6))
            if !Task.isCancelled, !didMark { didMark = true; model.mark([thread], read: true) }
        }
        .onChange(of: thread.receivedAt) { didMark = false }
    }

    /// Once per message, so "Mark as Unread" sticks while the thread is still on screen.
    @State private var didMark = false
}

private struct LoadFailure: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text(message).font(.small).foregroundStyle(Palette.secondary).multilineTextAlignment(.center)
            Button("Try Again", action: retry).buttonStyle(.flat)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }
}

private struct MessageItem: View {
    @Environment(AppState.self) private var state
    let message: ThreadMessage
    let thread: MailThread
    let isOpen: Bool
    let canCollapse: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                header
                if isOpen {
                    VStack(alignment: .leading, spacing: 18) {
                        BodyView(html: message.html, text: message.text)
                        if !message.attachments.isEmpty {
                            AttachmentList(attachments: message.attachments) {
                                state.save($0, email: message.id, received: message.direction == .inbound, account: thread.account)
                            }
                        }
                        HStack(spacing: 8) {
                            Button("Reply") { state.reply(to: message, in: thread, all: false) }
                            Button("Reply All") { state.reply(to: message, in: thread, all: true) }
                            Button("Forward") { state.forward(message, in: thread) }
                        }
                        .buttonStyle(.flat)
                    }
                    .padding(.leading, Metrics.avatar + 14)
                }
            }
            .padding(20)
            Hairline()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var header: some View {
        if isOpen {
            HStack(alignment: .top, spacing: 14) {
                collapse { avatar }.accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    collapse { title }
                    // Outside the collapse button, so clicking an address copies it.
                    if MailAddress(message.from).name != nil {
                        CopyableAddress(address: message.from, showsName: false)
                    }
                    AddressLine(label: "To", addresses: message.to)
                    AddressLine(label: "Cc", addresses: message.cc)
                    AddressLine(label: "Bcc", addresses: message.bcc)
                }
            }
        } else {
            collapse {
                HStack(alignment: .top, spacing: 14) {
                    avatar
                    VStack(alignment: .leading, spacing: 4) {
                        title
                        Text(MailText.snippet(text: message.text, html: message.html) ?? "").font(.small).foregroundStyle(Palette.secondary).lineLimit(1)
                    }
                }
            }
        }
    }

    private func collapse(@ViewBuilder _ label: () -> some View) -> some View {
        Button(action: toggle) { label().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .allowsHitTesting(canCollapse)
            .accessibilityHint(canCollapse ? (isOpen ? "Collapses the message" : "Opens the message") : "")
    }

    private var avatar: some View { Avatar(initials: MailAddress(message.from).initials, isUnread: !message.read) }

    private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(MailAddress(message.from).displayName).font(.strong).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 8)
            Text(message.receivedAt.formatted(date: .abbreviated, time: .shortened)).font(.small).foregroundStyle(Palette.tertiary).fixedSize()
        }
    }
}

private struct AddressLine: View {
    let label: String
    let addresses: [String]

    var body: some View {
        if !addresses.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("\(label):").font(.small).foregroundStyle(Palette.secondary)
                AddressList(addresses: addresses)
            }
        }
    }
}

private struct AttachmentList: View {
    let attachments: [Attachment]
    let save: (Attachment) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(attachments) { attachment in
                Button { save(attachment) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "doc").font(.system(size: 16)).foregroundStyle(Palette.secondary).frame(width: 20)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(attachment.displayName).font(.small).lineLimit(1).truncationMode(.middle)
                            if let size = attachment.size { Text(size.formatted(.byteCount(style: .file))).font(.tiny).foregroundStyle(Palette.tertiary) }
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.down").font(.system(size: 12)).foregroundStyle(Palette.secondary)
                    }
                    .padding(10)
                    .boxed()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Save \(attachment.displayName)…")
                .accessibilityLabel("Save attachment \(attachment.displayName)")
            }
        }
    }
}

private struct EmailDetail: View {
    @Environment(AppState.self) private var state
    let email: LogEmail

    var body: some View {
        let model = state.model
        let body = model.bodies[email.key]
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(email.subject.flatMap { $0.isEmpty ? nil : $0 } ?? "No subject")
                    .font(.hero)
                    .textSelection(.enabled)
                    .accessibilityAddTraits(.isHeader)
                facts(body)
                Hairline().padding(.horizontal, -20)
                if let body {
                    BodyView(html: body.html, text: body.text)
                    let files = body.attachments.filter { $0.contentDisposition != "inline" }
                    if !files.isEmpty {
                        AttachmentList(attachments: files) {
                            state.save($0, email: email.id, received: email.direction == .received, account: email.account)
                        }
                    }
                } else if let error = model.detailErrors[email.key] {
                    LoadFailure(message: error) { Task { await model.openEmail(email.key) } }
                } else {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 60)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task { await model.openEmail(email.key) }
    }

    private func facts(_ body: EmailBody?) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 8) {
            addresses("From", [email.from])
            addresses("To", email.to)
            addresses("Cc", email.cc)
            addresses("Bcc", email.bcc)
            fact("Date", email.createdAt.formatted(date: .complete, time: .shortened))
            if email.direction == .sent {
                GridRow {
                    label("Status")
                    HStack(spacing: 10) {
                        EventBadge(event: email.lastEvent ?? "sent")
                        if email.lastEvent == "scheduled" {
                            if let date = email.scheduledAt { Text("for \(date.formatted(date: .abbreviated, time: .shortened))").font(.small).foregroundStyle(Palette.secondary) }
                            Button("Cancel Sending") { Task { await state.model.cancelScheduled(email) } }.buttonStyle(.flat)
                        }
                    }
                }
            } else if let check = body?.authentication {
                fact("Checks", [("SPF", check.spf), ("DKIM", check.dkim), ("DMARC", check.dmarc)].map { "\($0) \(Self.result($1))" }.joined(separator: ", "))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func result(_ raw: String?) -> String {
        switch raw {
        case "pass": "passed"
        case "fail": "failed"
        case "gray": "neutral"
        default: "unknown"
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.label).textCase(.uppercase).foregroundStyle(Palette.tertiary).gridColumnAlignment(.leading)
    }

    @ViewBuilder private func addresses(_ name: String, _ values: [String]) -> some View {
        if !values.isEmpty {
            GridRow {
                label(name)
                AddressList(addresses: values).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func fact(_ name: String, _ value: String) -> some View {
        GridRow {
            label(name)
            Text(value).font(.small).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct DraftDetail: View {
    @Environment(AppState.self) private var state
    let draft: Draft

    var body: some View {
        EmptyState(symbol: "doc", title: draft.subject.flatMap { $0.isEmpty ? nil : $0 } ?? "No subject",
                   message: "Saved \(draft.updatedAt.formatted(date: .abbreviated, time: .shortened))") {
            HStack(spacing: 8) {
                Button("Delete…") { state.trashSelection() }
                Button("Edit Draft") { state.edit(draft) }.buttonStyle(.flat(.primary))
            }
        }
    }
}
