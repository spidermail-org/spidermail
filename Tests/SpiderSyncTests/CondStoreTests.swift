import Foundation
import SpiderStore
import Testing
@testable import SpiderSync

/// CONDSTORE fast path: after the first sync, a folder is checked with HIGHESTMODSEQ and
/// CHANGEDSINCE instead of fetching every flag, and expunges are found from the message count.
@Suite struct CondStoreTests {
    let store: MailStore
    let server = FakeIMAPSession()

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-condstore-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
    }

    /// Five messages in INBOX, CONDSTORE on, one full sync done.
    func setUp(_ count: Int = 5) async throws -> AccountSyncer {
        await server.setCondStore(true)
        for i in 1...count { await server.deliver("Message \(i)") }
        let s = AccountSyncer(accountID: "acct", store: store, session: server)
        try await s.syncFolderList()
        let first = try await s.syncFolder("INBOX")
        #expect(first.check == .full)
        #expect(first.added == count)
        return s
    }

    func inbox() throws -> [StoredMessage] { try store.messages(accountID: "acct", mailbox: "INBOX") }
    func uids() throws -> [Int64] { try store.uids(accountID: "acct", mailbox: "INBOX").sorted() }

    /// Seen on a real Gmail account: the count rose, the fetch gave nothing, and the mail showed
    /// only at the next sync, seconds later.
    @Test func mailCountedBeforeItCanBeFetchedIsAskedForAgain() async throws {
        let s = try await setUp()
        await s.setArrivalRetry(count: 4, delay: .milliseconds(1))
        let uid = await server.deliver("Late")
        await server.hideFromFetches(uid, times: 2)
        let report = try await s.syncFolder("INBOX")
        #expect(report.addedUIDs == [Int64(uid)])
        #expect(try uids().contains(Int64(uid)))
    }

    @Test func mailThatNeverComesIsLookedForAtTheNextSync() async throws {
        let s = try await setUp()
        await s.setArrivalRetry(count: 2, delay: .milliseconds(1))
        let uid = await server.deliver("Very late")
        await server.hideFromFetches(uid, times: 3)
        #expect(try await s.syncFolder("INBOX").added == 0)
        let next = try await s.syncFolder("INBOX")     // nothing changed on the server in between
        #expect(next.check != .unchanged)
        #expect(next.addedUIDs == [Int64(uid)])
        #expect(try await s.syncFolder("INBOX").check == .unchanged)
    }

    @Test func aQuietChangeDoesNotAskAgain() async throws {
        let s = try await setUp()
        let before = await server.rangeFetches
        await server.setSeen(2)
        _ = try await s.syncFolder("INBOX")
        #expect(await server.rangeFetches == before)   // a flag change is not an arrival
    }

    @Test func unchangedFolderCostsOnlyTheSelect() async throws {
        let s = try await setUp()
        let report = try await s.syncFolder("INBOX")
        #expect(report.check == .unchanged)
        #expect(report.added == 0 && report.flagChanges == 0 && report.deleted == 0)
        #expect(await server.fullFlagFetches == 0)       // first sync of an empty folder fetches headers only
        #expect(await server.changedSinceFetches == 0)
    }

    @Test func flagChangeIsFetchedAlone() async throws {
        let s = try await setUp()
        await server.setSeen(2)
        let report = try await s.syncFolder("INBOX")
        #expect(report.check == .changedSince)
        #expect(report.flagChanges == 1)
        #expect(try inbox().first { $0.uid == 2 }?.seen == true)
        #expect(await server.fullFlagFetches == 0)
        #expect(await server.changedSinceFetches == 1)
    }

    @Test func newMailNeedsNoFullCheck() async throws {
        let s = try await setUp()
        await server.deliver("Message 6")
        let report = try await s.syncFolder("INBOX")
        #expect(report.added == 1 && report.deleted == 0)
        #expect(await server.fullFlagFetches == 0)  // 5 + 1 arrival = 6: nothing removed
    }

    @Test func expungeIsFoundFromTheCount() async throws {
        let s = try await setUp()
        await server.expunge(3)
        let report = try await s.syncFolder("INBOX")
        #expect(report.deleted == 1)
        #expect(try uids() == [1, 2, 4, 5])
    }

    @Test func expungeWithoutModSeqChangeIsStillFound() async throws {
        let s = try await setUp()
        await server.expungeQuietly(3)
        let report = try await s.syncFolder("INBOX")
        #expect(report.check == .changedSince)
        #expect(report.deleted == 1)
        #expect(try uids() == [1, 2, 4, 5])
    }

    @Test func expungePlusArrivalWithSameCountIsFound() async throws {
        let s = try await setUp()
        await server.expungeQuietly(1)
        await server.deliver("Message 6")  // count is 5 again
        let report = try await s.syncFolder("INBOX")
        #expect(report.added == 1 && report.deleted == 1)
        #expect(try uids() == [2, 3, 4, 5, 6])
    }

    @Test func serverChangeToAMessageWithAQueuedChangeIsNotLost() async throws {
        let s = try await setUp()
        try await s.perform(.markRead(true), mailbox: "INBOX", uids: [2])
        await server.setFlagged(2)               // another device flags it meanwhile
        _ = try await s.syncFolder("INBOX")      // shielded: local state kept, server change skipped
        #expect(try inbox().first { $0.uid == 2 }?.flagged == false)

        // The queued change disappears without touching the server (e.g. cancelled).
        for change in try store.pendingChanges(accountID: "acct") { try store.completeChange(change) }
        _ = try await s.syncFolder("INBOX")
        #expect(try inbox().first { $0.uid == 2 }?.flagged == true)
    }

    @Test func rolledBackFlagChangeReturnsToServerState() async throws {
        let s = try await setUp()
        await server.setFailures(flags: 10)
        try await s.perform(.markRead(true), mailbox: "INBOX", uids: [3])
        for _ in 1...AccountSyncer.maxFlagAttempts { try await s.flushOutbox() }
        #expect(try inbox().first { $0.uid == 3 }?.seen == false)
    }

    @Test func resetClearsTheCheckpoint() async throws {
        let s = try await setUp()
        await server.renumber()
        let report = try await s.syncFolder("INBOX")
        #expect(report.wasReset)
        #expect(report.check == .full)
        #expect(try uids() == [1, 2, 3, 4, 5])
    }

    @Test func serverWithoutCondStoreUsesFullCheck() async throws {
        let s = try await setUp()
        await server.setCondStore(false)
        await server.setSeen(1)
        let report = try await s.syncFolder("INBOX")
        #expect(report.check == .full)
        #expect(report.flagChanges == 1)
    }
}
