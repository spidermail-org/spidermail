import Foundation
import SpiderStore
import Testing
@testable import SpiderNet
@testable import SpiderSync

/// Regressions for defects found in the 2026-12-01 whole-codebase review.
@Suite struct ReviewFixTests {
    let store: MailStore
    let server = FakeIMAPSession()

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-review-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
    }

    func setUp(_ count: Int = 4, folders: [String] = ["Archive", "Trash"]) async throws -> AccountSyncer {
        for i in 1...count { await server.deliver("Message \(i)") }
        for f in folders { try await server.createFolder(f) }
        let s = AccountSyncer(accountID: "acct", store: store, session: server)
        try await s.syncFolderList()
        for f in ["INBOX"] + folders { _ = try await s.syncFolder(f) }
        return s
    }

    /// The server renumbers a folder while a change is queued: the old UIDs now name other
    /// messages, so the change must be dropped, never sent.
    @Test func queuedChangeIsDroppedWhenTheFolderIsRenumbered() async throws {
        let s = try await setUp()
        await server.expunge(1)                       // so that renumbering shifts every UID
        _ = try await s.syncFolder("INBOX")
        try await s.perform(.trash, mailbox: "INBOX", uids: [4], undoWindow: 0)     // "Message 4"
        try await s.perform(.flag(true), mailbox: "INBOX", uids: [2])
        await server.renumber()                       // Message 2,3,4 are now UIDs 1,2,3
        let r = try await s.flushOutbox()
        #expect(r.sent == 0)
        #expect(r.rolledBack.contains { $0.contains("reorganised") })
        #expect(await server.subjects(in: "INBOX") == ["Message 2", "Message 3", "Message 4"])   // nothing moved
        #expect(await server.subjects(in: "Trash").isEmpty)
        #expect(await server.header(2)?.flagged == false)                                        // "Message 3" was not flagged by mistake
        #expect(try store.pendingChanges(accountID: "acct").isEmpty)
        #expect(try store.messages(accountID: "acct", mailbox: "INBOX").map(\.subject).sorted() == ["Message 2", "Message 3", "Message 4"])
    }

    /// Opening a body after a renumbering must not cache another message's text under the old UID.
    @Test func bodyFetchNoticesRenumbering() async throws {
        let s = try await setUp()
        await server.expunge(1)
        _ = try await s.syncFolder("INBOX")
        await server.renumber()
        await #expect(throws: AccountSyncer.SyncError.folderRenumbered("INBOX")) { _ = try await s.body(mailbox: "INBOX", uid: 2) }
    }

    /// A dropped connection is not a failed move: the change stays queued and goes out later.
    @Test func moveSurvivesAConnectionFailure() async throws {
        let s = try await setUp()
        try await s.perform(.archive, mailbox: "INBOX", uids: [2], undoWindow: 0)
        await server.setSelectFailures(2)
        let first = try await s.flushOutbox()
        #expect(first.willRetry == 1 && first.rolledBack.isEmpty)
        #expect(try store.messages(accountID: "acct", mailbox: "INBOX").count == 3)     // still archived locally
        _ = try await s.flushOutbox()
        #expect(try await s.flushOutbox().sent == 1)
        #expect(await server.subjects(in: "Archive") == ["Message 2"])
    }

    /// Undo must not claim success for a move that is already on its way.
    @Test func undoIsRefusedOnceTheMoveIsBeingSent() async throws {
        let s = try await setUp()
        let ticket = try await s.perform(.archive, mailbox: "INBOX", uids: [2], undoWindow: 60)
        let change = try #require(try store.pendingChanges(accountID: "acct").first)
        #expect(try store.claimChange(change))
        #expect(try await s.undo(ticket) == false)
        #expect(try store.messages(accountID: "acct", mailbox: "INBOX").count == 3)     // stays hidden: the server will move it
        try store.releaseChange(change)
        #expect(try await s.undo(ticket))                                                 // released (not sent): undo works again
        // And a change undone before the flush reaches it is never sent.
        let second = try await s.perform(.archive, mailbox: "INBOX", uids: [3], undoWindow: 0)
        let stale = try #require(try store.pendingChanges(accountID: "acct").first)
        #expect(try await s.undo(second))
        #expect(try store.claimChange(stale) == false)
    }

    /// Searching a folder before it was ever opened must not rob it of its first sync.
    @Test func folderFirstSeenBySearchStillGetsItsFirstWindow() async throws {
        await server.deliver("Lease 2019", to: "Archive")
        for i in 2...9 { await server.deliver("Old \(i)", to: "Archive") }
        await server.deliver("x")
        let s = AccountSyncer(accountID: "acct", store: store, session: server, initialWindow: 5)
        try await s.syncFolderList()
        _ = try await s.searchServer("lease")
        #expect(try store.messages(accountID: "acct", mailbox: "Archive").map(\.subject) == ["Lease 2019"])
        let report = try await s.syncFolder("Archive")
        #expect(report.isInitial)                                                         // no notifications for old mail
        #expect(try store.messages(accountID: "acct", mailbox: "Archive").count == 6)    // the hit plus the newest 5
        #expect(try await s.syncFolder("Archive").isInitial == false)
    }

    @Test func emptyFolderListDoesNotWipeLocalMail() async throws {
        let s = try await setUp()
        for name in ["INBOX", "Archive", "Trash"] { await server.removeFolder(name) }
        let folders = try await s.syncFolderList()
        #expect(folders.count == 3)
        #expect(try store.messages(accountID: "acct", mailbox: "INBOX").count == 4)
    }

    @Test func snoozedMailWakesInTheInboxWhenItsFolderIsGone() async throws {
        await server.deliver("Project note", to: "Projects")
        await server.deliver("x")
        let s = AccountSyncer(accountID: "acct", store: store, session: server)
        try await s.syncFolderList()
        _ = try await s.syncFolder("Projects")
        let message = try #require(try store.messages(accountID: "acct", mailbox: "Projects").first)
        let until = Date().addingTimeInterval(60)
        _ = try await s.snooze(mailbox: "Projects", messages: [message], until: until, undoWindow: 0)
        try await s.flushOutbox()
        await server.removeFolder("Projects")
        try await s.syncFolderList()
        #expect(try await s.wakeDueSnoozes(now: until.addingTimeInterval(1)) == 1)
        #expect(await server.subjects(in: "INBOX").contains("Project note"))
        #expect(await server.subjects(in: "Snoozed").isEmpty)
    }

    @Test func replyToMyOwnMailFromAnAliasStaysOnTheAlias() throws {
        let main = MailAddress(name: "Me", address: "me@spider.test"), sales = MailAddress(name: "Sales", address: "sales@spider.test")
        let raw = Data("From: Sales <sales@spider.test>\r\nTo: Elin <elin@northwind.example>\r\nSubject: Quote\r\nMessage-ID: <q@spider.test>\r\n\r\nHere is the quote.\r\n".utf8)
        let reply = try ComposeFactory.make(.reply, original: raw, identities: [main, sales])
        #expect(reply.from == sales)
        #expect(reply.to.map(\.address) == ["elin@northwind.example"])     // to the person I wrote to, not to myself
    }

    @Test func unsubscribeRefusesPrivateHosts() {
        for host in ["localhost", "printer.local", "10.0.0.5", "192.168.1.1", "127.0.0.1", "169.254.1.1", "172.20.3.4", "[::1]", "intranet", "db.internal"] {
            #expect(!OneClickUnsubscriber.isPublicHost(host), "\(host)")
        }
        for host in ["lists.papier.example", "8.8.8.8", "172.32.0.1", "mail.example.co.uk"] {
            #expect(OneClickUnsubscriber.isPublicHost(host), "\(host)")
        }
    }
}
