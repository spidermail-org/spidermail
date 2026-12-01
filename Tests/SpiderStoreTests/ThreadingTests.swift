import Foundation
import Testing
@testable import SpiderStore

@Suite struct ThreadingTests {
    let store: MailStore

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-thread-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
    }

    func m(_ uid: Int64, _ id: String?, inReplyTo: String? = nil, refs: String? = nil, folder: String = "INBOX",
           subject: String = "Q4 print run", hoursAgo: Double, seen: Bool = true, account: String = "work") -> StoredMessage {
        var msg = StoredMessage(accountID: account, mailbox: folder, uid: uid, messageID: id, subject: subject,
                                fromName: "Elin", fromAddress: "elin@x.example", date: Date(timeIntervalSinceNow: -hoursAgo * 3600),
                                snippet: "", seen: seen, inReplyTo: inReplyTo)
        msg.references = refs
        return msg
    }

    func thread(_ uid: Int64, folder: String = "INBOX") throws -> String? {
        try store.message(accountID: "work", mailbox: folder, uid: uid)?.threadID
    }

    @Test func replyChainAcrossInboxAndSent() throws {
        try store.upsertThreaded([m(1, "<a@x>", hoursAgo: 5)])
        try store.upsertThreaded([m(1, "<b@me>", inReplyTo: "<a@x>", refs: "<a@x>", folder: "Sent", hoursAgo: 4)])
        try store.upsertThreaded([m(2, "<c@x>", inReplyTo: "<b@me>", refs: "<a@x> <b@me>", hoursAgo: 3, seen: false)])
        let t = try thread(1)
        #expect(t != nil)
        #expect(try thread(1, folder: "Sent") == t)
        #expect(try thread(2) == t)

        let rows = try store.conversations(inFolders: [("work", "INBOX")])
        #expect(rows.count == 1)
        #expect(rows.first?.latest.uid == 2)     // newest in this folder
        #expect(rows.first?.count == 3)          // includes my reply in Sent
        #expect(rows.first?.hasUnread == true)
        #expect(try store.threadMessages(accountID: "work", threadID: t!).map(\.messageID) == ["<a@x>", "<b@me>", "<c@x>"])
    }

    @Test func replyArrivingBeforeItsParentIsMergedLater() throws {
        try store.upsertThreaded([m(2, "<c@x>", inReplyTo: "<b@x>", refs: "<a@x> <b@x>", hoursAgo: 1)])
        try store.upsertThreaded([m(3, "<z@x>", inReplyTo: "<a@x>", hoursAgo: 2)])   // another branch, also orphaned
        #expect(try thread(2) == thread(3))  // siblings: both point at <a@x>, which is not stored yet
        try store.upsertThreaded([m(1, "<a@x>", hoursAgo: 5)])
        let t = try thread(1)
        #expect(try thread(2) == t)
        #expect(try thread(3) == t)
        #expect(try store.conversations(inFolders: [("work", "INBOX")]).count == 1)
    }

    @Test func sameSubjectWithoutLinksStaysSeparate() throws {
        try store.upsertThreaded([m(1, "<inv1@x>", subject: "Invoice", hoursAgo: 3), m(2, "<inv2@x>", subject: "Invoice", hoursAgo: 1)])
        #expect(try thread(1) != thread(2))
        #expect(try store.conversations(inFolders: [("work", "INBOX")]).count == 2)
    }

    @Test func sameMessageInTwoFoldersCountsOnce() throws {
        try store.upsertThreaded([m(1, "<a@x>", hoursAgo: 2), m(7, "<a@x>", folder: "[Gmail]/All Mail", hoursAgo: 2)])
        #expect(try thread(1) == thread(7, folder: "[Gmail]/All Mail"))
        #expect(try store.conversations(inFolders: [("work", "INBOX")]).first?.count == 1)
        #expect(try store.threadMessages(accountID: "work", threadID: thread(1)!).count == 1)
    }

    @Test func messagesWithoutIDsStayOnTheirOwn() throws {
        try store.upsertThreaded([m(1, nil, hoursAgo: 2), m(2, nil, hoursAgo: 1)])
        #expect(try thread(1) != thread(2))
    }

    @Test func accountsNeverShareThreads() throws {
        try store.upsertThreaded([m(1, "<a@x>", hoursAgo: 2)])
        try store.upsertThreaded([m(1, "<b@x>", inReplyTo: "<a@x>", hoursAgo: 1, account: "personal")])
        let personal = try store.message(accountID: "personal", mailbox: "INBOX", uid: 1)?.threadID
        #expect(personal != (try thread(1)))
    }

    @Test func underscoreInMessageIDIsNotAWildcard() throws {
        try store.upsertThreaded([m(1, "<CAF_abc@mail>", hoursAgo: 3)])
        try store.upsertThreaded([m(2, "<r@x>", inReplyTo: "<CAFzabc@mail>", hoursAgo: 1)])  // differs only where "_" is
        #expect(try thread(1) != thread(2))
    }

    @Test func parsesMessageIDLists() {
        #expect(MailStore.messageIDs(in: "<a@x>\r\n <b@y>  <c@z>") == ["<a@x>", "<b@y>", "<c@z>"])
        #expect(MailStore.messageIDs(in: nil).isEmpty)
    }
}

/// An existing mailbox gets its reference index built by the v17 migration; threading must then
/// behave as it does for mail synced afterwards.
@Suite struct MessageRefUpgradeTests {
    @Test func rebuiltIndexThreadsLateArrivals() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-refs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
        func m(_ uid: Int64, _ id: String, replyTo: String? = nil, refs: String? = nil) -> StoredMessage {
            var m = StoredMessage(accountID: "a", mailbox: "INBOX", uid: uid, messageID: id, subject: "s", fromName: "", fromAddress: "x@example.com",
                                  date: Date(timeIntervalSince1970: Double(uid)), snippet: "", inReplyTo: replyTo)
            m.references = refs
            return m
        }
        // Two replies to a parent that was never stored: siblings through References only.
        try store.upsertThreaded([m(1, "<r1@x>", replyTo: "<gone@x>", refs: "<root@x> <gone@x>"), m(2, "<other@x>")])
        // As before v17: the index is empty, then the migration's rebuild runs.
        try store.dbQueue.write { db in
            try db.execute(sql: "DELETE FROM message_ref")
            try MailStore.rebuildMessageRefs(db)
            #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM message_ref") == 2)
        }
        try store.upsertThreaded([m(3, "<r2@x>", replyTo: "<gone@x>", refs: "<root@x> <gone@x>")])
        let threads = try store.conversations(inFolders: [("a", "INBOX")])
        #expect(threads.count == 2)
        #expect(threads.first { $0.latest.uid == 3 }?.count == 2)   // joined its sibling through the rebuilt index
        // Deleting a message removes its index rows with it.
        _ = try store.deleteMessages(accountID: "a", mailbox: "INBOX", uids: [1, 3])
        #expect(try store.dbQueue.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM message_ref") } == 0)
    }
}
