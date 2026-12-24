import Foundation
import Observation

/// What the sidebar selects.
public enum Mailbox: Hashable, Codable, Sendable {
    /// A folder across every account.
    case folder(Folder)
    case unread
    case drafts
    /// One inbox.
    case inbox(ItemKey)
    /// Resend's log of emails, for one account or all of them. `nil` direction means sent and received.
    case emails(account: UUID?, direction: LogEmail.Direction?)
}

/// What a single inbox shows.
public enum InboxView: Hashable, Codable, Sendable {
    case folder(Folder)
    case drafts
}

public enum ItemID: Hashable, Sendable {
    case thread(ItemKey)
    case email(ItemKey)
    case draft(ItemKey)
}

public enum ListItem: Identifiable, Hashable, Sendable {
    case thread(MailThread)
    case email(LogEmail)
    case draft(Draft)

    public var id: ItemID {
        switch self {
        case let .thread(thread): .thread(thread.key)
        case let .email(email): .email(email.key)
        case let .draft(draft): .draft(draft.key)
        }
    }

    public var date: Date {
        switch self {
        case let .thread(thread): thread.receivedAt
        case let .email(email): email.createdAt
        case let .draft(draft): draft.updatedAt
        }
    }
}

public struct SyncStatus: Equatable, Sendable {
    public var isSyncing = false
    public var lastSync: Date?
    public var error: String?
    public var needsNewKey = false

    public init(isSyncing: Bool = false, lastSync: Date? = nil, error: String? = nil, needsNewKey: Bool = false) {
        self.isSyncing = isSyncing
        self.lastSync = lastSync
        self.error = error
        self.needsNewKey = needsNewKey
    }
}

/// A short message at the bottom of the window, with Undo when there's something to undo.
public struct Notice: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let text: String
    public let isError: Bool
    public let canUndo: Bool
}

/// A change to threads, such as Archive. Also the inverse that Undo performs.
public struct ThreadChange: Sendable {
    public var read: Bool?
    public var folder: Folder?
    public init(read: Bool? = nil, folder: Folder? = nil) {
        self.read = read
        self.folder = folder
    }
}

/// The app's state: accounts, mail and syncing. Every screen reads from here.
@MainActor
@Observable
public final class MailModel {
    public private(set) var accounts: [Account] = []
    public private(set) var inboxes: [UUID: [Inbox]] = [:]
    public private(set) var threads: [ItemKey: MailThread] = [:]
    public private(set) var emails: [ItemKey: LogEmail] = [:]
    public private(set) var drafts: [ItemKey: Draft] = [:]
    public private(set) var labels: [ItemKey: [InboxLabel]] = [:]
    public private(set) var domains: [UUID: [Domain]] = [:]
    public private(set) var status: [UUID: SyncStatus] = [:]
    public private(set) var messages: [ItemKey: [ThreadMessage]] = [:]
    public private(set) var bodies: [ItemKey: EmailBody] = [:]
    public private(set) var detailErrors: [ItemKey: String] = [:]
    public private(set) var isLoadingMore = false
    public private(set) var isSearching = false
    public private(set) var isReady = false
    public var notice: Notice?

    public var mailbox: Mailbox = .folder(.inbox) {
        didSet {
            guard mailbox != oldValue else { return }
            selection = []
            inboxView = .folder(.inbox)
            labelFilter = nil
            unreadOnly = false
            keptVisible = []
        }
    }

    public var inboxView: InboxView = .folder(.inbox) { didSet { if inboxView != oldValue { selection = []; labelFilter = nil } } }
    public var labelFilter: InboxLabel?
    public var unreadOnly = false { didSet { if !unreadOnly { keptVisible = [] } } }
    public var search = "" { didSet { if search != oldValue { searchChanged() } } }
    public var selection: Set<ItemID> = []

    /// Called with threads that just arrived, for notifications. Never on an account's first sync.
    @ObservationIgnored public var onArrival: (([MailThread]) -> Void)?

