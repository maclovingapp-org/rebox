import Foundation
import ReboxCore

/// Stands in for Resend in tests and screenshots. Holds one team's mail in memory.
public final class FakeResend: ResendAPI, @unchecked Sendable {
    private let lock = NSRecursiveLock()
    private var storedInboxes: [Inbox] = []
    private var storedThreads: [MailThread] = []
    private var storedMessages: [String: [ThreadMessage]] = [:]
    private var storedEmails: [LogEmail] = []
    private var storedBodies: [String: EmailBody] = [:]
    private var storedDrafts: [Draft] = []
    private var storedDomains: [Domain] = []
    private var storedLabels: [InboxLabel] = []
    private var failure: ResendError?
    private var failOn: Set<String> = []
    private var delay: Duration = .zero
    private var log: [String] = []
    private var outgoing: [OutgoingMessage] = []

    public init() {}

    private func get<T>(_ path: KeyPath<FakeResend, T>) -> T { lock.withLock { self[keyPath: path] } }
    private func set<T>(_ path: ReferenceWritableKeyPath<FakeResend, T>, _ value: T) { lock.withLock { self[keyPath: path] = value } }

    public var inboxList: [Inbox] { get { get(\.storedInboxes) } set { set(\.storedInboxes, newValue) } }
    public var threadList: [MailThread] { get { get(\.storedThreads) } set { set(\.storedThreads, newValue) } }
    public var messageLists: [String: [ThreadMessage]] { get { get(\.storedMessages) } set { set(\.storedMessages, newValue) } }
    public var emailList: [LogEmail] { get { get(\.storedEmails) } set { set(\.storedEmails, newValue) } }
    public var bodyList: [String: EmailBody] { get { get(\.storedBodies) } set { set(\.storedBodies, newValue) } }
    public var draftList: [Draft] { get { get(\.storedDrafts) } set { set(\.storedDrafts, newValue) } }
    public var domainList: [Domain] { get { get(\.storedDomains) } set { set(\.storedDomains, newValue) } }
    public var labelList: [InboxLabel] { get { get(\.storedLabels) } set { set(\.storedLabels, newValue) } }
    /// Fails every call, or only those named in `failingCalls` when that isn't empty.
    public var error: ResendError? { get { get(\.failure) } set { set(\.failure, newValue) } }
    public var failingCalls: Set<String> { get { get(\.failOn) } set { set(\.failOn, newValue) } }
    public var latency: Duration { get { get(\.delay) } set { set(\.delay, newValue) } }
    /// Every call made, such as "update t1" or "send key".
    public var calls: [String] { lock.withLock { log } }
    public var sent: [OutgoingMessage] { lock.withLock { outgoing } }
    public func clearCalls() { set(\.log, []) }

    private func record(_ name: String, _ detail: String = "") async throws {
        let (error, names, delay) = lock.withLock {
            log.append(detail.isEmpty ? name : "\(name) \(detail)")
            return (failure, failOn, self.delay)
        }
        if delay > .zero { try await Task.sleep(for: delay) }
        if let error, names.isEmpty || names.contains(name) { throw error }
    }

    private func slice<T>(_ items: [T], after: String?, limit: Int, id: (T) -> String) -> Page<T> {
        let start = after.flatMap { cursor in items.firstIndex { id($0) == cursor } }.map { $0 + 1 } ?? 0
        let end = min(start + limit, items.count)
        return Page(items: Array(items[start ..< end]), hasMore: end < items.count)
    }

    public func inboxes() async throws -> [Inbox] { try await record("inboxes"); return inboxList }

    public func threads(account: UUID, inbox: String, after: String?, limit: Int) async throws -> Page<MailThread> {
        // Read before the wait, as a slow reply would be.
        let found = threadList.filter { $0.inboxID == inbox }.sorted { $0.receivedAt > $1.receivedAt }.map { thread in var thread = thread; thread.account = account; return thread }
        try await record("threads", after.map { "\(inbox) after \($0)" } ?? inbox)
        return slice(found, after: after, limit: limit, id: \.id)
    }

    public func search(account: UUID, inbox: String, query: String) async throws -> [MailThread] {
        try await record("search", query)
        return threadList.filter { thread in
            thread.inboxID == inbox && (messageLists[thread.id] ?? []).contains { ($0.text ?? "").localizedCaseInsensitiveContains(query) }
        }.map { thread in var thread = thread; thread.account = account; return thread }
    }

