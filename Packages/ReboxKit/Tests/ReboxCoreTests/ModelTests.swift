import Foundation
@testable import ReboxCore
import ReboxSamples
import Testing

func at(_ minutesAgo: Double) -> Date { Date(timeIntervalSince1970: 1_790_000_000 - minutesAgo * 60) }

func thread(_ id: String, inbox: String = "i1", read: Bool = false, ago: Double = 0, folder: Folder = .inbox, account: UUID = UUID(), subject: String? = nil) -> MailThread {
    MailThread(id: id, subject: subject ?? "Subject \(id)", from: "Ada <ada@example.org>", to: ["me@b.co"], read: read, receivedAt: at(ago), folder: folder, account: account, inboxID: inbox)
}

func message(_ id: String, from: String = "Ada <ada@example.org>", direction: ThreadMessage.Direction = .inbound, to: [String] = ["me@b.co"], cc: [String] = [], text: String = "Hello") -> ThreadMessage {
    ThreadMessage(id: id, direction: direction, from: from, to: to, cc: cc, subject: "Hi", html: nil, text: text, receivedAt: at(0))
}

func email(_ id: String, _ direction: LogEmail.Direction = .sent, ago: Double = 0) -> LogEmail {
    LogEmail(id: id, direction: direction, from: "me@b.co", to: ["x@y.co"], subject: "Email \(id)", createdAt: at(ago), lastEvent: "delivered", account: UUID())
}

@Suite struct SyncMergeTests {
    let account = UUID()

    @Test func addsUpdatesAndRemoves() {
        let old = thread("a", account: account), gone = thread("b", ago: 1, account: account), older = thread("z", ago: 500, account: account)
        var changed = old; changed.read = true
        let new = thread("c", ago: -5, account: account), last = thread("d", read: true, ago: 10, account: account)
        let result = SyncMerge.threads(existing: [old, gone, older, last], page: Page(items: [new, changed, last], hasMore: true), protected: [])
        #expect(result.upserts.map(\.id) == ["c", "a"])
        #expect(result.removed.map(\.id) == ["b"], "older than the page stays")
        #expect(result.arrived.map(\.id) == ["c"])
    }

    @Test func protectsLocalChanges() {
        var local = thread("a", account: account); local.read = true
        let result = SyncMerge.threads(existing: [local, thread("b", account: account)], page: Page(items: [thread("a", account: account)], hasMore: false), protected: ["a", "b"])
        #expect(result == SyncMerge.Result())
    }

    @Test func keepsSnippetUntilThereIsNewMail() {
        var old = thread("a", ago: 5, account: account); old.snippet = "Hello"
        #expect(SyncMerge.threads(existing: [old], page: Page(items: [thread("a", ago: 5, account: account)], hasMore: false), protected: []).upserts.isEmpty)
        let newer = SyncMerge.threads(existing: [old], page: Page(items: [thread("a", ago: 1, account: account)], hasMore: false), protected: [])
        #expect(newer.upserts.first?.snippet == nil)
        #expect(newer.arrived.count == 1)
    }

    @Test func emptyPageMeansEverythingIsGone() {
        #expect(SyncMerge.threads(existing: [thread("a")], page: Page(items: [], hasMore: false), protected: []).removed.count == 1)
    }
}

@Suite struct StoreTests {
    @Test func roundTripAndSeparation() async {
        let url = URL.temporaryDirectory.appending(path: "rebox-\(UUID()).sqlite")
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        let one = UUID(), two = UUID()
        do {
            let store = MailStore(url: url)
            // The same ID in two accounts must not collide.
            await store.save(threads: [thread("a", account: one), thread("a", account: two, subject: "Other")])
            await store.replace(inboxes: [Inbox(id: "i1", emailAddress: "a@b.co")], account: one)
            await store.save(messages: [message("m")], for: ItemKey(account: one, id: "a"))
        }
        let store = MailStore(url: url)
        var snapshot = await store.snapshot()
        #expect(Set(snapshot.threads.map(\.account)) == [one, two])
        #expect(snapshot.inboxes[one]?.count == 1)
        #expect(await store.messages(ItemKey(account: one, id: "a"))?.first?.id == "m")
        await store.deleteAccount(one)
        snapshot = await store.snapshot()
        #expect(snapshot.threads.map(\.account) == [two])
        #expect(await store.messages(ItemKey(account: one, id: "a")) == nil)
    }