    @ObservationIgnored private let store: MailStore
    @ObservationIgnored private let keys: KeyStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let makeClient: @Sendable (String) -> ResendAPI
    @ObservationIgnored private var clients: [UUID: ResendAPI] = [:]
    @ObservationIgnored private var hasSynced: Set<UUID> = []
    @ObservationIgnored private var syncTasks: [UUID: (id: UUID, full: Bool, task: Task<Void, Never>)] = [:]
    /// Threads being changed right now (count), and when each was last changed, so a sync that started earlier can't undo it.
    @ObservationIgnored private var inFlight: [ItemKey: Int] = [:]
    /// The last request about each thread. The next one waits for it, so Undo can't overtake what it undoes.
    @ObservationIgnored private var lastRequest: [ItemKey: Task<Void, Never>] = [:]
    @ObservationIgnored private var changedAt: [ItemKey: Date] = [:]
    private var moreThreads: [ItemKey: Bool] = [:]
    private var moreEmails: [String: Bool] = [:]
    /// The last item of the oldest page read, where "Load Older Mail" carries on. Not simply the oldest item: search can find older ones.
    @ObservationIgnored private var threadCursors: [ItemKey: String] = [:]
    @ObservationIgnored private var emailCursors: [String: String] = [:]
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    private var searchedIDs: Set<ItemKey> = []
    /// Threads that stay in an unread-only list after being read, until the person moves on.
    private var keptVisible: Set<ItemKey> = []
    @ObservationIgnored private var undo: [(ItemKey, ThreadChange)] = []

    private static let accountsKey = "accounts"
    static let pageSize = 100

    public init(
        store: MailStore, keys: KeyStore = KeychainStore(), defaults: UserDefaults = .standard,
        makeClient: @escaping @Sendable (String) -> ResendAPI = { ResendClient(key: $0) }
    ) {
        self.store = store
        self.keys = keys
        self.defaults = defaults
        self.makeClient = makeClient
        if let data = defaults.data(forKey: Self.accountsKey), let saved = try? JSONDecoder().decode([Account].self, from: data) {
            accounts = saved
        }
    }

    /// Loads the local copy. Call once, before syncing.
    public func load() async {
        guard !isReady else { return }
        let snapshot = await store.snapshot()
        let known = Set(accounts.map(\.id))
        inboxes = snapshot.inboxes.filter { known.contains($0.key) }
        threads = Dictionary(snapshot.threads.filter { known.contains($0.account) }.map { ($0.key, $0) }, uniquingKeysWith: { $1 })
        emails = Dictionary(snapshot.emails.filter { known.contains($0.account) }.map { ($0.key, $0) }, uniquingKeysWith: { $1 })
        drafts = Dictionary(snapshot.drafts.filter { known.contains($0.account) }.map { ($0.key, $0) }, uniquingKeysWith: { $1 })
        // Accounts with a local copy have synced before, so what's new since then is worth a notification.
        hasSynced = Set(inboxes.keys)
        isReady = true
    }

    // MARK: Accounts

    private func client(_ account: UUID) throws -> ResendAPI {
        if let client = clients[account] { return client }
        guard let key = keys.key(for: account) else { throw ResendError.invalidKey }
        let client = makeClient(key)
        clients[account] = client
        return client
    }

    private static func cleaned(key: String) throws -> String {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.hasPrefix("re_"), key.count > 8, key.allSatisfy({ $0.isASCII && !$0.isWhitespace }) else {
            throw ResendError.rejected("A Resend API key starts with “re_”.")
        }
        return key
    }

    /// Checks the key with Resend, then connects the account and starts syncing it.
    @discardableResult
    public func addAccount(name: String, key: String) async throws -> Account {
        let key = try Self.cleaned(key: key)
        if accounts.contains(where: { keys.key(for: $0.id) == key }) {
            throw ResendError.rejected("This account is already connected.")
        }
        let client = makeClient(key)
        let found = try await client.inboxes()
        // Reading emails needs full access too, and an account without inboxes may still have them.
        let domains = (try? await client.domains()) ?? []
        if found.isEmpty { _ = try await client.emails(account: UUID(), direction: .sent, after: nil, limit: 1) }
        let connected = Set(inboxes.values.flatMap { $0 }.map(\.id))
        if found.contains(where: { connected.contains($0.id) }) {
            throw ResendError.rejected("This Resend team is already connected with another key.")
        }
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let account = Account(name: typed.isEmpty ? domains.first?.name ?? "Resend" : typed)
        try keys.set(key, for: account.id)
        clients[account.id] = client
        inboxes[account.id] = found
        self.domains[account.id] = domains
        accounts.append(account)
        saveAccounts()
        await store.replace(inboxes: found, account: account.id)
        sync(account.id, full: true)
        return account
    }

