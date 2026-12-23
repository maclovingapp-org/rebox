import UniformTypeIdentifiers
import Foundation
import Observation

/// One message being written.
@MainActor
@Observable
public final class Composer: Identifiable {
    public enum Purpose: Sendable {
        case new
        case reply(thread: ItemKey, inboxID: String, emailID: String)
        case forward(thread: ItemKey, inboxID: String, emailID: String)
    }

    public let id = UUID()
    public let purpose: Purpose
    public var sender: MailModel.Sender?
    /// For accounts without inboxes: the address to send from.
    public var customFrom = ""
    public var to = ""
    public var cc = ""
    public var bcc = ""
    public var subject = ""
    public var text = ""
    public var files: [OutgoingMessage.File] = []
    /// Attachments already saved on the draft in Resend.
    public private(set) var savedFiles: [Attachment] = []
    /// For replies: answer everyone on the original message.
    public var replyAll = false
    public var showsCopies = false
    /// Who else gets a Reply All.
    public private(set) var replyAllCopies: [String] = []
    public private(set) var isSending = false
    public private(set) var isSaving = false
    public private(set) var isFinished = false
    public private(set) var isLoading = false
    public var error: String?

    private let model: MailModel
    private var headers: [String: String] = [:]
    private var draftID: String?
    private var draftThread: String?
    private var draftReplyTo: String?
    private var original: Content
    /// Same content, same key: pressing Send again after a lost connection can't send twice.
    private var attempt: (content: Content, key: String)?

    private struct Content: Equatable {
        var message = OutgoingMessage()
        var from: String?
        var replyAll = false
        var savedFiles = 0
    }

    private init(model: MailModel, purpose: Purpose) {
        self.model = model
        self.purpose = purpose
        original = Content()
    }

    // MARK: Starting a message

    public static func new(_ model: MailModel, to: String = "", signature: String = "") -> Composer {
        let composer = Composer(model: model, purpose: .new)
        composer.to = to
        composer.text = signed(signature)
        composer.sender = composer.preferredSender()
        composer.markClean()
        return composer
    }

    public static func reply(_ model: MailModel, thread: MailThread, message: ThreadMessage, all: Bool, signature: String = "") -> Composer {
        let composer = Composer(model: model, purpose: .reply(thread: thread.key, inboxID: thread.inboxID, emailID: message.id))
        composer.sender = model.senders.first { $0.account == thread.account && $0.inboxID == thread.inboxID }
        let own = model.inbox(of: thread)?.emailAddress.lowercased()
        let recipients = replyRecipients(message, own: own, all: all)
        composer.to = recipients.to.joined(separator: ", ")
        composer.subject = MailText.replySubject(thread.subject ?? message.subject)
        composer.replyAllCopies = replyRecipients(message, own: own, all: true).cc
        composer.replyAll = all
        let body = message.text ?? MailText.plainText(html: message.html ?? "")
        composer.text = signed(signature) + MailText.quote(body, from: MailAddress(message.from).displayName, date: message.receivedAt)
        composer.markClean()
        return composer
    }

    public static func forward(_ model: MailModel, thread: MailThread, message: ThreadMessage, signature: String = "") -> Composer {
        let composer = Composer(model: model, purpose: .forward(thread: thread.key, inboxID: thread.inboxID, emailID: message.id))
        composer.sender = model.senders.first { $0.account == thread.account && $0.inboxID == thread.inboxID }
        composer.subject = MailText.forwardSubject(thread.subject ?? message.subject)
        composer.text = signed(signature)
        composer.markClean()
        return composer
    }

    /// A reply to an email from the log, outside any inbox.
    public static func reply(_ model: MailModel, email: LogEmail, body: EmailBody?, signature: String = "") -> Composer {
        let composer = Composer(model: model, purpose: .new)
        let answered = email.direction == .received ? (email.replyTo.isEmpty ? [email.from] : email.replyTo) : email.to
        composer.to = answered.joined(separator: ", ")
        composer.useAddress(email.direction == .received ? email.to.first : email.from, account: email.account)
        composer.subject = MailText.replySubject(email.subject)
        if let id = email.messageID {
            composer.headers["In-Reply-To"] = id
            composer.headers["References"] = [body?.headers.first { $0.key.lowercased() == "references" }?.value, id].compactMap(\.self).joined(separator: " ")
        }
        let quoted = body.map { $0.text ?? MailText.plainText(html: $0.html ?? "") } ?? ""
        composer.text = signed(signature) + MailText.quote(quoted, from: MailAddress(email.from).displayName, date: email.createdAt)
        composer.markClean()
        return composer
    }

