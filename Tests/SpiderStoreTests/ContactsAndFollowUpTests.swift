import Foundation
import Testing
@testable import SpiderStore

@Suite struct ContactsAndFollowUpTests {
    let store: MailStore
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-contacts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
    }

    func m(_ uid: Int64, _ id: String, from: String, name: String = "", mailbox: String = "INBOX", daysAgo: Double = 1,
           replyTo: String? = nil, category: MailCategory = .primary) -> StoredMessage {
        var msg = StoredMessage(accountID: "a", mailbox: mailbox, uid: uid, messageID: id, subject: "S\(uid)", fromName: name, fromAddress: from,
                                date: now.addingTimeInterval(-daysAgo * 86_400), snippet: "", inReplyTo: replyTo)
        msg.category = category
        msg.references = replyTo
        return msg
    }

    @Test func suggestionsRankPeopleYouWroteToFirst() throws {
        try store.upsertThreaded([
            m(1, "<1@x>", from: "elin@northwind.example", name: "Elin Lindqvist"),
            m(2, "<2@x>", from: "elin@northwind.example", name: "Elin Lindqvist"),
            m(3, "<3@x>", from: "eli@other.example", name: "Eli Park"),
            m(4, "<4@x>", from: "no-reply@elite.example", name: "Elite Deals", category: .promos),
            m(5, "<5@x>", from: "maya@lease.example", name: "Maya Chen"),
        ])
        try store.recordContacts([(name: "Eli Park", address: "Eli@Other.example"), (name: nil, address: "not an address")])
        let got = try store.addressSuggestions(matching: "eli")
        #expect(got.map(\.address) == ["eli@other.example", "elin@northwind.example"])   // written to first; promos sender left out
        #expect(got[1].name == "Elin Lindqvist")
        #expect(try store.addressSuggestions(matching: "chen").map(\.address) == ["maya@lease.example"])      // by name word
        #expect(try store.addressSuggestions(matching: "lease").map(\.address) == ["maya@lease.example"])     // inside the address
        #expect(try store.addressSuggestions(matching: "eli", excluding: ["ELI@other.example"]).map(\.address) == ["elin@northwind.example"])
        #expect(try store.addressSuggestions(matching: "  ").isEmpty)
    }

    @Test func followUpsAreThreadsWhereIWroteLast() throws {
        let sent = [(accountID: "a", mailbox: "Sent")]
        try store.upsertThreaded([
            m(1, "<ask@me>", from: "me@spider.test", mailbox: "Sent", daysAgo: 5),                       // no answer for 5 days
            m(2, "<ask2@me>", from: "me@spider.test", mailbox: "Sent", daysAgo: 6),
            m(3, "<re2@x>", from: "elin@northwind.example", daysAgo: 4, replyTo: "<ask2@me>"),           // answered
            m(4, "<fresh@me>", from: "me@spider.test", mailbox: "Sent", daysAgo: 1),                     // too recent
            m(5, "<old@me>", from: "me@spider.test", mailbox: "Sent", daysAgo: 45),                      // too old
        ])
        let waiting = try store.awaitingReplyConversations(sentFolders: sent, myAddresses: ["Me@Spider.test"], after: 3 * 86_400, now: now)
        #expect(waiting.map(\.latest.messageID) == ["<ask@me>"])
        // "No reply needed" dismisses it.
        let row = try #require(waiting.first?.latest)
        try store.dismissReply(accountID: "a", threadID: try #require(row.threadID), lastMessageRowID: try #require(row.id))
        #expect(try store.awaitingReplyConversations(sentFolders: sent, myAddresses: ["me@spider.test"], after: 3 * 86_400, now: now).isEmpty)
    }
}

