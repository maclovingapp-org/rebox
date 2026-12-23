import Foundation

public enum ResendError: Error, Equatable, LocalizedError {
    case invalidKey
    /// A sending-only key: it can't read inboxes or emails.
    case restrictedKey
    case notFound(String)
    case rateLimited
    case rejected(String)
    case server(Int)
    case offline
    case network(String)
    case badResponse

    public var errorDescription: String? {
        switch self {
        case .invalidKey: "Resend didn’t accept this API key. Check that it’s complete and hasn’t been deleted."
        case .restrictedKey: "This API key can only send email. Create one with Full access in Resend, then use that."
        case let .notFound(message), let .rejected(message): message
        case .rateLimited: "Resend is receiving too many requests from this account. Rebox will try again shortly."
        case let .server(status): "Resend had a problem (error \(status)). Try again in a moment."
        case .offline: "You’re offline."
        case let .network(message): message
        case .badResponse: "Resend sent a reply Rebox couldn’t read."
        }
    }

    /// Whether the key itself needs the person's attention.
    public var needsNewKey: Bool { self == .invalidKey || self == .restrictedKey }
}

/// Everything Rebox asks of Resend, so tests and sample data can stand in for it.
public protocol ResendAPI: Sendable {
    func inboxes() async throws -> [Inbox]
    func threads(account: UUID, inbox: String, after: String?, limit: Int) async throws -> Page<MailThread>
    func search(account: UUID, inbox: String, query: String) async throws -> [MailThread]
    func messages(inbox: String, thread: String) async throws -> [ThreadMessage]
    func update(inbox: String, thread: String, read: Bool?, folder: Folder?) async throws
    func labels(inbox: String) async throws -> [InboxLabel]
    func setLabels(inbox: String, thread: String, labels: [String]) async throws
    func reply(inbox: String, thread: String, email: String, message: OutgoingMessage, replyAll: Bool, key: String) async throws
    func forward(inbox: String, thread: String, email: String, message: OutgoingMessage, key: String) async throws
    func drafts(account: UUID, inbox: String) async throws -> [Draft]
    func draftBody(inbox: String, draft: String) async throws -> EmailBody
    func createDraft(inbox: String, message: OutgoingMessage, thread: String?, replyTo: String?, key: String) async throws -> String
    func updateDraft(inbox: String, draft: String, message: OutgoingMessage, replacingFiles: Bool) async throws
    func deleteDraft(inbox: String, draft: String) async throws
    func sendDraft(inbox: String, draft: String, key: String) async throws
    func emails(account: UUID, direction: LogEmail.Direction, after: String?, limit: Int) async throws -> Page<LogEmail>
    func body(email: String, direction: LogEmail.Direction) async throws -> EmailBody
    func send(from: String, message: OutgoingMessage, headers: [String: String], key: String) async throws
    func cancel(email: String) async throws
    func attachmentURL(email: String, attachment: String, received: Bool) async throws -> URL
    func domains() async throws -> [Domain]
}

/// Spaces requests out. Resend allows 10 a second for a whole team, shared with the team's own apps, so Rebox
/// keeps to 5 and leaves the rest alone.
actor RequestPacer {
    private let gap: Duration
    private var next: ContinuousClock.Instant = .now

    init(perSecond: Double) {
        gap = perSecond.isFinite ? .seconds(1 / perSecond) : .zero
    }

    func wait() async throws {
        let now = ContinuousClock.now
        let slot = max(now, next)
        next = slot + gap
        if slot > now { try await Task.sleep(until: slot, clock: .continuous) }
    }

    func pause(_ duration: Duration) {
        next = max(next, .now + duration)
    }
}

public struct ResendClient: ResendAPI {
    private let key: String
    private let session: URLSession
    private let pacer: RequestPacer
    private static let base = URL(string: "https://api.resend.com")!

    public init(key: String, session: URLSession? = nil, requestsPerSecond: Double = 5) {
        self.key = key
        self.session = session ?? Self.makeSession()
        pacer = RequestPacer(perSecond: requestsPerSecond)
    }