    public static func forward(_ model: MailModel, email: LogEmail, body: EmailBody?, signature: String = "") -> Composer {
        let composer = Composer(model: model, purpose: .new)
        composer.useAddress(email.direction == .received ? email.to.first : email.from, account: email.account)
        composer.subject = MailText.forwardSubject(email.subject)
        let quoted = body.map { $0.text ?? MailText.plainText(html: $0.html ?? "") } ?? ""
        composer.text = signed(signature) + """


        Forwarded message
        From: \(email.from)
        Date: \(email.createdAt.formatted(date: .abbreviated, time: .shortened))
        Subject: \(email.subject ?? "")
        To: \(email.to.joined(separator: ", "))

        \(quoted)
        """
        composer.markClean()
        return composer
    }

    public static func edit(_ model: MailModel, draft: Draft) -> Composer {
        let composer = Composer(model: model, purpose: .new)
        composer.draftID = draft.id
        composer.draftThread = draft.threadID
        composer.draftReplyTo = draft.replyToEmailID
        composer.sender = model.senders.first { $0.account == draft.account && $0.inboxID == draft.inboxID }
        composer.to = draft.to.joined(separator: ", ")
        composer.cc = draft.cc.joined(separator: ", ")
        composer.bcc = draft.bcc.joined(separator: ", ")
        composer.showsCopies = !draft.cc.isEmpty || !draft.bcc.isEmpty
        composer.subject = draft.subject ?? ""
        composer.savedFiles = draft.attachments
        composer.isLoading = true
        Task {
            do {
                let body = try await model.draftBody(draft)
                composer.text = body.text ?? MailText.plainText(html: body.html ?? "")
                composer.isLoading = false
                composer.markClean()
            } catch {
                // Saving now would replace the body with nothing, so the draft stays read-only until it loads.
                composer.error = "This draft couldn’t be opened. \(error.localizedDescription)"
            }
        }
        composer.markClean()
        return composer
    }

    private static func signed(_ signature: String) -> String {
        signature.isEmpty ? "" : "\n\n\(signature)"
    }

    static func replyRecipients(_ message: ThreadMessage, own: String?, all: Bool) -> (to: [String], cc: [String]) {
        var to = message.direction == .outbound ? message.to : (message.replyTo.isEmpty ? [message.from] : message.replyTo)
        if message.direction == .inbound, let own { to = to.filter { MailAddress($0).email.lowercased() != own }; if to.isEmpty { to = [message.from] } }
        guard all else { return (to, []) }
        let used = Set(to.map { MailAddress($0).email.lowercased() })
        let others = (message.direction == .inbound ? message.to : []) + message.cc
        return (to, others.filter { let email = MailAddress($0).email.lowercased(); return email != own && !used.contains(email) })
    }

    private func preferredSender() -> MailModel.Sender? {
        switch model.mailbox {
        case let .inbox(key): model.senders.first { $0.account == key.account && $0.inboxID == key.id } ?? model.senders.first
        case let .emails(account?, _): model.senders.first { $0.account == account } ?? model.senders.first
        default: model.senders.first
        }
    }

    private func useAddress(_ raw: String?, account: UUID) {
        let address = raw.map { MailAddress($0).email } ?? ""
        // Sent directly, not through an inbox: the original isn't in one, and the threading headers must be ours.
        sender = MailModel.Sender(account: account, inboxID: nil, address: address, label: address)
        customFrom = raw ?? ""
    }

    private func markClean() {
        if customFrom.isEmpty, sender?.inboxID == nil { customFrom = sender?.address ?? "" }
        original = content
    }

    // MARK: State

    public var title: String {
        let subject = subject.trimmingCharacters(in: .whitespaces)
        if !subject.isEmpty { return subject }
        return "New Message"
    }

    /// Resend addresses replies itself, so those fields are shown but can't be edited.
    public var fixedRecipients: Bool { if case .reply = purpose { true } else { false } }
    public var isForward: Bool { if case .forward = purpose { true } else { false } }
    public var canChooseSender: Bool { if case .new = purpose { draftID == nil && headers.isEmpty } else { false } }
    /// Only inboxes hold drafts, and Resend has no drafts for forwards.
    public var canSaveDraft: Bool { !isLoading && !isForward && sender?.inboxID != nil }
    public var isDirty: Bool { !isFinished && !isLoading && content != original }
    public var isBusy: Bool { isSending || isSaving }

