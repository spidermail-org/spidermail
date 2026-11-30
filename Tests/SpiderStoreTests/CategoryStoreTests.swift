import Foundation
import Testing
@testable import SpiderStore

@Suite struct CategoryStoreTests {
    let store: MailStore

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-cat-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
    }

    func m(_ uid: Int64, _ id: String, from: String, subject: String, snippet: String = "", category: MailCategory = .primary,
           folder: String = "INBOX", inReplyTo: String? = nil, hoursAgo: Double = 1, seen: Bool = false) -> StoredMessage {
        var msg = StoredMessage(accountID: "a", mailbox: folder, uid: uid, messageID: id, subject: subject, fromName: "",
                                fromAddress: from, date: Date(timeIntervalSinceNow: -hoursAgo * 3600), snippet: snippet,
                                seen: seen, inReplyTo: inReplyTo)
        msg.category = category
        return msg
    }

    @Test func tabsFilterAndCountUnreadConversations() throws {
        try store.upsertThreaded([
            m(1, "<p1@x>", from: "elin@x", subject: "Proofs"),
            m(2, "<u1@x>", from: "no-reply@bank.example", subject: "Statement ready", category: .updates),
            m(3, "<pr1@x>", from: "news@shop.example", subject: "Sale", category: .promos),
            m(4, "<pr2@x>", from: "news@shop.example", subject: "Sale 2", category: .promos, seen: true),
        ])
        let inbox = [(accountID: "a", mailbox: "INBOX")]
        #expect(try store.conversations(inFolders: inbox, category: .promos).count == 2)
        #expect(try store.conversations(inFolders: inbox, category: .primary).map(\.latest.subject) == ["Proofs"])
        #expect(try store.unreadConversationsByCategory(inFolders: inbox) == [.primary: 1, .updates: 1, .promos: 1])
    }

    @Test func toReplyNeedsAPersonAskingAndNoAnswerFromMe() throws {
        let inbox = [(accountID: "a", mailbox: "INBOX")]
        try store.upsertThreaded([
            m(1, "<ask@x>", from: "elin@x", subject: "Proofs", snippet: "Can you confirm by Thursday?", hoursAgo: 3),
            m(2, "<fyi@x>", from: "tomas@x", subject: "Route", snippet: "Route is up. 84 km.", hoursAgo: 2),
            m(3, "<promo@x>", from: "news@shop.example", subject: "Ready for winter?", category: .promos),
            m(4, "<old@x>", from: "anna@x", subject: "Lunch?", snippet: "Free on Friday?", hoursAgo: 24 * 30),
            m(5, "<q2@x>", from: "hiro@x", subject: "Fonts", snippet: "Which of the two families do you prefer?", hoursAgo: 5),
        ])
        // I answered Hiro (in Sent): no longer waiting on me.
        try store.upsertThreaded([m(1, "<mine@me>", from: "me@spider.test", subject: "Re: Fonts", snippet: "The second.",
                                    folder: "Sent", inReplyTo: "<q2@x>", hoursAgo: 4)])
        let waiting = try store.toReplyConversations(inFolders: inbox, myAddresses: ["ME@spider.test"])
        #expect(waiting.map(\.latest.subject) == ["Proofs"])
    }
}