    private static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.waitsForConnectivity = false
        // Emails must not end up in a shared cache on disk.
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }

    // MARK: Inboxes

    public func inboxes() async throws -> [Inbox] {
        var all: [Inbox] = []
        var after: String?
        repeat {
            let page: ListDTO<InboxDTO> = try await get("inboxes", ["limit": "100", "after": after])
            all += page.data.map(\.model)
            after = page.has_more == true ? page.data.last?.id : nil
        } while after != nil
        return all
    }

    public func threads(account: UUID, inbox: String, after: String?, limit: Int) async throws -> Page<MailThread> {
        let page: ListDTO<ThreadDTO> = try await get("inboxes/\(inbox)/threads", [
            "folders": Folder.all.map(\.rawValue).joined(separator: ","), "limit": String(limit), "after": after,
        ])
        return Page(items: page.data.map { $0.model(account: account, inbox: inbox) }, hasMore: page.has_more ?? false)
    }

    public func search(account: UUID, inbox: String, query: String) async throws -> [MailThread] {
        let words = query.split(separator: " ").prefix(32).joined(separator: " ")
        let page: ListDTO<ThreadDTO> = try await get("inboxes/\(inbox)/threads/search", [
            "query": String(words.prefix(256)), "folders": Folder.all.map(\.rawValue).joined(separator: ","), "limit": "50",
        ])
        return page.data.map { $0.model(account: account, inbox: inbox) }
    }

    public func messages(inbox: String, thread: String) async throws -> [ThreadMessage] {
        var all: [ThreadMessage] = []
        var after: String?
        repeat {
            let page: ListDTO<MessageDTO> = try await get("inboxes/\(inbox)/threads/\(thread)/emails", ["limit": "100", "after": after])
            all += page.data.map(\.model)
            after = page.has_more == true ? page.data.last?.id : nil
        } while after != nil
        return all
    }

    public func update(inbox: String, thread: String, read: Bool?, folder: Folder?) async throws {
        struct Body: Encodable { let read: Bool?; let folder: String? }
        try await call("PATCH", "inboxes/\(inbox)/threads/\(thread)", body: Body(read: read, folder: folder?.rawValue))
    }

    public func labels(inbox: String) async throws -> [InboxLabel] {
        let page: ListDTO<InboxLabel> = try await get("inboxes/\(inbox)/labels", [:])
        return page.data
    }

    public func setLabels(inbox: String, thread: String, labels: [String]) async throws {
        try await call("PUT", "inboxes/\(inbox)/threads/\(thread)/labels", body: ["labels": labels])
    }

    public func reply(inbox: String, thread: String, email: String, message: OutgoingMessage, replyAll: Bool, key: String) async throws {
        // Resend addresses the reply itself, so there's no `to` here.
        var body = MessageBody(message)
        body.to = nil
        body.reply_all = replyAll
        try await call("POST", "inboxes/\(inbox)/threads/\(thread)/emails/\(email)/reply", body: body, idempotencyKey: key)
    }

    public func forward(inbox: String, thread: String, email: String, message: OutgoingMessage, key: String) async throws {
        var body = MessageBody(message)
        if message.text.isEmpty { body.text = nil; body.html = nil }
        try await call("POST", "inboxes/\(inbox)/threads/\(thread)/emails/\(email)/forward", body: body, idempotencyKey: key)
    }

    // MARK: Drafts

    public func drafts(account: UUID, inbox: String) async throws -> [Draft] {
        let page: ListDTO<DraftDTO> = try await get("inboxes/\(inbox)/drafts", ["limit": "100"])
        return page.data.map { $0.model(account: account, inbox: inbox) }
    }

    public func draftBody(inbox: String, draft: String) async throws -> EmailBody {
        let dto: BodyDTO = try await get("inboxes/\(inbox)/drafts/\(draft)", [:])
        return dto.model
    }

    public func createDraft(inbox: String, message: OutgoingMessage, thread: String?, replyTo: String?, key: String) async throws -> String {
        var body = MessageBody(message)
        if thread != nil, message.to.isEmpty { body.to = nil }
        body.thread_id = thread
        body.reply_to_email_id = replyTo
        let created: IDDTO = try await decode(call("POST", "inboxes/\(inbox)/drafts", body: body, idempotencyKey: key))
        return created.id
    }

    public func updateDraft(inbox: String, draft: String, message: OutgoingMessage, replacingFiles: Bool) async throws {
        var body = MessageBody(message)
        // Leaving `attachments` out keeps the ones already on the draft.
        if !replacingFiles { body.attachments = nil } else if body.attachments == nil { body.attachments = [] }
        try await call("PATCH", "inboxes/\(inbox)/drafts/\(draft)", body: body)
    }

    public func deleteDraft(inbox: String, draft: String) async throws {
        try await call("DELETE", "inboxes/\(inbox)/drafts/\(draft)")
    }

    public func sendDraft(inbox: String, draft: String, key: String) async throws {
        try await call("POST", "inboxes/\(inbox)/drafts/\(draft)/send", idempotencyKey: key)
    }

    // MARK: All emails

    public func emails(account: UUID, direction: LogEmail.Direction, after: String?, limit: Int) async throws -> Page<LogEmail> {
        let page: ListDTO<EmailDTO> = try await get(direction == .sent ? "emails" : "emails/receiving", ["limit": String(limit), "after": after])
        return Page(items: page.data.map { $0.model(account: account, direction: direction) }, hasMore: page.has_more ?? false)
    }

    public func body(email: String, direction: LogEmail.Direction) async throws -> EmailBody {
        let dto: BodyDTO = try await get(direction == .sent ? "emails/\(email)" : "emails/receiving/\(email)", [:])
        var body = dto.model
        if direction == .sent {
            // Sent emails list their attachments separately. Not having them shouldn't hide the message.
            let files: ListDTO<AttachmentDTO>? = try? await get("emails/\(email)/attachments", ["limit": "100"])
            body.attachments = files?.data.map(\.model) ?? []
        }
        return body
    }

    public func send(from: String, message: OutgoingMessage, headers: [String: String], key: String) async throws {
        var body = MessageBody(message)
        body.from = from
        body.headers = headers.isEmpty ? nil : headers
        try await call("POST", "emails", body: body, idempotencyKey: key)
    }

    public func cancel(email: String) async throws {
        try await call("POST", "emails/\(email)/cancel")
    }

    public func attachmentURL(email: String, attachment: String, received: Bool) async throws -> URL {
        struct DTO: Decodable { let download_url: URL }
        let dto: DTO = try await get("emails/\(received ? "receiving/" : "")\(email)/attachments/\(attachment)", [:])
        guard dto.download_url.scheme == "https" else { throw ResendError.badResponse }
        return dto.download_url
    }

    public func domains() async throws -> [Domain] {
        struct DTO: Decodable {
            struct Capabilities: Decodable { let sending: String? }
            let id: String, name: String, status: String
            let capabilities: Capabilities?
        }
        let page: ListDTO<DTO> = try await get("domains", ["limit": "100"])
        return page.data.map { Domain(id: $0.id, name: $0.name, status: $0.status, canSend: $0.status == "verified" && $0.capabilities?.sending != "disabled") }
    }

    // MARK: Transport

    private func get<T: Decodable>(_ path: String, _ query: [String: String?]) async throws -> T {
        try await decode(call("GET", path, query: query))
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do { return try Self.decoder.decode(T.self, from: data) } catch { throw ResendError.badResponse }
    }

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            guard let date = MailText.date(try container.decode(String.self)) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown date format")
            }
            return date
        }
        return decoder
    }()

    @discardableResult
    private func call(_ method: String, _ path: String, query: [String: String?] = [:], idempotencyKey: String? = nil) async throws -> Data {
        try await call(method, path, query: query, payload: nil, idempotencyKey: idempotencyKey)
    }

    @discardableResult
    private func call(_ method: String, _ path: String, body: some Encodable, idempotencyKey: String? = nil) async throws -> Data {
        try await call(method, path, query: [:], payload: JSONEncoder().encode(body), idempotencyKey: idempotencyKey)
    }

    private func call(_ method: String, _ path: String, query: [String: String?], payload: Data?, idempotencyKey: String?) async throws -> Data {
        var components = URLComponents(url: Self.base.appending(path: path), resolvingAgainstBaseURL: false)!
        let items = query.compactMap { name, value in value.map { URLQueryItem(name: name, value: $0) } }.sorted { $0.name < $1.name }
        if !items.isEmpty { components.queryItems = items }
        // URLComponents leaves "+" alone, which a server reads as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("Rebox", forHTTPHeaderField: "User-Agent")
        if let payload {
            request.httpBody = payload
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let idempotencyKey { request.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key") }

        // Only what's safe to repeat is retried: everything but a POST without an idempotency key.
        let repeatable = method != "POST" || idempotencyKey != nil
        var attempt = 0
        while true {
            attempt += 1
            try await pacer.wait()
            let (data, response): (Data, URLResponse)
            do {
                (data, response) = try await session.data(for: request)
            } catch let error as URLError {
                if error.code == .cancelled { throw CancellationError() }
                throw error.code == .notConnectedToInternet ? ResendError.offline : ResendError.network(error.localizedDescription)
            }
            guard let http = response as? HTTPURLResponse else { throw ResendError.badResponse }
            if (200 ..< 300).contains(http.statusCode) { return data }
            let failure = Self.error(status: http.statusCode, data: data)
            if failure == .rateLimited, repeatable, attempt < 3 {
                let delay = min(http.value(forHTTPHeaderField: "retry-after").flatMap(Double.init) ?? 1, 30)
                await pacer.pause(.seconds(max(delay, 0.5)))
                continue
            }
            throw failure
        }
    }

    static func error(status: Int, data: Data) -> ResendError {
        struct DTO: Decodable { let name: String?; let message: String? }
        let dto = try? JSONDecoder().decode(DTO.self, from: data)
        let message = dto?.message ?? "Resend refused the request (error \(status))."
        if dto?.name == "restricted_api_key" { return .restrictedKey }
        switch status {
        case 401: return .invalidKey
        case 403 where dto?.name == "invalid_api_key": return .invalidKey
        case 404: return .notFound(message)
        case 429 where dto?.name?.hasSuffix("quota_exceeded") != true: return .rateLimited
        case 500...: return .server(status)
        default: return .rejected(message)
        }
    }
}

// MARK: - Wire format

/// Skips entries it can't read, so one odd email doesn't hide the rest.
private struct ListDTO<T: Decodable>: Decodable {
    let data: [T]
    let has_more: Bool?

    private struct Lossy: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    enum CodingKeys: CodingKey { case data, has_more }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        data = try container.decode([Lossy].self, forKey: .data).compactMap(\.value)
        has_more = try container.decodeIfPresent(Bool.self, forKey: .has_more)
    }
}

