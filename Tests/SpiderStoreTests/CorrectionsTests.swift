import Foundation
import Testing
@testable import SpiderStore

@Suite struct CorrectionsTests {
    let store: MailStore

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-corr-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
    }

    func m(_ uid: Int64, _ id: String, from: String, subject: String, snippet: String = "", category: MailCategory = .primary,
           hoursAgo: Double = 1) -> StoredMessage {
        var msg = StoredMessage(accountID: "a", mailbox: "INBOX", uid: uid, messageID: id, subject: subject, fromName: "",
                                fromAddress: from, date: Date(timeIntervalSinceNow: -hoursAgo * 3600), snippet: snippet)
        msg.category = category
        return msg
    }

    func rowID(_ uid: Int64) throws -> Int64 { try #require(try store.message(accountID: "a", mailbox: "INBOX", uid: uid)?.id) }

    @Test func searchFindsWordsDeepInDownloadedBodies() throws {
        try store.upsertThreaded([m(1, "<a@x>", from: "elin@x", subject: "Proofs", snippet: "Attached the corrected proofs.")])
        let body = String(repeating: "Lorem ipsum dolor sit amet. ", count: 40) + "The courier picks up the plates on Wednesday."
        try store.saveBody(StoredBody(messageRowID: try rowID(1), raw: Data(), text: body, html: nil,
                                      trackersRemoved: 0, remoteBlocked: 0, attachmentNames: [], searchText: body))
        #expect(try store.search("courier wednesday").map(\.uid) == [1])   // not in subject or preview
        #expect(try store.search("proofs").map(\.uid) == [1])               // still finds the preview
        #expect(try store.search("nonexistentword").isEmpty)
    }

    @Test func deletedMessagesLeaveTheBodyIndex() throws {
        try store.upsertThreaded([m(1, "<a@x>", from: "elin@x", subject: "x")])
        try store.saveBody(StoredBody(messageRowID: try rowID(1), raw: Data(), text: "zebra", html: nil,
                                      trackersRemoved: 0, remoteBlocked: 0, attachmentNames: [], searchText: "zebra"))
        #expect(try store.search("zebra").count == 1)
        try store.deleteMessages(accountID: "a", mailbox: "INBOX", uids: [1])  // body cascades, index follows
        #expect(try store.search("zebra").isEmpty)
    }

    @Test func senderCorrectionResortsExistingMailAndIsRemembered() throws {
        try store.upsertThreaded([m(1, "<a@x>", from: "News@Papier.example", subject: "Autumn", category: .promos),
                                  m(2, "<b@x>", from: "news@papier.example", subject: "Winter", category: .promos)])
        try store.setSenderCategory("news@papier.EXAMPLE", .primary)
        #expect(try store.conversations(inFolders: [("a", "INBOX")], category: .primary).count == 2)
        #expect(try store.senderCategory("NEWS@papier.example") == .primary)
        try store.setSenderCategory("news@papier.example", .updates)
        #expect(try store.senderCategory("news@papier.example") == .updates)
    }

    @Test func noReplyNeededLastsUntilANewMessageArrives() throws {
        let inbox = [(accountID: "a", mailbox: "INBOX")]
        try store.upsertThreaded([m(1, "<q@x>", from: "hiro@x", subject: "Fonts", snippet: "Which one do you prefer?", hoursAgo: 3)])
        #expect(try store.toReplyConversations(inFolders: inbox, myAddresses: ["me@x"]).count == 1)

        let thread = try #require(try store.message(accountID: "a", mailbox: "INBOX", uid: 1)?.threadID)
        try store.dismissReply(accountID: "a", threadID: thread, lastMessageRowID: try rowID(1))
        #expect(try store.toReplyConversations(inFolders: inbox, myAddresses: ["me@x"]).isEmpty)

        // Hiro asks again in the same conversation: it is back.
        var followUp = m(2, "<q2@x>", from: "hiro@x", subject: "Re: Fonts", snippet: "Any thoughts?", hoursAgo: 1)
        followUp.inReplyTo = "<q@x>"
        try store.upsertThreaded([followUp])
        #expect(try store.toReplyConversations(inFolders: inbox, myAddresses: ["me@x"]).count == 1)
    }
}