@Suite struct TemplateTests {
    @Test func placeholders() {
        let t = MailTemplate(name: "Thanks", subject: "Thanks, {first_name}", body: "Hi {first_name},\n\nThanks {name}. Sent {date}.")
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(t.filled(recipientName: "Elin Lindqvist", recipientAddress: "elin@northwind.example", today: day).body.hasPrefix("Hi Elin,\n\nThanks Elin Lindqvist. Sent "))
        #expect(t.filled(recipientName: "Lindqvist, Elin", recipientAddress: nil).subject == "Thanks, Elin")
        #expect(t.filled(recipientName: nil, recipientAddress: "maya.chen@lease.example").body.hasPrefix("Hi maya.chen,"))
        let none = t.filled(recipientName: nil, recipientAddress: nil)
        #expect(none.body.hasPrefix("Hi,\n\nThanks.") && none.subject == "Thanks,")   // no stray braces or double spaces
    }

    @Test func savedSortedAndReplacedByName() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-tpl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
        try store.saveTemplate(MailTemplate(name: "thanks", body: "one"))
        try store.saveTemplate(MailTemplate(name: "Intro", body: "hello"))
        try store.saveTemplate(MailTemplate(name: "Thanks", body: "two"))   // same name, different case: replaces
        let all = try store.templates()
        #expect(all.map(\.name) == ["Intro", "Thanks"] && all[1].body == "two")
        try store.deleteTemplate(id: try #require(all[0].id))
        #expect(try store.templates().count == 1)
    }
}

@Suite struct AskRetrievalTests {
    @Test func keywords() {
        #expect(MailStore.keywords(in: "When is dinner with Sam?") == ["dinner", "sam"])
        #expect(MailStore.keywords(in: "How much was the Northwind invoice in November?") == ["northwind", "invoice", "november"])
        #expect(MailStore.keywords(in: "what is it?").isEmpty)
    }

    @Test func findsTheMailAQuestionIsAbout() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-ask-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
        func m(_ account: String, _ uid: Int64, _ subject: String, from: String, name: String, snippet: String = "", mailbox: String = "INBOX", id: String? = nil) -> StoredMessage {
            StoredMessage(accountID: account, mailbox: mailbox, uid: uid, messageID: id ?? "<\(uid)@\(account)>", subject: subject, fromName: name, fromAddress: from,
                          date: Date(timeIntervalSince1970: 1_800_000_000 + Double(uid)), snippet: snippet)
        }
        try store.upsertThreaded([
            m("a", 1, "Dinner on Saturday?", from: "sam@friends.example", name: "Sam Patel", snippet: "Saturday at 7pm at the new Thai place?"),
            m("a", 2, "Invoice November", from: "billing@northwind.example", name: "Northwind"),
            m("a", 3, "Standup notes", from: "leo@work.example", name: "Leo Brooks"),
            m("a", 4, "Dinner on Saturday?", from: "sam@friends.example", name: "Sam Patel", mailbox: "All Mail", id: "<1@a>"),   // same mail, second folder
            m("b", 1, "Dinner with the team", from: "x@other.example", name: "Other"),
        ])
        // A body-only match: the word is nowhere in the header.
        let standup = try #require(try store.message(accountID: "a", mailbox: "INBOX", uid: 3)?.id)
        try store.saveBody(StoredBody(messageRowID: standup, raw: Data(), text: "x", html: nil, trackersRemoved: 0, remoteBlocked: 0,
                                      attachmentNames: [], searchText: "We moved the offsite to Lisbon in March."))

        let dinner = try store.relevantMessages(for: "When is dinner with Sam?", accountIDs: ["a"])
        #expect(dinner.first?.subject == "Dinner on Saturday?")
        #expect(dinner.count == 1)                                   // the duplicate counted once; nothing else matches; account b left out
        #expect(try store.relevantMessages(for: "Where is the offsite?", accountIDs: ["a"]).map(\.subject) == ["Standup notes"])
        #expect(try store.relevantMessages(for: "dinner", accountIDs: ["a", "b"]).count == 2)
        #expect(try store.relevantMessages(for: "what is it?", accountIDs: ["a"]).isEmpty)
        #expect(try store.relevantMessages(for: "dinner", accountIDs: []).isEmpty)
    }
}
