import Foundation
@testable import ReboxCore
import Testing

/// Answers requests from a script instead of the internet. Each test uses its own API key.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    struct Reply { var status = 200; var body = "{}"; var headers: [String: String] = [:]; var error: URLError.Code? }
    struct Seen { let method: String; let url: URL; let headers: [String: String]; let body: [String: Any] }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var replies: [String: [Reply]] = [:]
    nonisolated(unsafe) private static var seen: [String: [Seen]] = [:]

    static func client(_ key: String, _ script: [Reply]) -> ResendClient {
        lock.withLock { replies["Bearer \(key)"] = script; seen["Bearer \(key)"] = [] }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return ResendClient(key: key, session: URLSession(configuration: configuration), requestsPerSecond: .infinity)
    }

    static func requests(_ key: String) -> [Seen] { lock.withLock { seen["Bearer \(key)"] ?? [] } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let key = request.value(forHTTPHeaderField: "Authorization") ?? ""
        var data = Data()
        if let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(contentsOf: buffer[..<count]) }
        }
        let body = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let seen = Seen(method: request.httpMethod ?? "", url: request.url!, headers: request.allHTTPHeaderFields ?? [:], body: body)
        let reply = Self.lock.withLock { () -> Reply in
            Self.seen[key, default: []].append(seen)
            return Self.replies[key]?.isEmpty == false ? Self.replies[key]!.removeFirst() : Reply(status: 500)
        }
        if let error = reply.error { client?.urlProtocol(self, didFailWithError: URLError(error)); return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite struct ClientTests {
    @Test func sendsTheKeyAndReadsEveryPage() async throws {
        let client = StubProtocol.client("re_pages", [
            .init(body: #"{"data":[{"id":"1","email_address":"a@b.co","unread":2}],"has_more":true}"#),
            .init(body: #"{"data":[{"id":"2","email_address":"c@b.co","name":"Sales","last_received":"2026-04-03 22:13:42.674981+00"}],"has_more":false}"#),
        ])
        let inboxes = try await client.inboxes()
        #expect(inboxes.map(\.title) == ["a@b.co", "Sales"])
        #expect(inboxes[0].unread == 2)
        let requests = StubProtocol.requests("re_pages")
        #expect(requests.map(\.url.query) == ["limit=100", "after=1&limit=100"])
        #expect(requests[0].url.host == "api.resend.com")
        #expect(requests[0].headers["Authorization"] == "Bearer re_pages")
        #expect(requests[0].headers["User-Agent"]?.isEmpty == false)
    }

    @Test func readsThreadsAndSkipsOnesItCannotRead() async throws {
        let client = StubProtocol.client("re_threads", [.init(body: #"""
        {"data":[{"id":"t1","subject":"Hi","from":"Ada <a@b.co>","to":["x@y.co"],"read":false,"received_at":"2026-04-03T22:13:42Z","folder":"inbox","email_count":3,"labels":[{"id":"l","name":"VIP","color":"#ff0000"}]},
                 {"id":"bad"},
                 {"id":"t2","read":true,"received_at":"2026-04-03T22:13:42Z","folder":"something-new"}],"has_more":true}
        """#)])
        let page = try await client.threads(account: UUID(), inbox: "i", after: nil, limit: 100)
        #expect(page.items.map(\.id) == ["t1", "t2"])
        #expect(page.items[0].emailCount == 3)
        #expect(page.items[0].labels.first?.name == "VIP")
        #expect(page.items[1].folder == .unknown)
        #expect(page.hasMore)
        #expect(StubProtocol.requests("re_threads")[0].url.query?.contains("folders=inbox,sent,archive,spam,trash") == true)
    }

    @Test func mapsErrors() {
        func error(_ status: Int, _ body: String = "{}") -> ResendError { ResendClient.error(status: status, data: Data(body.utf8)) }
        #expect(error(401) == .invalidKey)
        #expect(error(403, #"{"name":"invalid_api_key","message":"x"}"#) == .invalidKey)
        #expect(error(401, #"{"name":"restricted_api_key","message":"x"}"#) == .restrictedKey)
        #expect(error(429, #"{"name":"rate_limit_exceeded","message":"x"}"#) == .rateLimited)
        #expect(error(429, #"{"name":"daily_quota_exceeded","message":"Quota"}"#) == .rejected("Quota"))
        #expect(error(422, #"{"message":"Bad to"}"#) == .rejected("Bad to"))
        #expect(error(503, "<html>") == .server(503))
    }

    @Test func waitsAndRetriesWhenRateLimited() async throws {
        let client = StubProtocol.client("re_limit", [.init(status: 429, headers: ["retry-after": "0.5"]), .init(body: #"{"data":[]}"#)])
        #expect(try await client.inboxes().isEmpty)
        #expect(StubProtocol.requests("re_limit").count == 2)
    }

    @Test func givesUpAfterThreeTries() async {
        let client = StubProtocol.client("re_limit3", Array(repeating: .init(status: 429), count: 5))
        await #expect(throws: ResendError.rateLimited) { try await client.inboxes() }
        #expect(StubProtocol.requests("re_limit3").count == 3)
    }

    @Test func neverRepeatsAnUnsafePost() async {
        let client = StubProtocol.client("re_cancel", Array(repeating: .init(status: 429), count: 3))
        await #expect(throws: ResendError.rateLimited) { try await client.cancel(email: "e") }
        #expect(StubProtocol.requests("re_cancel").count == 1)
    }

    @Test func offline() async {
        let client = StubProtocol.client("re_off", [.init(error: .notConnectedToInternet)])
        await #expect(throws: ResendError.offline) { try await client.inboxes() }
    }

    @Test func changesOnlyWhatWasAsked() async throws {
        let client = StubProtocol.client("re_patch", [.init()])
        try await client.update(inbox: "i", thread: "t", read: nil, folder: .archive)
        let request = try #require(StubProtocol.requests("re_patch").first)
        #expect(request.method == "PATCH")
        #expect(request.url.path == "/inboxes/i/threads/t")
        #expect(request.body.keys.sorted() == ["folder"])
        #expect(request.body["folder"] as? String == "archive")
    }

    @Test func replyLeavesAddressingToResend() async throws {
        let client = StubProtocol.client("re_reply", [.init()])
        try await client.reply(inbox: "i", thread: "t", email: "e", message: OutgoingMessage(to: ["a@b.co"], subject: "Re: x", text: "Hi"), replyAll: true, key: "k1")
        let request = try #require(StubProtocol.requests("re_reply").first)
        #expect(request.url.path == "/inboxes/i/threads/t/emails/e/reply")
        #expect(request.body["to"] == nil)
        #expect(request.body["reply_all"] as? Bool == true)
        #expect(request.body["html"] as? String == "<p>Hi</p>")
        #expect(request.headers["Idempotency-Key"] == "k1")
    }

    @Test func draftKeepsItsAttachmentsUnlessReplaced() async throws {
        let client = StubProtocol.client("re_draft", [.init(), .init()])
        try await client.updateDraft(inbox: "i", draft: "d", message: OutgoingMessage(), replacingFiles: false)
        try await client.updateDraft(inbox: "i", draft: "d", message: OutgoingMessage(files: [.init(name: "a.txt", data: Data("hi".utf8), contentType: "text/plain")]), replacingFiles: true)
        let requests = StubProtocol.requests("re_draft")
        #expect(requests[0].body["attachments"] == nil)
        #expect(((requests[1].body["attachments"] as? [[String: String]])?.first)?["content"] == "aGk=")
    }

    @Test func searchEncodesPlus() async throws {
        let client = StubProtocol.client("re_search", [.init(body: #"{"data":[]}"#)])
        _ = try await client.search(account: UUID(), inbox: "i", query: "a+b@c.co")
        #expect(StubProtocol.requests("re_search")[0].url.absoluteString.contains("a%2Bb"))
    }

    @Test func attachmentLinksMustBeSecure() async {
        let client = StubProtocol.client("re_att", [.init(body: #"{"download_url":"http://x.co/f"}"#)])
        await #expect(throws: ResendError.badResponse) { try await client.attachmentURL(email: "e", attachment: "a", received: true) }
    }

    @Test func pacerSpacesRequests() async throws {
        let pacer = RequestPacer(perSecond: 20)
        let start = ContinuousClock.now
        for _ in 0 ..< 5 { try await pacer.wait() }
        #expect(ContinuousClock.now - start >= .milliseconds(190))
    }
}