    private var message: OutgoingMessage {
        OutgoingMessage(to: MailAddress.list(to), cc: MailAddress.list(cc), bcc: MailAddress.list(bcc),
                        subject: subject.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces), text: text, files: files)
    }

    /// Drafts name every recipient; Resend only works out Reply All for a direct reply.
    private var draftMessage: OutgoingMessage {
        var message = message
        if replyAll {
            let used = Set((message.to + message.cc).map { MailAddress($0).email.lowercased() })
            message.cc = replyAllCopies.filter { !used.contains(MailAddress($0).email.lowercased()) } + message.cc
        }
        return message
    }

    private var content: Content {
        Content(message: message, from: sender?.inboxID == nil ? customFrom : sender?.id, replyAll: replyAll, savedFiles: savedFiles.count)
    }

    public var attachedBytes: Int { files.reduce(0) { $0 + $1.data.count } + savedFiles.reduce(0) { $0 + ($1.size ?? 0) } }

    /// What's still missing before this can be sent.
    public func problem() -> String? {
        let message = message
        guard let sender else { return "Choose which address to send from." }
        if sender.inboxID == nil, !MailAddress(customFrom).isValid { return "Enter an address on one of your verified domains in From." }
        if message.to.isEmpty { return "Add at least one recipient." }
        if let bad = (message.to + message.cc + message.bcc).first(where: { !MailAddress($0).isValid }) { return "“\(bad)” isn’t an email address." }
        if message.to.count + message.cc.count + message.bcc.count > 50 { return "Resend allows at most 50 recipients." }
        if message.subject.isEmpty { return "Add a subject." }
        if !isForward, message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Write a message first." }
        if attachedBytes > OutgoingMessage.maxAttachmentBytes { return "Attachments can be up to 25 MB in total." }
        return nil
    }

    public func removeSavedFiles() { savedFiles = [] }

    public func attach(_ urls: [URL]) {
        // Resend can only keep a draft's attachments or replace them all.
        guard savedFiles.isEmpty else { error = "Remove this draft’s saved attachments before adding others."; return }
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .contentTypeKey])
                guard values.isRegularFile == true else { error = "“\(url.lastPathComponent)” is a folder. Compress it first."; continue }
                guard attachedBytes + (values.fileSize ?? 0) <= OutgoingMessage.maxAttachmentBytes else {
                    error = "“\(url.lastPathComponent)” doesn’t fit. Attachments can be up to 25 MB in total."
                    continue
                }
                let type = values.contentType?.preferredMIMEType ?? "application/octet-stream"
                files.append(.init(name: url.lastPathComponent, data: try Data(contentsOf: url), contentType: type))
            } catch { self.error = error.localizedDescription }
        }
    }

    // MARK: Sending

    public func send() async {
        guard !isBusy, !isLoading else { return }
        if let problem = problem() { error = problem; return }
        guard let sender else { return }
        isSending = true
        error = nil
        defer { isSending = false }
        let message = message
        let content = content
        let repeated = attempt?.content == content
        let key = repeated ? attempt!.key : UUID().uuidString
        attempt = (content, key)
        do {
            let client = try model.clientForSending(sender.account)
            switch purpose {
            case let .reply(thread, inbox, email) where draftID == nil:
                try await client.reply(inbox: inbox, thread: thread.id, email: email, message: message, replyAll: replyAll, key: key)
                model.didSend(account: sender.account, thread: thread)
            case let .forward(thread, inbox, email):
                try await client.forward(inbox: inbox, thread: thread.id, email: email, message: message, key: key)
                model.didSend(account: sender.account, thread: thread)
            default:
                if let inbox = sender.inboxID {
                    if let draftID {
                        // On a repeat the draft is already up to date, and may even have been sent.
                        if !repeated { try await client.updateDraft(inbox: inbox, draft: draftID, message: draftMessage, replacingFiles: replacesFiles) }
                    } else {
                        draftID = try await client.createDraft(inbox: inbox, message: message, thread: nil, replyTo: nil, key: "draft-" + key)
                    }
                    try await client.sendDraft(inbox: inbox, draft: draftID!, key: key)
                    model.removeDraft(ItemKey(account: sender.account, id: draftID!))
                } else {
                    try await client.send(from: customFrom, message: message, headers: headers, key: key)
                }
                model.didSend(account: sender.account, thread: draftThread.map { ItemKey(account: sender.account, id: $0) })
            }
            isFinished = true
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Saved attachments are kept by leaving them out of the update; new ones replace the whole list.
    private var replacesFiles: Bool { savedFiles.isEmpty }

    public func saveDraft() async -> Bool {
        guard !isBusy, let sender, let inbox = sender.inboxID, canSaveDraft else { return false }
        isSaving = true
        error = nil
        defer { isSaving = false }
        let saving = content
        do {
            let client = try model.clientForSending(sender.account)
            if let draftID {
                try await client.updateDraft(inbox: inbox, draft: draftID, message: draftMessage, replacingFiles: replacesFiles)
            } else {
                var thread: String?, replyTo: String?
                if case let .reply(key, _, email) = purpose { thread = key.id; replyTo = email }
                let id = try await client.createDraft(inbox: inbox, message: draftMessage, thread: thread, replyTo: replyTo, key: UUID().uuidString)
                // Resend keeps one reply draft per message and hands back the existing one unchanged.
                if thread != nil { try await client.updateDraft(inbox: inbox, draft: id, message: draftMessage, replacingFiles: true) }
                draftID = id
                draftThread = thread
            }
            original = saving
            await model.refreshDrafts(account: sender.account, inbox: inbox)
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    public func discard() { isFinished = true }
}