    @Test func damagedFileStartsOver() async throws {
        let url = URL.temporaryDirectory.appending(path: "rebox-\(UUID()).sqlite")
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        try Data(repeating: 7, count: 8192).write(to: url)
        let store = MailStore(url: url)
        await store.save(threads: [thread("a")])
        #expect(await store.snapshot().threads.count == 1)
    }
}

/// Keychain round trip under a throwaway service name.
@Suite struct KeychainTests {
    @Test func roundTrip() throws {
        let store = KeychainStore(service: "com.macloving.rebox.tests.\(UUID())"), id = UUID()
        defer { store.remove(id) }
        #expect(store.key(for: id) == nil)
        try store.set("re_one", for: id)
        try store.set("re_two", for: id)
        #expect(store.key(for: id) == "re_two")
        store.remove(id)
        #expect(store.key(for: id) == nil)
    }
}

@MainActor
struct Rig {
    let model: MailModel
    let fakes: [String: FakeResend]
    let keys = MemoryKeyStore()
    let store: MailStore
    let defaults: UserDefaults

    init(_ names: [String] = ["re_account1"], store: MailStore = MailStore(url: nil), defaults: UserDefaults? = nil, fakes existing: [String: FakeResend]? = nil, keys: MemoryKeyStore? = nil) {
        let fakes = existing ?? Dictionary(uniqueKeysWithValues: names.map { ($0, FakeResend()) })
        self.fakes = fakes
        self.store = store
        self.defaults = defaults ?? MemoryDefaults()
        model = MailModel(store: store, keys: keys ?? self.keys, defaults: self.defaults) { fakes[$0] ?? FakeResend() }
    }

    var fake: FakeResend { fakes["re_account1"]! }

    /// One account with inbox "i1" and the given threads.
    @discardableResult
    func connect(_ threads: [MailThread] = []) async throws -> Account {
        fake.inboxList = [Inbox(id: "i1", name: "Support", emailAddress: "me@b.co", unread: threads.filter { !$0.read }.count)]
        fake.threadList = threads
        let account = try await model.addAccount(name: "Acme", key: "re_account1")
        await model.waitForSync()
        return account
    }

    func settle() async { for _ in 0 ..< 20 { try? await Task.sleep(for: .milliseconds(5)) } }
    var ids: [String] { model.items.map { switch $0 { case let .thread(x): x.id; case let .email(x): x.id; case let .draft(x): x.id } } }
}

@MainActor @Suite struct ModelTests {
    @Test func connectsAndSyncs() async throws {
        let rig = Rig()
        rig.fake.emailList = [email("s1"), email("r1", .received, ago: 2)]
        var arrivals = 0
        rig.model.onArrival = { arrivals += $0.count }
        try await rig.connect([thread("a", ago: 5), thread("b", read: true, ago: 1), thread("old", ago: 9, folder: .archive)])
        #expect(rig.ids == ["b", "a"])
        #expect(arrivals == 0, "a first sync isn't news")
        #expect(rig.model.totalUnread == 2)
        rig.model.mailbox = .emails(account: nil, direction: nil)
        #expect(rig.ids == ["s1", "r1"])
        rig.model.mailbox = .emails(account: nil, direction: .received)
        #expect(rig.ids == ["r1"])
        rig.model.mailbox = .folder(.archive)
        #expect(rig.ids == ["old"])
    }

    @Test func severalAccounts() async throws {
        let rig = Rig(["re_account1", "re_account2"])
        let one = try await rig.connect([thread("a", ago: 2)])
        let other = rig.fakes["re_account2"]!
        other.inboxList = [Inbox(id: "i2", emailAddress: "two@c.co", unread: 1)]
        other.threadList = [thread("a", inbox: "i2", ago: 1, subject: "From two")]
        let two = try await rig.model.addAccount(name: "", key: " re_account2\n")
        await rig.model.waitForSync()
        #expect(rig.model.items.count == 2, "the same thread ID in two accounts stays separate")
        #expect(rig.model.totalUnread == 2)
        rig.model.mailbox = .inbox(ItemKey(account: two.id, id: "i2"))
        #expect(rig.model.items.count == 1)
        // One account failing leaves the other working.
        other.error = .invalidKey
        rig.model.syncAll(full: true)
        await rig.model.waitForSync()
        #expect(rig.model.status[two.id]?.needsNewKey == true)
        #expect(rig.model.status[one.id]?.error == nil)
        await rig.model.removeAccount(two.id)
        #expect(rig.model.mailbox == .folder(.inbox))
        #expect(rig.model.items.count == 1)
        #expect(rig.keys.key(for: two.id) == nil)
        #expect(await rig.store.snapshot().threads.map(\.account) == [one.id])
    }

