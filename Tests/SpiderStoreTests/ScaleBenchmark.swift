import Foundation
import Testing
@testable import SpiderStore

/// Timings on a large generated mailbox. Not part of the normal run:
///
///     SPIDER_BENCH=50000 swift test --filter ScaleBenchmark
///
/// Prints how long syncing (insert + threading) and the list queries take, so a change to
/// threading or to the conversation queries can be judged against numbers.
@Suite struct ScaleBenchmark {
    static var size: Int? { ProcessInfo.processInfo.environment["SPIDER_BENCH"].flatMap { Int($0) } }

    /// A mailbox shaped like a real one: most mail stands alone, a third is conversations of
    /// 2 to 8 messages, replies carry the whole References chain, one message in five is yours (in Sent).
    static func generate(_ count: Int) -> [StoredMessage] {
        var rng = SystemRandomNumberGenerator()
        var out: [StoredMessage] = []
        var uid: [String: Int64] = ["INBOX": 0, "Sent": 0]
        let start = Date().addingTimeInterval(-Double(count) * 600)
        var n = 0
        while out.count < count {
            let length = Int.random(in: 0..<3, using: &rng) == 0 ? Int.random(in: 2...8, using: &rng) : 1
            var chain: [String] = []
            for step in 0..<length where out.count < count {
                n += 1
                let mine = step % 5 == 4
                let box = mine ? "Sent" : "INBOX"
                uid[box]! += 1
                let id = "<m\(n).\(Int.random(in: 1000...9999, using: &rng))@host\(n % 300).example>"
                var m = StoredMessage(accountID: "me@spider.test", mailbox: box, uid: uid[box]!, messageID: id,
                                      subject: (step == 0 ? "" : "Re: ") + "Topic \(n - step) about project \(n % 97)",
                                      fromName: mine ? "Me" : "Person \(n % 400)", fromAddress: mine ? "me@spider.test" : "p\(n % 400)@host\(n % 300).example",
                                      date: start.addingTimeInterval(Double(n) * 600), snippet: "Can you send the figures for week \(n % 52)?",
                                      seen: n % 7 != 0, inReplyTo: chain.last)
                m.references = chain.isEmpty ? nil : chain.joined(separator: " ")
                chain.append(id)
                out.append(m)
            }
        }
        return out
    }

    @Test(.enabled(if: ScaleBenchmark.size != nil)) func largeMailbox() throws {
        let count = Self.size ?? 0
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-bench-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
        try store.upsertFolders([StoredFolder(accountID: "me@spider.test", name: "INBOX", role: "inbox"),
                                 StoredFolder(accountID: "me@spider.test", name: "Sent", role: "sent")])
        let messages = Self.generate(count)
        func time<T>(_ label: String, _ work: () throws -> T) rethrows -> T {
            let t = Date()
            let value = try work()
            print(String(format: "BENCH %6d  %-34@ %8.1f ms", count, label, Date().timeIntervalSince(t) * 1000))
            return value
        }
        // As sync delivers them: batches of 200, each in its own transaction.
        try time("sync (insert + thread), all") {
            for batchStart in stride(from: 0, to: messages.count, by: 200) {
                try store.upsertThreaded(Array(messages[batchStart..<min(batchStart + 200, messages.count)]))
            }
        }
        try time("sync, last batch of 200 again") { try store.upsertThreaded(Array(messages.suffix(200))) }
        let inbox = [(accountID: "me@spider.test", mailbox: "INBOX")]
        let list = try time("conversation list (inbox)") { try store.conversations(inFolders: inbox) }
        _ = try time("conversation list (Primary tab)") { try store.conversations(inFolders: inbox, category: .primary) }
        _ = try time("To Reply") { try store.toReplyConversations(inFolders: inbox, myAddresses: ["me@spider.test"]) }
        _ = try time("Waiting for Reply") {
            try store.awaitingReplyConversations(sentFolders: [(accountID: "me@spider.test", mailbox: "Sent")], myAddresses: ["me@spider.test"], after: 3 * 86_400)
        }
        _ = try time("unread count") { try store.unreadCount(accountID: "me@spider.test", mailbox: "INBOX") }
        _ = try time("search: figures") { try store.search("figures", limit: 50) }
        if let thread = list.first?.latest.threadID {
            _ = try time("open one conversation") { try store.threadMessages(accountID: "me@spider.test", threadID: thread) }
        }
        let some = messages.filter { $0.mailbox == "INBOX" }.suffix(5000)
        _ = try time("mark 5,000 read (flags only)") {
            try store.applyFlags(accountID: "me@spider.test", mailbox: "INBOX", some.map { FlagState(uid: $0.uid, seen: true, flagged: true, answered: false) })
        }
        #expect(list.count > 0)
    }
}

/// The fast conversation list must return exactly what ranking every message returns.
@Suite struct ConversationListEquivalenceTests {
    @Test func sameAsTheFullScanOnGeneratedMailboxes() throws {
        for (size, limit) in [(40, 500), (900, 25), (900, 7), (2500, 100), (2500, 500)] {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-eq-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
            var messages = ScaleBenchmark.generate(size)
            // Ties and gaps: equal dates at the window's edge, missing dates, flags, another account, tabs.
            for i in messages.indices {
                if i % 11 == 0, i > 0 { messages[i].date = messages[i - 1].date }
                if i % 97 == 0 { messages[i].date = nil }
                if i % 13 == 0 { messages[i].flagged = true }
                if i % 5 == 0 { messages[i].category = .promos }
                if i % 17 == 0 { messages[i].accountID = "other@spider.test"; messages[i].uid += 1_000_000 }
            }
            try store.upsertThreaded(messages)
            let scopes: [[(accountID: String, mailbox: String)]] = [
                [("me@spider.test", "INBOX")], [("me@spider.test", "Sent")],
                [("me@spider.test", "INBOX"), ("other@spider.test", "INBOX")], [("me@spider.test", "INBOX"), ("me@spider.test", "Sent")],
            ]
            for scope in scopes {
                for category in [MailCategory?.none, .primary, .promos] {
                    let fast = try store.conversations(inFolders: scope, category: category, limit: limit)
                    let slow = try store.conversationsByFullScan(inFolders: scope, category: category, limit: limit)
                    // Rows with the same date and uid in different folders have no defined order between
                    // them in either version: compare as sets of rows, and the order by date.
                    #expect(fast.count == slow.count, "size \(size) limit \(limit)")
                    #expect(Set(fast.map { "\($0.latest.id ?? 0)|\($0.count)|\($0.hasUnread)|\($0.isFlagged)" })
                            == Set(slow.map { "\($0.latest.id ?? 0)|\($0.count)|\($0.hasUnread)|\($0.isFlagged)" }), "size \(size) limit \(limit) \(scope.map(\.mailbox)) \(String(describing: category))")
                    #expect(fast.map { $0.latest.date ?? .distantPast } == slow.map { $0.latest.date ?? .distantPast })
                }
            }
        }
    }
}