private struct IDDTO: Decodable { let id: String }

private struct InboxDTO: Decodable {
    let id: String, name: String?, email_address: String, from_name: String?, unread: Int?, last_received: Date?
    var model: Inbox { Inbox(id: id, name: name, emailAddress: email_address, fromName: from_name, unread: unread ?? 0, lastReceived: last_received) }
}

private struct ThreadDTO: Decodable {
    let id: String, subject: String?, from: String?, to: [String]?, cc: [String]?, labels: [InboxLabel]?
    let email_count: Int?, has_attachment: Bool?, has_draft: Bool?, read: Bool, received_at: Date, folder: Folder

    func model(account: UUID, inbox: String) -> MailThread {
        MailThread(id: id, subject: subject, from: from, to: to ?? [], cc: cc ?? [], labels: labels ?? [], emailCount: email_count ?? 1,
                   hasAttachment: has_attachment ?? false, hasDraft: has_draft ?? false, read: read, receivedAt: received_at,
                   folder: folder, account: account, inboxID: inbox)
    }
}

private struct AttachmentDTO: Decodable {
    let id: String, filename: String?, size: Int?, content_type: String?, content_disposition: String?
    var model: Attachment { Attachment(id: id, filename: filename, size: size, contentType: content_type, contentDisposition: content_disposition) }
}

