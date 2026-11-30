import Foundation
import Testing
@testable import SpiderStore

@Suite struct SearchFilterTests {
    let store: MailStore

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-search-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
        try store.upsertThreaded([
            m(1, "Invoice November", from: "billing@northwind.example", name: "Northwind", seen: false, attachment: true),
            m(2, "Invoice October", from: "billing@northwind.example", name: "Northwind", seen: true, attachment: true),
            m(3, "Saturday ride", from: "tomas@ride.example", name: "Tomas Oliveira", seen: false, flagged: true),
            m(4, "Lease renewal", from: "maya@lease.example", name: "Maya Chen", seen: true, attachment: nil),
        ])
    }

    func m(_ uid: Int64, _ subject: String, from: String, name: String, seen: Bool, flagged: Bool = false, attachment: Bool? = false) -> StoredMessage {
        var msg = StoredMessage(accountID: "a", mailbox: "INBOX", uid: uid, messageID: "<\(uid)@x>", subject: subject, fromName: name,
                                fromAddress: from, date: Date(timeIntervalSince1970: 1_800_000_000 + Double(uid)), snippet: "",
                                seen: seen, flagged: flagged)
        msg.hasAttachment = attachment
        return msg
    }

    func uids(_ q: String) throws -> [Int64] { try store.search(q).map(\.uid).sorted() }

    @Test func parse() {
        let q = SearchQuery.parse(#"invoice from:"Northwind Billing" is:unread has:attachment is:starred word:x"#)
        #expect(q.text == "invoice word:x")
        #expect(q.from == ["northwind billing"])
        #expect(q.unread == true && q.flagged && q.hasAttachment)
        #expect(SearchQuery.parse("is:read").unread == false)
        #expect(SearchQuery.parse("from:").text == "from:")    // empty value: just text
        #expect(SearchQuery.parse("   ").isEmpty)
    }

    @Test func filtersAloneListMatches() throws {
        #expect(try uids("is:unread") == [1, 3])
        #expect(try uids("is:read") == [2, 4])
        #expect(try uids("is:flagged") == [3])
        #expect(try uids("has:attachment") == [1, 2])       // unknown (nil) does not count
        #expect(try uids("from:northwind") == [1, 2])
        #expect(try uids("from:tomas") == [3])               // matches the name too
        #expect(try uids(#"from:"maya chen""#) == [4])
    }

    @Test func textAndFiltersCombine() throws {
        #expect(try uids("invoice is:unread") == [1])
        #expect(try uids("invoice has:attachment is:read") == [2])
        #expect(try uids("ride from:northwind").isEmpty)
        #expect(try uids("invoice").count == 2)               // plain search unchanged
    }

    @Test func downloadedBodyDecidesAttachment() throws {
        let lease = try #require(try store.message(accountID: "a", mailbox: "INBOX", uid: 4)?.id)
        try store.saveBody(StoredBody(messageRowID: lease, raw: Data(), text: "x", html: nil, trackersRemoved: 0,
                                      remoteBlocked: 0, attachmentNames: ["lease.pdf"]))
        #expect(try uids("has:attachment") == [1, 2, 4])
        let nov = try #require(try store.message(accountID: "a", mailbox: "INBOX", uid: 1)?.id)
        try store.saveBody(StoredBody(messageRowID: nov, raw: Data(), text: "x", html: nil, trackersRemoved: 0,
                                      remoteBlocked: 0, attachmentNames: []))  // the downloaded body has the last word
        #expect(try uids("has:attachment") == [2, 4])
    }

    @Test func filtersOnServerHits() {
        let q = SearchQuery.parse("has:attachment from:northwind is:unread")
        #expect(q.matchesFilters(m(1, "", from: "billing@northwind.example", name: "", seen: false, attachment: true)))
        #expect(!q.matchesFilters(m(1, "", from: "billing@northwind.example", name: "", seen: true, attachment: true)))
        #expect(!q.matchesFilters(m(1, "", from: "billing@northwind.example", name: "", seen: false, attachment: nil)))
        #expect(!q.matchesFilters(m(1, "", from: "tomas@ride.example", name: "", seen: false, attachment: true)))
    }

    @Test func signaturesAreStoredAndRemovedWithTheAccount() throws {
        #expect(try store.signature(accountID: "a") == nil)
        try store.setSignature(accountID: "a", text: "Nihal\n+00 000")
        #expect(try store.signature(accountID: "a") == "Nihal\n+00 000")
        try store.setSignature(accountID: "a", text: "  \n")
        #expect(try store.signature(accountID: "a") == nil)
        try store.setSignature(accountID: "a", text: "Sig")
        try store.deleteAccountData(accountID: "a")
        #expect(try store.signature(accountID: "a") == nil)
    }
}

@Suite struct ImageSenderTests {
    @Test func allowListIsCaseInsensitive() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-img-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
        #expect(try !store.imagesAllowed(from: "news@papier.example"))
        try store.allowImages(from: "News@Papier.example")
        try store.allowImages(from: "news@papier.example")
        #expect(try store.imagesAllowed(from: "NEWS@papier.EXAMPLE"))
        #expect(try store.imageSenders() == ["news@papier.example"])
        try store.stopImages(from: "news@PAPIER.example")
        #expect(try store.imageSenders().isEmpty)
    }
}