    @Test func refusesBadAndDuplicateKeys() async throws {
        let rig = Rig(["re_account1", "re_same_team"])
        await #expect(throws: ResendError.self) { try await rig.model.addAccount(name: "", key: "sk_nope") }
        try await rig.connect()
        await #expect(throws: ResendError.self) { try await rig.model.addAccount(name: "", key: "re_account1") }
        rig.fakes["re_same_team"]!.inboxList = rig.fake.inboxList
        await #expect(throws: ResendError.self) { try await rig.model.addAccount(name: "", key: "re_same_team") }
        #expect(rig.model.accounts.count == 1)
    }

    @Test func aRefusedKeySavesNothing() async {
        let rig = Rig()
        rig.fake.error = .restrictedKey
        await #expect(throws: ResendError.restrictedKey) { try await rig.model.addAccount(name: "", key: "re_account1") }
        #expect(rig.model.accounts.isEmpty)
    }

    @Test func opensFromTheLocalCopy() async throws {
        let first = Rig()
        try await first.connect([thread("a")])
        let again = Rig(store: first.store, defaults: first.defaults, fakes: first.fakes, keys: first.keys)
        first.fake.error = .offline
        await again.model.load()
        #expect(again.ids == ["a"])
        var arrivals: [String] = []
        again.model.onArrival = { arrivals += $0.map(\.id) }
        first.fake.error = nil
        first.fake.threadList.append(thread("new", ago: -5))
        again.model.syncAll(full: true)
        await again.model.waitForSync()
        #expect(arrivals == ["new"], "mail that came while closed is announced")
    }

    @Test func quickChecksOnlyReadWhatChanged() async throws {
        let rig = Rig()
        try await rig.connect([thread("a")])
        rig.fake.clearCalls()
        rig.model.syncAll(full: false)
        await rig.model.waitForSync()
        #expect(rig.fake.calls == ["inboxes", "emails received", "emails sent"])
        rig.fake.inboxList[0].unread = 2
        rig.fake.threadList.append(thread("b", ago: -1))
        rig.fake.clearCalls()
        rig.model.syncAll(full: false)
        await rig.model.waitForSync()
        #expect(rig.fake.calls.contains("threads i1"))
        #expect(rig.ids == ["b", "a"])
    }

    @Test func overlappingSyncsDoNotPileUp() async throws {
        let rig = Rig()
        try await rig.connect()
        rig.fake.latency = .milliseconds(20)
        rig.fake.clearCalls()
        for _ in 0 ..< 10 { rig.model.syncAll(full: false) }
        rig.model.syncAll(full: true)
        for _ in 0 ..< 10 { rig.model.syncAll(full: false) }
        await rig.model.waitForSync()
        #expect(rig.fake.calls.count { $0 == "inboxes" } == 2)
        #expect(!rig.model.isSyncing)
    }

    @Test func archivesAtOnceAndUndoes() async throws {
        let rig = Rig()
        try await rig.connect([thread("a", ago: 1), thread("b", ago: 2), thread("c", ago: 3)])
        let list = rig.model.items
        rig.model.selection = [list[1].id]
        rig.model.archive(rig.model.selectedThreads)
        #expect(rig.ids == ["a", "c"], "before Resend answers")
        #expect(rig.model.selection == [list[2].id], "the next one is selected")
        #expect(rig.model.totalUnread == 2)
        await rig.settle()
        #expect(rig.fake.calls.contains("update b folder=archive"))
        rig.model.undoLastChange()
        #expect(rig.ids == ["a", "b", "c"])
        await rig.settle()
        #expect(rig.fake.calls.contains("update b folder=inbox"))
        #expect(rig.model.totalUnread == 3)
    }

    @Test func undoWaitsForTheChangeItUndoes() async throws {
        let rig = Rig()
        try await rig.connect([thread("a")])
        rig.fake.clearCalls()
        rig.fake.latency = .milliseconds(50)
        rig.model.archive(rig.model.threads.values.map { $0 })
        rig.model.undoLastChange()
        try await Task.sleep(for: .milliseconds(30))
        #expect(rig.fake.calls == ["update a folder=archive"], "the second request must not be on its way yet")
        try await Task.sleep(for: .milliseconds(150))
        #expect(rig.fake.calls == ["update a folder=archive", "update a folder=inbox"])
        #expect(rig.fake.threadList[0].folder == .inbox)
        #expect(rig.ids == ["a"])
    }