    public func replaceKey(_ key: String, for account: UUID) async throws {
        let key = try Self.cleaned(key: key)
        let client = makeClient(key)
        let found = try await client.inboxes()
        let previous = Set((inboxes[account] ?? []).map(\.id))
        if !previous.isEmpty, !found.isEmpty, previous.isDisjoint(with: found.map(\.id)) {
            throw ResendError.rejected("This key belongs to a different Resend team. Add it as a new account instead.")
        }
        try keys.set(key, for: account)
        clients[account] = client
        status[account] = SyncStatus(lastSync: status[account]?.lastSync)
        sync(account, full: true)
    }

    public func rename(_ account: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = accounts.firstIndex(where: { $0.id == account }) else { return }
        accounts[index].name = name
        saveAccounts()
    }

    /// Forgets the account, its key and its local mail. Nothing changes in Resend.
    public func removeAccount(_ account: UUID) async {
        syncTasks.removeValue(forKey: account)?.task.cancel()
        accounts.removeAll { $0.id == account }
        saveAccounts()
        keys.remove(account)
        clients[account] = nil
        inboxes[account] = nil
        domains[account] = nil
        status[account] = nil
        hasSynced.remove(account)
        threads = threads.filter { $0.key.account != account }
        emails = emails.filter { $0.key.account != account }
        drafts = drafts.filter { $0.key.account != account }
        messages = messages.filter { $0.key.account != account }
        bodies = bodies.filter { $0.key.account != account }
        labels = labels.filter { $0.key.account != account }
        switch mailbox {
        case let .inbox(key) where key.account == account: mailbox = .folder(.inbox)
        case let .emails(owner, _) where owner == account: mailbox = .folder(.inbox)
        default: break
        }
        selection = []
        await store.deleteAccount(account)
    }

    private func saveAccounts() { defaults.set(try? JSONEncoder().encode(accounts), forKey: Self.accountsKey) }

    public func account(_ id: UUID) -> Account? { accounts.first { $0.id == id } }
    public func inbox(_ key: ItemKey) -> Inbox? { inboxes[key.account]?.first { $0.id == key.id } }
    public func inbox(of thread: MailThread) -> Inbox? { inbox(ItemKey(account: thread.account, id: thread.inboxID)) }

    // MARK: Syncing

    public var isSyncing: Bool { status.values.contains(where: \.isSyncing) }
    public var lastSync: Date? { status.values.compactMap(\.lastSync).min() }

    /// Syncs every account. `full` re-reads every folder; otherwise only what changed.
    public func syncAll(full: Bool) {
        for account in accounts { sync(account.id, full: full) }
    }

    public func sync(_ account: UUID, full: Bool) {
        var previous: Task<Void, Never>?
        if let running = syncTasks[account] {
            // A quick check is already covered by what's running; a full one waits its turn.
            if running.full || !full { return }
            previous = running.task
        }
        let id = UUID()
        status[account, default: SyncStatus()].isSyncing = true
        let task = Task {
            await previous?.value
            await performSync(account, full: full)
            if syncTasks[account]?.id == id { syncTasks[account] = nil }
        }
        syncTasks[account] = (id, full, task)
    }

    /// Waits for syncs in progress.
    public func waitForSync() async {
        while let running = syncTasks.values.first { await running.task.value; await Task.yield() }
    }

