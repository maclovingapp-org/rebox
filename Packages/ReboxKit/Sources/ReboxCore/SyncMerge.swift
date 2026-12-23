import Foundation

/// How a page of threads from Resend changes what Rebox already has. Pure, so it can be tested on its own.
public enum SyncMerge {
    public struct Result: Equatable, Sendable {
        public var upserts: [MailThread] = []
        public var removed: [ItemKey] = []
        /// Threads with mail Rebox hasn't seen before.
        public var arrived: [MailThread] = []
    }

    /// - Parameters:
    ///   - existing: the threads Rebox has for this inbox.
    ///   - page: the newest threads of the inbox, from every folder, newest first.
    ///   - protected: threads changed here since the request went out; what Resend said about them is already old.
    public static func threads(existing: [MailThread], page: Page<MailThread>, protected: Set<String>) -> Result {
        var result = Result()
        let known = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen: Set<String> = []
        for var thread in page.items {
            seen.insert(thread.id)
            if protected.contains(thread.id) { continue }
            let old = known[thread.id]
            let isNewer = old.map { thread.receivedAt > $0.receivedAt } ?? true
            if let old, !isNewer { thread.snippet = old.snippet }
            if thread != old { result.upserts.append(thread) }
            if isNewer, !thread.read, thread.folder == .inbox { result.arrived.append(thread) }
        }
        // Anything the page should have covered but didn't is gone from Resend.
        let oldest = page.hasMore ? page.items.last?.receivedAt : Date.distantPast
        if let oldest {
            result.removed = existing
                .filter { $0.receivedAt > oldest && !seen.contains($0.id) && !protected.contains($0.id) }
                .map(\.key)
        }
        return result
    }
}