    @Test func putsAFailedChangeBack() async throws {
        let rig = Rig()
        try await rig.connect([thread("a")])
        rig.fake.failingCalls = ["update"]
        rig.fake.error = .server(500)
        rig.model.trash(rig.model.items.compactMap { if case let .thread(t) = $0 { t } else { nil } })
        #expect(rig.ids.isEmpty)
        await rig.settle()
        #expect(rig.ids == ["a"])
        #expect(rig.model.notice?.isError == true)
        #expect(rig.model.totalUnread == 1)
    }

    @Test func aSlowSyncCannotUndoAChange() async throws {
        let rig = Rig()
        try await rig.connect([thread("a")])
        rig.fake.latency = .milliseconds(40)
        rig.model.syncAll(full: true)
        try await Task.sleep(for: .milliseconds(60))
        rig.model.archive(rig.model.threads.values.map { $0 })
        await rig.model.waitForSync()
        #expect(rig.ids.isEmpty)
    }

    @Test func readMailStaysInTheUnreadList() async throws {
        let rig = Rig()
        try await rig.connect([thread("a")])
        rig.model.mailbox = .unread
        rig.model.mark(rig.model.threads.values.map { $0 }, read: true)
        #expect(rig.ids == ["a"])
        rig.model.mailbox = .folder(.inbox)
        rig.model.mailbox = .unread
        #expect(rig.ids.isEmpty)
        await rig.settle()
    }

    @Test func searchesHereAndInResend() async throws {
        let rig = Rig()
        try await rig.connect([thread("a", subject: "Invoice"), thread("b", ago: 1), thread("c", ago: 2, folder: .archive, subject: "Old invoice")])
        rig.fake.messageLists["b"] = [message("m", text: "the invoice you asked for")]
        rig.model.search = "invoice"
        #expect(rig.ids == ["a", "c"], "every folder, at once")
        try await Task.sleep(for: .milliseconds(700))
        #expect(rig.ids == ["a", "b", "c"], "and inside messages")
        #expect(!rig.model.isSearching)
    }

    @Test func loadsOlderMailWithoutGaps() async throws {
        let rig = Rig()
        try await rig.connect((0 ..< 250).map { thread("t\($0)", read: true, ago: Double($0)) })
        #expect(rig.model.items.count == 100)
        #expect(rig.model.canLoadMore)
        // A search finds one far older than anything loaded.
        rig.fake.messageLists["t240"] = [message("m", text: "needle")]
        rig.model.search = "needle"
        try await Task.sleep(for: .milliseconds(700))
        rig.model.search = ""
        await rig.model.loadMore()
        #expect(rig.model.items.count == 201)
        await rig.model.loadMore()
        #expect(rig.model.items.count == 250)
        #expect(!rig.model.canLoadMore)
        // A later sync only reads the newest page, and must keep the rest.
        rig.model.syncAll(full: true)
        await rig.model.waitForSync()
        #expect(rig.model.items.count == 250)
    }

    @Test func removesWhatIsGoneFromResend() async throws {
        let rig = Rig()
        try await rig.connect([thread("a"), thread("b")])
        rig.fake.threadList.removeAll { $0.id == "a" }
        rig.model.syncAll(full: true)
        await rig.model.waitForSync()
        #expect(rig.ids == ["b"])
        rig.fake.inboxList = []
        rig.model.syncAll(full: true)
        await rig.model.waitForSync()
        #expect(rig.model.threads.isEmpty)
    }

    @Test func opensThreadsOffline() async throws {
        let rig = Rig()
        let account = try await rig.connect()
        rig.fake.messageLists["a"] = [message("m")]
        rig.fake.threadList = [thread("a")]
        rig.model.syncAll(full: true)
        await rig.model.waitForSync()
        rig.fake.error = .offline
        let key = ItemKey(account: account.id, id: "a")
        await rig.model.open(key)
        #expect(rig.model.messages[key]?.first?.text == "Hello")
        #expect(rig.model.threads[key]?.snippet == "Hello")
        #expect(rig.model.detailErrors[key] == nil)
    }