    private func performSync(_ account: UUID, full: Bool) async {
        guard accounts.contains(where: { $0.id == account }) else { return }
        status[account, default: SyncStatus()].isSyncing = true
        do {
            let client = try client(account)
            let first = !hasSynced.contains(account)
            let full = full || first
            let started = Date()
            let latest = try await client.inboxes()
            try Task.checkCancellation()
            let previous = Dictionary((inboxes[account] ?? []).map { ($0.id, $0) }, uniquingKeysWith: { $1 })
            let changed = latest.filter { full || previous[$0.id] != $0 || isShowing(ItemKey(account: account, id: $0.id)) }
            if latest != inboxes[account] {
                inboxes[account] = latest
                await store.replace(inboxes: latest, account: account)
            }
            await dropThreads(account: account, keeping: Set(latest.map(\.id)))

            var arrived: [MailThread] = []
            for inbox in changed {
                let page = try await client.threads(account: account, inbox: inbox.id, after: nil, limit: Self.pageSize)
                try Task.checkCancellation()
                arrived += await apply(page, account: account, inbox: inbox.id, started: started)
                if full {
                    let drafts = try await client.drafts(account: account, inbox: inbox.id)
                    if let labels = try? await client.labels(inbox: inbox.id) { self.labels[ItemKey(account: account, id: inbox.id)] = labels }
                    try Task.checkCancellation()
                    self.drafts = self.drafts.filter { $0.key.account != account || $0.value.inboxID != inbox.id }
                    for draft in drafts { self.drafts[draft.key] = draft }
                    await store.replace(drafts: drafts, account: account, inbox: inbox.id)
                }
            }
            if !first, !arrived.isEmpty { onArrival?(arrived) }
            for direction in [LogEmail.Direction.received, .sent] {
                let page = try await client.emails(account: account, direction: direction, after: nil, limit: first ? Self.pageSize : 50)
                try Task.checkCancellation()
                await apply(page, account: account, direction: direction)
            }
            if full, let found = try? await client.domains() { domains[account] = found }
            try Task.checkCancellation()
            hasSynced.insert(account)
            status[account] = SyncStatus(lastSync: Date())
            await prefetch(account, client: client)
        } catch is CancellationError {
            status[account]?.isSyncing = false
        } catch {
            guard accounts.contains(where: { $0.id == account }) else { return }
            status[account] = SyncStatus(lastSync: status[account]?.lastSync, error: error.localizedDescription,
                                         needsNewKey: (error as? ResendError)?.needsNewKey ?? false)
        }
    }

    private func isShowing(_ inbox: ItemKey) -> Bool {
        switch mailbox {
        case let .inbox(key): key == inbox
        default: false
        }
    }

    private func protected(_ account: UUID, since started: Date) -> Set<String> {
        var ids = Set(inFlight.keys.filter { $0.account == account }.map(\.id))
        for (key, date) in changedAt where key.account == account && date >= started { ids.insert(key.id) }
        return ids
    }

    private func apply(_ page: Page<MailThread>, account: UUID, inbox: String, started: Date) async -> [MailThread] {
        let existing = threads.values.filter { $0.account == account && $0.inboxID == inbox }
        let result = SyncMerge.threads(existing: existing, page: page, protected: protected(account, since: started))
        for thread in result.upserts { threads[thread.key] = thread }
        for key in result.removed { forget(key) }
        let cursor = ItemKey(account: account, id: inbox)
        if moreThreads[cursor] == nil { moreThreads[cursor] = page.hasMore; threadCursors[cursor] = page.items.last?.id }
        if !result.upserts.isEmpty { await store.save(threads: result.upserts) }
        if !result.removed.isEmpty {
            await store.delete(.thread, result.removed)
            await store.delete(.messages, result.removed)
        }
        return result.arrived
    }

    private func apply(_ page: Page<LogEmail>, account: UUID, direction: LogEmail.Direction) async {
        let changed = page.items.filter { emails[$0.key] != $0 }
        for email in changed { emails[email.key] = email }
        let cursor = "\(account) \(direction.rawValue)"
        if moreEmails[cursor] == nil { moreEmails[cursor] = page.hasMore; emailCursors[cursor] = page.items.last?.id }
        if !changed.isEmpty { await store.save(emails: changed) }
    }

    private func forget(_ key: ItemKey) {
        threads[key] = nil
        messages[key] = nil
        selection.remove(.thread(key))
    }

    private func dropThreads(account: UUID, keeping inboxes: Set<String>) async {
        let gone = threads.values.filter { $0.account == account && !inboxes.contains($0.inboxID) }.map(\.key)
        for key in gone { forget(key) }
        let goneDrafts = drafts.values.filter { $0.account == account && !inboxes.contains($0.inboxID) }.map(\.key)
        for key in goneDrafts { drafts[key] = nil }
        if !gone.isEmpty { await store.delete(.thread, gone); await store.delete(.messages, gone) }
        if !goneDrafts.isEmpty { await store.delete(.draft, goneDrafts) }
    }