    public func messages(inbox: String, thread: String) async throws -> [ThreadMessage] { try await record("messages", thread); return messageLists[thread] ?? [] }

    public func update(inbox: String, thread: String, read: Bool?, folder: Folder?) async throws {
        try await record("update", "\(thread)\(read.map { " read=\($0)" } ?? "")\(folder.map { " folder=\($0.rawValue)" } ?? "")")
        lock.withLock {
            guard let index = storedThreads.firstIndex(where: { $0.id == thread }) else { return }
            if let read { storedThreads[index].read = read }
            if let folder { storedThreads[index].folder = folder }
        }
    }

    public func labels(inbox: String) async throws -> [InboxLabel] { try await record("labels"); return labelList }

    public func setLabels(inbox: String, thread: String, labels: [String]) async throws {
        try await record("setLabels", "\(thread) \(labels.joined(separator: ","))")
        lock.withLock {
            guard let index = storedThreads.firstIndex(where: { $0.id == thread }) else { return }
            storedThreads[index].labels = storedLabels.filter { labels.contains($0.id) }
        }
    }

    private func keep(_ message: OutgoingMessage) { lock.withLock { outgoing.append(message) } }

    public func reply(inbox: String, thread: String, email: String, message: OutgoingMessage, replyAll: Bool, key: String) async throws {
        keep(message); try await record("reply", "\(email) all=\(replyAll) \(key)")
    }

    public func forward(inbox: String, thread: String, email: String, message: OutgoingMessage, key: String) async throws {
        keep(message); try await record("forward", "\(email) \(key)")
    }

    public func drafts(account: UUID, inbox: String) async throws -> [Draft] {
        try await record("drafts", inbox)
        return draftList.filter { $0.inboxID == inbox }.map { draft in var draft = draft; draft.account = account; return draft }
    }

    public func draftBody(inbox: String, draft: String) async throws -> EmailBody { try await record("draftBody", draft); return bodyList[draft] ?? EmailBody(html: nil, text: "") }

    public func createDraft(inbox: String, message: OutgoingMessage, thread: String?, replyTo: String?, key: String) async throws -> String {
        keep(message); try await record("createDraft", inbox)
        let id = "draft-\(draftList.count + 1)"
        draftList.append(Draft(id: id, to: message.to, cc: message.cc, bcc: message.bcc, subject: message.subject, snippet: message.text,
                               threadID: thread, replyToEmailID: replyTo, updatedAt: .now, account: UUID(), inboxID: inbox))
        return id
    }

    public func updateDraft(inbox: String, draft: String, message: OutgoingMessage, replacingFiles: Bool) async throws {
        keep(message); try await record("updateDraft", "\(draft) files=\(replacingFiles)")
    }

    public func deleteDraft(inbox: String, draft: String) async throws { try await record("deleteDraft", draft); lock.withLock { storedDrafts.removeAll { $0.id == draft } } }
    public func sendDraft(inbox: String, draft: String, key: String) async throws { try await record("sendDraft", "\(draft) \(key)"); lock.withLock { storedDrafts.removeAll { $0.id == draft } } }

    public func emails(account: UUID, direction: LogEmail.Direction, after: String?, limit: Int) async throws -> Page<LogEmail> {
        try await record("emails", direction.rawValue)
        let found = emailList.filter { $0.direction == direction }.sorted { $0.createdAt > $1.createdAt }.map { email in var email = email; email.account = account; return email }
        return slice(found, after: after, limit: limit, id: \.id)
    }

    public func body(email: String, direction: LogEmail.Direction) async throws -> EmailBody { try await record("body", email); return bodyList[email] ?? EmailBody(html: nil, text: "Body") }
    public func send(from: String, message: OutgoingMessage, headers: [String: String], key: String) async throws { keep(message); try await record("send", "\(from) \(key)") }
    public func cancel(email: String) async throws { try await record("cancel", email) }
    public func attachmentURL(email: String, attachment: String, received: Bool) async throws -> URL { try await record("attachment"); throw ResendError.badResponse }
    public func domains() async throws -> [Domain] { try await record("domains"); return domainList }
}

/// Settings that are never written to disk.
public final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: Any] = [:]
    public override func object(forKey name: String) -> Any? { values[name] }
    public override func data(forKey name: String) -> Data? { values[name] as? Data }
    public override func set(_ value: Any?, forKey name: String) { values[name] = value }
}