    @Test func labels() async throws {
        let rig = Rig()
        let label = InboxLabel(id: "l", name: "VIP", color: "#ff0000")
        rig.fake.labelList = [label]
        try await rig.connect([thread("a")])
        rig.model.toggle(label, on: rig.model.threads.values.first!)
        rig.model.labelFilter = label
        #expect(rig.ids == ["a"])
        await rig.settle()
        #expect(rig.fake.calls.contains("setLabels a l"))
        rig.fake.failingCalls = ["setLabels"]; rig.fake.error = .server(500)
        rig.model.toggle(label, on: rig.model.threads.values.first!)
        await rig.settle()
        #expect(rig.model.threads.values.first?.labels == [label])
    }

    @Test func replacingAKeyClearsTheError() async throws {
        let rig = Rig(["re_account1", "re_fresh_key"])
        let account = try await rig.connect([thread("a")])
        rig.fake.error = .invalidKey
        rig.model.syncAll(full: false)
        await rig.model.waitForSync()
        #expect(rig.model.status[account.id]?.needsNewKey == true)
        let fresh = rig.fakes["re_fresh_key"]!
        fresh.inboxList = rig.fake.inboxList
        fresh.threadList = rig.fake.threadList
        try await rig.model.replaceKey("re_fresh_key", for: account.id)
        await rig.model.waitForSync()
        #expect(rig.model.status[account.id]?.error == nil)
        #expect(rig.keys.key(for: account.id) == "re_fresh_key")
    }

    @Test func listsStayFastWithLotsOfMail() async throws {
        let rig = Rig()
        try await rig.connect((0 ..< 100).map { thread("t\($0)", ago: Double($0)) })
        let account = rig.model.accounts[0].id
        await rig.store.save(threads: (0 ..< 10_000).map { thread("x\($0)", ago: Double($0), account: account) })
        let big = Rig(store: rig.store, defaults: rig.defaults, fakes: rig.fakes, keys: rig.keys)
        await big.model.load()
        let time = ContinuousClock().measure { _ = big.model.items }
        print("10,000 threads listed in \(time)")
        #expect(time < .seconds(1))
    }
}

@MainActor @Suite struct ComposerTests {
    @Test func validates() async throws {
        let rig = Rig()
        try await rig.connect()
        let composer = Composer.new(rig.model)
        #expect(composer.sender?.address == "me@b.co")
        #expect(!composer.isDirty)
        #expect(composer.problem() != nil)
        composer.to = "nope"; composer.subject = "S"; composer.text = "T"
        #expect(composer.problem()?.contains("nope") == true)
        composer.to = "a@b.co"
        #expect(composer.problem() == nil)
        #expect(composer.isDirty)
        composer.files = [.init(name: "big", data: Data(count: OutgoingMessage.maxAttachmentBytes + 1), contentType: "x/y")]
        #expect(composer.problem()?.contains("25 MB") == true)
        await composer.send()
        #expect(composer.error != nil && rig.fake.sent.isEmpty)
    }

    @Test func sendsFromAnInboxOnceEvenWhenRetried() async throws {
        let rig = Rig()
        try await rig.connect()
        let composer = Composer.new(rig.model, to: "a@b.co")
        composer.subject = "S"; composer.text = "T"
        rig.fake.failingCalls = ["sendDraft"]; rig.fake.error = .network("lost")
        await composer.send()
        #expect(!composer.isFinished && composer.error == "lost")
        rig.fake.error = nil
        await composer.send()
        #expect(composer.isFinished)
        let sends = rig.fake.calls.filter { $0.hasPrefix("sendDraft") }
        #expect(sends.count == 2 && Set(sends).count == 1, "same draft, same idempotency key")
        #expect(rig.fake.calls.count { $0.hasPrefix("createDraft") } == 1)
    }

    @Test func editingBetweenTriesGetsANewKey() async throws {
        let rig = Rig()
        try await rig.connect()
        let composer = Composer.new(rig.model, to: "a@b.co")
        composer.subject = "S"; composer.text = "T"
        rig.fake.failingCalls = ["sendDraft"]; rig.fake.error = .server(500)
        await composer.send()
        composer.text = "T2"
        rig.fake.error = nil
        await composer.send()
        #expect(Set(rig.fake.calls.filter { $0.hasPrefix("sendDraft") }).count == 2)
        #expect(rig.fake.sent.last?.text == "T2")
    }