    /// Reads the newest messages ahead of time, so they open at once and show a preview in the list.
    private func prefetch(_ account: UUID, client: ResendAPI) async {
        let wanted = threads.values
            .filter { $0.account == account && $0.snippet == nil && ($0.folder == .inbox || $0.folder == .sent) }
            .sorted { $0.receivedAt > $1.receivedAt }.prefix(25)
        for thread in wanted {
            if Task.isCancelled { return }
            do {
                let found = try await client.messages(inbox: thread.inboxID, thread: thread.id)
                if Task.isCancelled { return }
                await keep(found, for: thread.key)
            } catch {
                if error as? ResendError == .rateLimited { return }
            }
        }
    }

    private func keep(_ found: [ThreadMessage], for key: ItemKey) async {
        messages[key] = found
        await store.save(messages: found, for: key)
        guard var thread = threads[key] else { return }
        let last = found.last
        // An empty snippet marks a message with no text, so it isn't fetched again and again.
        thread.snippet = MailText.snippet(text: last?.text, html: last?.html) ?? ""
        threads[key] = thread
        await store.save(threads: [thread])
    }

    // MARK: Lists

    /// The rows for the current mailbox, newest first.
    public var items: [ListItem] {
        let searching = !search.trimmingCharacters(in: .whitespaces).isEmpty
        var rows: [ListItem]
        switch mailbox {
        case let .folder(folder):
            rows = threadRows { searching || $0.folder == folder }
        case .unread:
            rows = threadRows { $0.folder == .inbox && (!$0.read || keptVisible.contains($0.key)) }
        case .drafts:
            rows = drafts.values.map(ListItem.draft)
        case let .inbox(key):
            switch inboxView {
            case let .folder(folder):
                rows = threadRows { $0.account == key.account && $0.inboxID == key.id && (searching || $0.folder == folder) }
            case .drafts:
                rows = drafts.values.filter { $0.account == key.account && $0.inboxID == key.id }.map(ListItem.draft)
            }
        case let .emails(account, direction):
            rows = emails.values
                .filter { (account == nil || $0.account == account) && (direction == nil || $0.direction == direction) }
                .map(ListItem.email)
        }
        if unreadOnly {
            rows = rows.filter { if case let .thread(thread) = $0 { !thread.read || keptVisible.contains(thread.key) } else { true } }
        }
        if let labelFilter {
            rows = rows.filter { if case let .thread(thread) = $0 { thread.labels.contains { $0.id == labelFilter.id } } else { true } }
        }
        if searching { rows = rows.filter(matchesSearch) }
        return rows.sorted { $0.date == $1.date ? String(describing: $0.id) < String(describing: $1.id) : $0.date > $1.date }
    }

    private func threadRows(_ include: (MailThread) -> Bool) -> [ListItem] {
        threads.values.filter(include).map(ListItem.thread)
    }

    private func matchesSearch(_ item: ListItem) -> Bool {
        let words = search.split(separator: " ")
        let haystack: String
        switch item {
        case let .thread(thread):
            if searchedIDs.contains(thread.key) { return true }
            haystack = ([thread.subject ?? "", thread.from ?? "", thread.snippet ?? ""] + thread.to + thread.cc + thread.labels.map(\.name)).joined(separator: "\n")
        case let .email(email):
            haystack = ([email.subject ?? "", email.from, email.lastEvent ?? ""] + email.to + email.cc).joined(separator: "\n")
        case let .draft(draft):
            haystack = ([draft.subject ?? "", draft.snippet ?? ""] + draft.to).joined(separator: "\n")
        }
        return words.allSatisfy { haystack.localizedStandardContains($0) }
    }