private struct MessageDTO: Decodable {
    let id: String, direction: ThreadMessage.Direction, from: String
    let to: [String]?, cc: [String]?, bcc: [String]?, reply_to: [String]?
    let subject: String?, message_id: String?, html: String?, text: String?, attachments: [AttachmentDTO]?, read: Bool?, received_at: Date

    var model: ThreadMessage {
        ThreadMessage(id: id, direction: direction, from: from, to: to ?? [], cc: cc ?? [], bcc: bcc ?? [], replyTo: reply_to ?? [],
                      subject: subject, messageID: message_id, html: html, text: text, attachments: attachments?.map(\.model) ?? [],
                      read: read ?? true, receivedAt: received_at)
    }
}

private struct EmailDTO: Decodable {
    let id: String, from: String, to: [String]?, cc: [String]?, bcc: [String]?, reply_to: [String]?
    let subject: String?, message_id: String?, created_at: Date, last_event: String?, scheduled_at: Date?, attachments: [AttachmentDTO]?

    func model(account: UUID, direction: LogEmail.Direction) -> LogEmail {
        LogEmail(id: id, direction: direction, from: from, to: to ?? [], cc: cc ?? [], bcc: bcc ?? [], replyTo: reply_to ?? [],
                 subject: subject, messageID: message_id, createdAt: created_at, lastEvent: last_event, scheduledAt: scheduled_at,
                 attachments: attachments?.map(\.model) ?? [], account: account)
    }
}

