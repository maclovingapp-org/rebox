import Foundation
import SQLite3

/// The local copy of everything synced, so Rebox opens instantly and works offline. It's a cache: Resend is
/// always the source of truth, and the file can be deleted safely.
public actor MailStore {
    public enum Kind: String, Sendable { case inbox, thread, email, draft, messages, body }

    public struct Snapshot: Sendable {
        public var inboxes: [UUID: [Inbox]] = [:]
        public var threads: [MailThread] = []
        public var emails: [LogEmail] = []
        public var drafts: [Draft] = []
    }

    // Only touched from this actor, and closed when it goes away.
    private nonisolated(unsafe) var db: OpaquePointer?
    private static let version: Int32 = 1

    /// `nil` keeps everything in memory.
    public init(url: URL?) {
        if let url { try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true) }
        db = Self.open(url)
        if db == nil, let url {
            // A damaged cache is thrown away and synced again.
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
            db = Self.open(url)
        }
    }

    deinit { sqlite3_close_v2(db) }

    private static func open(_ url: URL?) -> OpaquePointer? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url?.path ?? ":memory:", &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            sqlite3_close_v2(db)
            return nil
        }
        sqlite3_busy_timeout(db, 3000)
        let setup = """
        PRAGMA journal_mode = WAL;
        PRAGMA synchronous = NORMAL;
        CREATE TABLE IF NOT EXISTS items (account TEXT NOT NULL, kind TEXT NOT NULL, id TEXT NOT NULL, scope TEXT NOT NULL, json BLOB NOT NULL, PRIMARY KEY (account, kind, id));
        PRAGMA user_version = \(version);
        """
        guard sqlite3_exec(db, setup, nil, nil, nil) == SQLITE_OK else {
            sqlite3_close_v2(db)
            return nil
        }
        return db
    }

    // MARK: Reading

    public func snapshot() -> Snapshot {
        var snapshot = Snapshot()
        for (account, inbox) in all(.inbox, as: Inbox.self) { snapshot.inboxes[account, default: []].append(inbox) }
        snapshot.threads = all(.thread, as: MailThread.self).map(\.1)
        snapshot.emails = all(.email, as: LogEmail.self).map(\.1)
        snapshot.drafts = all(.draft, as: Draft.self).map(\.1)
        return snapshot
    }

    public func messages(_ key: ItemKey) -> [ThreadMessage]? { one(.messages, key) }
    public func body(_ key: ItemKey) -> EmailBody? { one(.body, key) }

    private func all<T: Decodable>(_ kind: Kind, as type: T.Type) -> [(UUID, T)] {
        var rows: [(UUID, T)] = []
        run("SELECT account, json FROM items WHERE kind = ? ORDER BY rowid", [.text(kind.rawValue)]) { statement in
            guard let account = UUID(uuidString: String(cString: sqlite3_column_text(statement, 0))),
                  let value = try? JSONDecoder().decode(T.self, from: Self.blob(statement, 1)) else { return }
            rows.append((account, value))
        }
        return rows
    }

    private func one<T: Decodable>(_ kind: Kind, _ key: ItemKey) -> T? {
        var result: T?
        run("SELECT json FROM items WHERE account = ? AND kind = ? AND id = ?", [.text(key.account.uuidString), .text(kind.rawValue), .text(key.id)]) {
            result = try? JSONDecoder().decode(T.self, from: Self.blob($0, 0))
        }
        return result
    }

    // MARK: Writing

    public func save(threads: [MailThread]) { save(threads.map { ($0.account, $0.id, $0.inboxID, $0) }, .thread) }
    public func save(emails: [LogEmail]) { save(emails.map { ($0.account, $0.id, $0.direction.rawValue, $0) }, .email) }
    public func save(messages: [ThreadMessage], for key: ItemKey) { save([(key.account, key.id, "", messages)], .messages) }
    public func save(body: EmailBody, for key: ItemKey) { save([(key.account, key.id, "", body)], .body) }

    public func replace(inboxes: [Inbox], account: UUID) {
        run("DELETE FROM items WHERE account = ? AND kind = 'inbox'", [.text(account.uuidString)])
        save(inboxes.map { (account, $0.id, "", $0) }, .inbox)
    }

    public func replace(drafts: [Draft], account: UUID, inbox: String) {
        run("DELETE FROM items WHERE account = ? AND kind = 'draft' AND scope = ?", [.text(account.uuidString), .text(inbox)])
        save(drafts.map { (account, $0.id, inbox, $0) }, .draft)
    }

    public func delete(_ kind: Kind, _ keys: [ItemKey]) {
        transaction {
            for key in keys {
                run("DELETE FROM items WHERE account = ? AND kind = ? AND id = ?", [.text(key.account.uuidString), .text(kind.rawValue), .text(key.id)])
            }
        }
    }

    public func deleteAccount(_ account: UUID) {
        run("DELETE FROM items WHERE account = ?", [.text(account.uuidString)])
    }

    private func save(_ rows: [(UUID, String, String, some Encodable)], _ kind: Kind) {
        transaction {
            for (account, id, scope, value) in rows {
                guard let json = try? JSONEncoder().encode(value) else { continue }
                run("INSERT INTO items (account, kind, id, scope, json) VALUES (?, ?, ?, ?, ?) ON CONFLICT DO UPDATE SET scope = excluded.scope, json = excluded.json",
                    [.text(account.uuidString), .text(kind.rawValue), .text(id), .text(scope), .blob(json)])
            }
        }
    }

    private func transaction(_ work: () -> Void) {
        sqlite3_exec(db, "BEGIN", nil, nil, nil)
        work()
        sqlite3_exec(db, "COMMIT", nil, nil, nil)
    }

    private enum Value { case text(String), blob(Data) }

    private func run(_ sql: String, _ values: [Value], row: ((OpaquePointer) -> Void)? = nil) {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            switch value {
            case let .text(text): sqlite3_bind_text(statement, Int32(index + 1), text, -1, transient)
            case let .blob(data): _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, Int32(index + 1), $0.baseAddress, Int32(data.count), transient) }
            }
        }
        while sqlite3_step(statement) == SQLITE_ROW { row?(statement) }
    }

    private static func blob(_ statement: OpaquePointer, _ column: Int32) -> Data {
        guard let bytes = sqlite3_column_blob(statement, column) else { return Data() }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
    }
}