    /// Searches here as you type, and asks Resend to search whole messages after a pause.
    private func searchChanged() {
        searchTask?.cancel()
        searchedIDs = []
        isSearching = false
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else { return }
        let scope: [ItemKey]
        switch mailbox {
        case .folder: scope = accounts.flatMap { account in (inboxes[account.id] ?? []).map { ItemKey(account: account.id, id: $0.id) } }
        case let .inbox(key): scope = [key]
        default: return
        }
        isSearching = true
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            for key in scope {
                if Task.isCancelled { return }
                guard let found = try? await client(key.account).search(account: key.account, inbox: key.id, query: query), !Task.isCancelled else { continue }
                for thread in found where threads[thread.key] == nil { threads[thread.key] = thread }
                searchedIDs.formUnion(found.map(\.key))
            }
            if !Task.isCancelled { isSearching = false }
        }
    }

    public func unreadCount(_ inbox: ItemKey) -> Int { self.inbox(inbox)?.unread ?? 0 }
    public var totalUnread: Int { inboxes.values.joined().reduce(0) { $0 + $1.unread } }

    /// Whether older mail exists in Resend for the current mailbox.
    public var canLoadMore: Bool { !loadTargets().isEmpty && search.isEmpty }

    private enum LoadTarget { case threads(ItemKey), emails(UUID, LogEmail.Direction) }

    private func loadTargets() -> [LoadTarget] {
        switch mailbox {
        case .folder, .unread:
            return moreThreads.filter(\.value).keys.map(LoadTarget.threads)
        case let .inbox(key):
            return inboxView != .drafts && moreThreads[key] == true ? [.threads(key)] : []
        case .drafts:
            return []
        case let .emails(account, direction):
            let directions = direction.map { [$0] } ?? [.received, .sent]
            return accounts.filter { account == nil || $0.id == account }.flatMap { account in
                directions.filter { moreEmails["\(account.id) \($0.rawValue)"] == true }.map { LoadTarget.emails(account.id, $0) }
            }
        }
    }

    public func loadMore() async {
        guard !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        for target in loadTargets() {
            do {
                switch target {
                case let .threads(key):
                    let page = try await client(key.account).threads(account: key.account, inbox: key.id, after: threadCursors[key], limit: Self.pageSize)
                    moreThreads[key] = page.hasMore
                    if let last = page.items.last { threadCursors[key] = last.id }
                    let fresh = page.items.filter { threads[$0.key] == nil }
                    for thread in fresh { threads[thread.key] = thread }
                    await store.save(threads: fresh)
                case let .emails(account, direction):
                    let cursor = "\(account) \(direction.rawValue)"
                    let page = try await client(account).emails(account: account, direction: direction, after: emailCursors[cursor], limit: Self.pageSize)
                    moreEmails[cursor] = page.hasMore
                    if let last = page.items.last { emailCursors[cursor] = last.id }
                    for email in page.items { emails[email.key] = email }
                    await store.save(emails: page.items)
                }
            } catch {
                report(error)
            }
        }
    }

    // MARK: Reading

    /// Loads a thread's messages: the local copy at once, then Resend's if there's anything newer.
    public func open(_ key: ItemKey, force: Bool = false) async {
        if messages[key] == nil, let saved = await store.messages(key) { messages[key] = saved }
        guard let thread = threads[key] else { return }
        if !force, let saved = messages[key], saved.count >= thread.emailCount { return }
        detailErrors[key] = nil
        do {
            let found = try await client(key.account).messages(inbox: thread.inboxID, thread: key.id)
            await keep(found, for: key)
        } catch is CancellationError {
        } catch {
            if messages[key] == nil { detailErrors[key] = error.localizedDescription }
        }
    }

    public func openEmail(_ key: ItemKey) async {
        if bodies[key] != nil { return }
        if let saved = await store.body(key) { bodies[key] = saved; return }
        guard let email = emails[key] else { return }
        detailErrors[key] = nil
        do {
            let body = try await client(key.account).body(email: key.id, direction: email.direction)
            bodies[key] = body
            await store.save(body: body, for: key)
        } catch is CancellationError {
        } catch {
            detailErrors[key] = error.localizedDescription
        }
    }

    /// Fetches an attachment. The link from Resend is signed and expires, so it's asked for each time.
    public func download(_ attachment: Attachment, email: String, received: Bool, account: UUID) async throws -> Data {
        let url = try await client(account).attachmentURL(email: email, attachment: attachment.id, received: received)
        let (data, response) = try await URLSession(configuration: .ephemeral).data(from: url)
        guard (response as? HTTPURLResponse).map({ (200 ..< 300).contains($0.statusCode) }) ?? false else { throw ResendError.badResponse }
        return data
    }

    // MARK: Changing threads

    public var selectedThreads: [MailThread] {
        selection.compactMap { if case let .thread(key) = $0 { threads[key] } else { nil } }
    }

    /// Changes threads at once here, then in Resend. If Resend refuses, the change is put back.
    public func change(_ targets: [MailThread], _ change: ThreadChange, notice text: String? = nil, undoable: Bool = true) {
        let affected = targets.filter { target in
            guard let current = threads[target.key] else { return false }
            return (change.read != nil && change.read != current.read) || (change.folder != nil && change.folder != current.folder)
        }
        guard !affected.isEmpty else { return }
        if undoable {
            undo = affected.map { ($0.key, ThreadChange(read: change.read == nil ? nil : $0.read, folder: change.folder == nil || $0.folder == .sent ? nil : $0.folder)) }
                .filter { $0.1.read != nil || $0.1.folder != nil }
        }
        if change.folder != nil { moveSelection(past: Set(affected.map(\.key))) }
        for thread in affected {
            if change.read == true { keptVisible.insert(thread.key) }
            apply(change, to: thread.key)
            inFlight[thread.key, default: 0] += 1
        }
        if let text { self.notice = Notice(text: text, isError: false, canUndo: undoable && !undo.isEmpty) }
        inOrder(affected.map(\.key)) { [self] in
            var failure: Error?
            for thread in affected {
                do {
                    try await client(thread.account).update(inbox: thread.inboxID, thread: thread.id, read: change.read, folder: change.folder)
                    changedAt[thread.key] = Date()
                    if let saved = threads[thread.key] { await store.save(threads: [saved]) }
                } catch {
                    failure = error
                    // A later change to the same thread is still on its way and decides instead.
                    if inFlight[thread.key] == 1 { apply(ThreadChange(read: change.read == nil ? nil : thread.read, folder: change.folder == nil ? nil : thread.folder), to: thread.key) }
                }
                inFlight[thread.key] = inFlight[thread.key].flatMap { $0 > 1 ? $0 - 1 : nil }
            }
            if let failure { report(failure) }
        }
    }

    /// Runs `work` once the earlier requests about these threads are done.
    private func inOrder(_ keys: [ItemKey], _ work: @escaping @MainActor () async -> Void) {
        let earlier = keys.compactMap { lastRequest[$0] }
        let task = Task {
            for request in earlier { await request.value }
            await work()
        }
        for key in keys { lastRequest[key] = task }
        Task {
            await task.value
            for key in keys where lastRequest[key] == task { lastRequest[key] = nil }
        }
    }

    private func apply(_ change: ThreadChange, to key: ItemKey) {
        guard let old = threads[key] else { return }
        var new = old
        if let read = change.read { new.read = read }
        if let folder = change.folder { new.folder = folder }
        threads[key] = new
        let delta = (Self.countsAsUnread(new) ? 1 : 0) - (Self.countsAsUnread(old) ? 1 : 0)
        if delta != 0, let index = inboxes[key.account]?.firstIndex(where: { $0.id == old.inboxID }) {
            inboxes[key.account]![index].unread = max(0, inboxes[key.account]![index].unread + delta)
        }
    }

    private static func countsAsUnread(_ thread: MailThread) -> Bool { thread.folder == .inbox && !thread.read }

    /// Selects the row after the ones about to leave the list.
    private func moveSelection(past keys: Set<ItemKey>) {
        let leaving = Set(keys.map(ItemID.thread))
        guard !selection.isDisjoint(with: leaving) else { return }
        let rows = items.map(\.id)
        let last = rows.lastIndex(where: leaving.contains) ?? 0
        let next = rows[min(last + 1, rows.count)...].first { !leaving.contains($0) } ?? rows[..<last].last { !leaving.contains($0) }
        selection = next.map { [$0] } ?? []
    }

    public func undoLastChange() {
        let changes = undo
        undo = []
        notice = nil
        for (key, change) in changes {
            if let thread = threads[key] { self.change([thread], change, undoable: false) }
        }
        selection = Set(changes.map { .thread($0.0) })
    }

    public var canUndo: Bool { notice?.canUndo == true }

    public func archive(_ threads: [MailThread]) { change(threads, ThreadChange(folder: .archive), notice: Self.phrase(threads.count, "Archived")) }
    public func trash(_ threads: [MailThread]) { change(threads, ThreadChange(folder: .trash), notice: Self.phrase(threads.count, "Moved to Trash")) }
    public func spam(_ threads: [MailThread]) { change(threads, ThreadChange(folder: .spam), notice: Self.phrase(threads.count, "Moved to Spam")) }
    public func moveToInbox(_ threads: [MailThread]) { change(threads, ThreadChange(folder: .inbox), notice: Self.phrase(threads.count, "Moved to Inbox")) }
    public func mark(_ threads: [MailThread], read: Bool) { change(threads, ThreadChange(read: read), undoable: false) }

    private static func phrase(_ count: Int, _ verb: String) -> String {
        count == 1 ? verb : "\(verb): \(count.formatted()) conversations"
    }

    public func markAllRead() {
        let unread = items.compactMap { if case let .thread(thread) = $0, !thread.read { thread } else { nil } }
        mark(unread, read: true)
    }

    public func toggle(_ label: InboxLabel, on thread: MailThread) {
        guard let current = threads[thread.key] else { return }
        let had = current.labels.contains { $0.id == label.id }
        let new = had ? current.labels.filter { $0.id != label.id } : current.labels + [label]
        threads[thread.key]?.labels = new
        inFlight[thread.key, default: 0] += 1
        inOrder([thread.key]) { [self] in
            do {
                try await client(thread.account).setLabels(inbox: thread.inboxID, thread: thread.id, labels: new.map(\.id))
                changedAt[thread.key] = Date()
            } catch {
                threads[thread.key]?.labels = current.labels
                report(error)
            }
            inFlight[thread.key] = inFlight[thread.key].flatMap { $0 > 1 ? $0 - 1 : nil }
        }
    }

    public func cancelScheduled(_ email: LogEmail) async {
        do {
            try await client(email.account).cancel(email: email.id)
            emails[email.key]?.lastEvent = "canceled"
            notice = Notice(text: "Scheduled email canceled", isError: false, canUndo: false)
        } catch { report(error) }
    }

    public func report(_ error: Error) {
        if error is CancellationError { return }
        notice = Notice(text: error.localizedDescription, isError: true, canUndo: false)
    }

    // MARK: Writing

    /// Addresses mail can be sent from.
    public struct Sender: Hashable, Sendable, Identifiable {
        public let account: UUID
        /// `nil` sends without an inbox, from any address on a verified domain.
        public let inboxID: String?
        public let address: String
        public let label: String
        public var id: String { "\(account) \(address)" }
    }

    public var senders: [Sender] {
        accounts.flatMap { account -> [Sender] in
            let own = (inboxes[account.id] ?? []).map { inbox in
                let label = inbox.fromName.map { "\($0) <\(inbox.emailAddress)>" } ?? inbox.emailAddress
                return Sender(account: account.id, inboxID: inbox.id, address: inbox.emailAddress, label: label)
            }
            if !own.isEmpty { return own }
            return (domains[account.id] ?? []).filter(\.canSend).map {
                Sender(account: account.id, inboxID: nil, address: "hello@\($0.name)", label: "hello@\($0.name)")
            }
        }
    }

    public func draftBody(_ draft: Draft) async throws -> EmailBody {
        try await client(draft.account).draftBody(inbox: draft.inboxID, draft: draft.id)
    }

    public func deleteDraft(_ draft: Draft) async {
        do {
            try await client(draft.account).deleteDraft(inbox: draft.inboxID, draft: draft.id)
            removeDraft(draft.key)
        } catch { report(error) }
    }

    func removeDraft(_ key: ItemKey) {
        drafts[key] = nil
        selection.remove(.draft(key))
        Task { await store.delete(.draft, [key]) }
    }

    func clientForSending(_ account: UUID) throws -> ResendAPI { try client(account) }

    func refreshDrafts(account: UUID, inbox: String) async {
        guard let found = try? await client(account).drafts(account: account, inbox: inbox) else { return }
        drafts = drafts.filter { $0.key.account != account || $0.value.inboxID != inbox }
        for draft in found { drafts[draft.key] = draft }
        await store.replace(drafts: found, account: account, inbox: inbox)
    }

    func didSend(account: UUID, thread: ItemKey?) {
        notice = Notice(text: "Sent", isError: false, canUndo: false)
        Task {
            // Resend files the sent message a moment later.
            try? await Task.sleep(for: .seconds(1))
            if let thread { await open(thread, force: true) }
            sync(account, full: true)
        }
    }
}