private struct BodyDTO: Decodable {
    struct Authentication: Decodable { let spf: String?, dkim: String?, dmarc: String? }
    let html: String?, text: String?, headers: [String: String]?, attachments: [AttachmentDTO]?, authentication: Authentication?

    var model: EmailBody {
        EmailBody(html: html, text: text, headers: headers ?? [:], attachments: attachments?.map(\.model) ?? [],
                  authentication: authentication.map { .init(spf: $0.spf, dkim: $0.dkim, dmarc: $0.dmarc) })
    }
}

private struct DraftDTO: Decodable {
    let id: String, to: [String]?, cc: [String]?, bcc: [String]?, subject: String?, snippet: String?
    let thread_id: String?, reply_to_email_id: String?, updated_at: Date, attachments: [AttachmentDTO]?

    func model(account: UUID, inbox: String) -> Draft {
        Draft(id: id, to: to ?? [], cc: cc ?? [], bcc: bcc ?? [], subject: subject, snippet: snippet, threadID: thread_id,
              replyToEmailID: reply_to_email_id, updatedAt: updated_at, attachments: attachments?.map(\.model) ?? [], account: account, inboxID: inbox)
    }
}

private struct MessageBody: Encodable {
    struct File: Encodable { let filename: String, content: String, content_type: String }

    var from: String?
    var to: [String]?
    var cc: [String]?
    var bcc: [String]?
    var subject: String?
    var text: String?
    var html: String?
    var attachments: [File]?
    var headers: [String: String]?
    var reply_all: Bool?
    var thread_id: String?
    var reply_to_email_id: String?

    init(_ message: OutgoingMessage) {
        to = message.to
        cc = message.cc
        bcc = message.bcc
        subject = message.subject.isEmpty ? nil : message.subject
        text = message.text
        html = MailText.html(plain: message.text)
        attachments = message.files.isEmpty ? nil : message.files.map {
            File(filename: $0.name, content: $0.data.base64EncodedString(), content_type: $0.contentType)
        }
    }
}
