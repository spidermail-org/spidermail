import Foundation
import SpiderStore
import Testing
@testable import SpiderSync

@Suite struct ServerSearchTests {
    let store: MailStore
    let server = FakeIMAPSession()

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-ssearch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
    }

    @Test func findsOldMailBeyondTheSyncWindowAndStoresIt() async throws {
        await server.deliver("Lease renewal 2019")           // uid 1, old
        for i in 2...10 { await server.deliver("Message \(i)") }
        await server.deliver("Lease questions")               // uid 11, recent
        let s = AccountSyncer(accountID: "acct", store: store, session: server, initialWindow: 3)
        try await s.syncFolderList()
        _ = try await s.syncFolder("INBOX")
        #expect(try store.search("lease").map(\.uid) == [11])  // only the recent one is local

        let ids = try await s.searchServer("lease")
        #expect(ids.count == 2)
        #expect(try store.uids(accountID: "acct", mailbox: "INBOX").contains(1))
        #expect(await server.headerFetches == [[1]])          // the known hit was not fetched again
        #expect(try store.search("lease").count == 2)          // now also found locally
    }

    @Test func gmailStyleAccountsSearchAllMailOnly() async throws {
        await server.deliver("Q4 proofs", to: "[Gmail]/All Mail")
        await server.deliver("Q4 proofs")
        let s = AccountSyncer(accountID: "acct", store: store, session: server)
        try await s.syncFolderList()
        _ = try await s.searchServer("proofs")
        #expect(await server.searchedFolders == ["[Gmail]/All Mail"])
        #expect(try store.folder(accountID: "acct", name: "[Gmail]/All Mail")?.uidValidity != nil)
    }

    @Test func otherAccountsSearchInboxArchiveAndSent() async throws {
        for f in ["Archive", "Sent", "Trash"] { try await server.createFolder(f) }
        await server.deliver("x")
        let s = AccountSyncer(accountID: "acct", store: store, session: server)
        try await s.syncFolderList()
        _ = try await s.searchServer("anything")
        #expect(Set(await server.searchedFolders) == ["INBOX", "Archive", "Sent"])
    }

    @Test func oneFailingFolderDoesNotLoseTheOthers() async throws {
        try await server.createFolder("Sent")
        await server.deliver("Lease in inbox")
        let s = AccountSyncer(accountID: "acct", store: store, session: server)
        try await s.syncFolderList()
        await server.removeFolder("Sent")   // gone on the server, still known locally until the next folder sync
        let ids = try await s.searchServer("lease")
        #expect(ids.count == 1)
    }

    @Test func respectsTheLimitNewestFirst() async throws {
        for i in 1...10 { await server.deliver("Report \(i)") }
        let s = AccountSyncer(accountID: "acct", store: store, session: server)
        try await s.syncFolderList()
        let ids = try await s.searchServer("report", limit: 3)
        #expect(ids.count == 3)
        let subjects = try ids.compactMap { id in try store.dbQueue.read { try StoredMessage.fetchOne($0, key: id)?.subject } }
        #expect(subjects == ["Report 10", "Report 9", "Report 8"])
    }

    @Test func filtersGoToTheServerAndAttachmentsAreCheckedHere() async throws {
        await server.deliver("Invoice 2019", from: "billing@northwind.example", attachment: true)  // 1
        await server.deliver("Invoice reminder", from: "billing@northwind.example", attachment: false)              // 2
        await server.deliver("Invoice from someone else", from: "tomas@ride.example", attachment: true)      // 3
        for i in 4...8 { await server.deliver("Message \(i)") }
        let s = AccountSyncer(accountID: "acct", store: store, session: server, initialWindow: 2)
        try await s.syncFolderList()
        _ = try await s.syncFolder("INBOX")

        let ids = try await s.searchServer("invoice from:northwind has:attachment")
        let sent = try #require(await server.searches.last)
        #expect(sent == ServerSearch(text: "invoice", from: ["northwind"]))
        let found = try store.messages(rowIDs: ids).map(\.uid)
        #expect(found == [1])                       // 2 has no attachment, 3 is from someone else

        #expect(try store.message(accountID: "acct", mailbox: "INBOX", uid: 1)?.hasAttachment == true)
        #expect(try store.message(accountID: "acct", mailbox: "INBOX", uid: 2)?.hasAttachment == false)
        #expect(try store.message(accountID: "acct", mailbox: "INBOX", uid: 8)?.hasAttachment == nil)  // server sent no BODYSTRUCTURE
    }

    @Test func readStateOrFlagAloneDoesNotSearchTheServer() async throws {
        await server.deliver("x")
        let s = AccountSyncer(accountID: "acct", store: store, session: server)
        try await s.syncFolderList()
        #expect(try await s.searchServer("is:unread").isEmpty)
        #expect(try await s.searchServer("has:attachment").isEmpty)
        #expect(await server.searches.isEmpty)
        _ = try await s.searchServer("from:elin is:unread")
        #expect(await server.searches == [ServerSearch(from: ["elin"], unseen: true)])
    }
}