    @Test func accountWithoutInboxesSendsFromItsDomain() async throws {
        let rig = Rig()
        rig.fake.domainList = [Domain(id: "d", name: "b.co", status: "verified", canSend: true)]
        _ = try await rig.model.addAccount(name: "", key: "re_account1")
        await rig.model.waitForSync()
        let composer = Composer.new(rig.model, to: "x@y.co")
        #expect(composer.customFrom == "hello@b.co")
        #expect(!composer.canSaveDraft)
        composer.subject = "S"; composer.text = "T"
        await composer.send()
        #expect(rig.fake.calls.contains { $0.hasPrefix("send hello@b.co") })
    }

    @Test func replies() async throws {
        let rig = Rig()
        try await rig.connect([thread("a")])
        let thread = rig.model.threads.values.first!
        let original = message("m1", from: "Ada <ada@example.org>", to: ["me@b.co", "bob@x.co"], cc: ["Cy <cy@x.co>"])
        let composer = Composer.reply(rig.model, thread: thread, message: original, all: true, signature: "Alex")
        #expect(composer.to == "Ada <ada@example.org>")
        #expect(composer.replyAllCopies == ["bob@x.co", "Cy <cy@x.co>"])
        #expect(composer.text.hasPrefix("\n\nAlex"))
        #expect(composer.text.contains("> Hello"))
        #expect(!composer.isDirty)
        await composer.send()
        #expect(rig.fake.calls.contains { $0.hasPrefix("reply m1 all=true") })
    }

    @Test func savedReplyDraftKeepsEveryRecipient() async throws {
        let rig = Rig()
        try await rig.connect([thread("a")])
        let composer = Composer.reply(rig.model, thread: rig.model.threads.values.first!, message: message("m1", to: ["me@b.co", "bob@x.co"]), all: true)
        composer.text = "Draft"
        #expect(await composer.saveDraft())
        #expect(!composer.isDirty)
        #expect(rig.fake.sent.last?.cc == ["bob@x.co"])
        #expect(rig.model.drafts.count == 1)
    }

    @Test func reopensADraftAndKeepsItsAttachments() async throws {
        let rig = Rig()
        try await rig.connect()
        rig.fake.draftList = [Draft(id: "d", to: ["a@b.co"], subject: "S", snippet: "T", updatedAt: at(0), attachments: [Attachment(id: "f", filename: "a.pdf", size: 10)], account: UUID(), inboxID: "i1")]
        rig.fake.bodyList["d"] = EmailBody(html: nil, text: "Saved text")
        rig.model.syncAll(full: true)
        await rig.model.waitForSync()
        let composer = Composer.edit(rig.model, draft: try #require(rig.model.drafts.values.first))
        await rig.settle()
        #expect(composer.text == "Saved text")
        composer.text = "More"
        await composer.send()
        #expect(rig.fake.calls.contains("updateDraft d files=false"))
        #expect(composer.isFinished && rig.model.drafts.isEmpty)
    }

    @Test func aDraftThatWontLoadCannotBeOverwritten() async throws {
        let rig = Rig()
        try await rig.connect()
        rig.fake.error = .offline
        let composer = Composer.edit(rig.model, draft: Draft(id: "d", to: ["a@b.co"], subject: "S", snippet: "T", updatedAt: at(0), account: rig.model.accounts[0].id, inboxID: "i1"))
        await rig.settle()
        #expect(composer.error != nil && !composer.canSaveDraft)
        await composer.send()
        #expect(!rig.fake.calls.contains { $0.hasPrefix("updateDraft") })
    }

    @Test func forwards() async throws {
        let rig = Rig()
        try await rig.connect([thread("a")])
        let composer = Composer.forward(rig.model, thread: rig.model.threads.values.first!, message: message("m1"))
        #expect(composer.subject == "Fwd: Subject a")
        composer.to = "z@z.co"
        await composer.send()
        #expect(composer.isFinished)
        #expect(rig.fake.calls.contains { $0.hasPrefix("forward m1") })
    }

    @Test func attachesFilesAndRefusesFolders() async throws {
        let rig = Rig()
        try await rig.connect()
        let folder = URL.temporaryDirectory.appending(path: "rebox-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "note.txt")
        try Data("hi".utf8).write(to: file)
        let composer = Composer.new(rig.model)
        composer.attach([file, folder])
        #expect(composer.files.map(\.name) == ["note.txt"])
        #expect(composer.files.first?.contentType == "text/plain")
        #expect(composer.error?.contains("folder") == true)
    }
}
