import Foundation
import SpiderStore
import Testing
@testable import SpiderSync

@Suite struct OutboxTests {
    let dir: URL
    let key = Data.randomStoreKey()
    let store: MailStore
    let server = FakeIMAPSession()

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-outbox-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: key)
    }

    /// Delivers `count` messages to INBOX, creates the given folders, syncs everything.
    func setUp(_ count: Int = 3, folders: [String] = ["Archive", "Trash"]) async throws -> AccountSyncer {
        for i in 1...count { await server.deliver("Message \(i)") }
        for f in folders { try await server.createFolder(f) }
        let s = AccountSyncer(accountID: "acct", store: store, session: server)
        try await s.syncFolderList()
        for f in ["INBOX"] + folders { _ = try await s.syncFolder(f) }
        return s
    }

    func inbox() throws -> [StoredMessage] { try store.messages(accountID: "acct", mailbox: "INBOX") }

    // MARK: Flags

    @Test func markReadIsLocalAtOnceThenReachesServer() async throws {
        let s = try await setUp()
        try await s.perform(.markRead(true), mailbox: "INBOX", uids: [2])
        #expect(try inbox().first { $0.uid == 2 }?.seen == true)        // optimistic
        #expect(await server.header(2)?.seen == false)                     // not sent yet

        let result = try await s.flushOutbox()
        #expect(result.sent == 1)
        #expect(await server.header(2)?.seen == true)
        #expect(try store.pendingChanges(accountID: "acct").isEmpty)
    }

    @Test func syncDoesNotFlickerPendingFlagChange() async throws {
        let s = try await setUp()
        try await s.perform(.flag(true), mailbox: "INBOX", uids: [1])
        _ = try await s.syncFolder("INBOX")  // server still says unflagged
        #expect(try inbox().first { $0.uid == 1 }?.flagged == true)
    }

    @Test func undoFlagQueuesTheInverse() async throws {
        let s = try await setUp()
        let ticket = try await s.perform(.flag(true), mailbox: "INBOX", uids: [1])
        try await s.flushOutbox()
        #expect(await server.header(1)?.flagged == true)

        #expect(try await s.undo(ticket))
        #expect(try inbox().first { $0.uid == 1 }?.flagged == false)
        try await s.flushOutbox()
        #expect(await server.header(1)?.flagged == false)
    }

    @Test func flagChangeRetriesThenRollsBackToServerState() async throws {
        let s = try await setUp()
        await server.setFailures(flags: 10)
        try await s.perform(.markRead(true), mailbox: "INBOX", uids: [3])

        for attempt in 1...AccountSyncer.maxFlagAttempts {
            let r = try await s.flushOutbox()
            if attempt < AccountSyncer.maxFlagAttempts {
                #expect(r.willRetry == 1)
                #expect(try inbox().first { $0.uid == 3 }?.seen == true)
            } else {
                #expect(r.rolledBack.count == 1)
            }
        }
        #expect(try store.pendingChanges(accountID: "acct").isEmpty)
        #expect(try inbox().first { $0.uid == 3 }?.seen == false)  // back to what the server says
    }

    // MARK: Moves

    @Test func archiveHidesAtOnceWaitsForUndoWindowThenMoves() async throws {
        let s = try await setUp()
        try await s.perform(.archive, mailbox: "INBOX", uids: [1, 2], undoWindow: 60)
        #expect(try inbox().map(\.uid) == [3])
        #expect(try store.unreadCount(accountID: "acct", mailbox: "INBOX") == 1)

        #expect(try await s.flushOutbox().sent == 0)                     // inside the undo window
        #expect(await server.moveCalls == 0)

        let later = Date().addingTimeInterval(61)
        #expect(try await s.flushOutbox(now: later).sent == 1)
        #expect(await server.subjects(in: "INBOX") == ["Message 3"])
        #expect(await server.subjects(in: "Archive") == ["Message 1", "Message 2"])

        _ = try await s.syncFolder("INBOX")
        _ = try await s.syncFolder("Archive")
        #expect(try inbox().map(\.uid) == [3])
        #expect(try store.messages(accountID: "acct", mailbox: "Archive").map(\.subject).sorted() == ["Message 1", "Message 2"])
    }

    @Test func undoMoveInsideWindowNeverTouchesServer() async throws {
        let s = try await setUp()
        let ticket = try await s.perform(.trash, mailbox: "INBOX", uids: [2], undoWindow: 60)
        #expect(try inbox().count == 2)
        #expect(try await s.undo(ticket))
        #expect(try inbox().count == 3)
        _ = try await s.flushOutbox(now: Date().addingTimeInterval(120))
        #expect(await server.moveCalls == 0)
    }

    @Test func undoAfterMoveWasSentReportsFalse() async throws {
        let s = try await setUp()
        let ticket = try await s.perform(.trash, mailbox: "INBOX", uids: [2], undoWindow: 0)
        try await s.flushOutbox()
        #expect(try await s.undo(ticket) == false)
    }

    @Test func failedMoveIsNotRetriedAndReappears() async throws {
        let s = try await setUp()
        await server.setFailures(moves: 1)
        try await s.perform(.archive, mailbox: "INBOX", uids: [1], undoWindow: 0)
        let r = try await s.flushOutbox()
        #expect(r.rolledBack.count == 1)
        #expect(r.rolledBack.first?.contains("Archive") == true)
        #expect(try inbox().map(\.uid).sorted() == [1, 2, 3])
        _ = try await s.flushOutbox()
        #expect(await server.moveCalls == 1)  // never retried
    }

    @Test func archiveFallsBackToGmailAllMailAndRejectsMissingFolders() async throws {
        let s = try await setUp(folders: ["[Gmail]/All Mail"])
        try await s.perform(.archive, mailbox: "INBOX", uids: [1], undoWindow: 0)
        try await s.flushOutbox()
        #expect(await server.subjects(in: "[Gmail]/All Mail") == ["Message 1"])

        await #expect(throws: AccountSyncer.ActionError.noTrashFolder) {
            try await s.perform(.trash, mailbox: "INBOX", uids: [2])
        }
        await #expect(throws: AccountSyncer.ActionError.alreadyInFolder("[Gmail]/All Mail")) {
            try await s.perform(.archive, mailbox: "[Gmail]/All Mail", uids: [1])
        }
    }

    @Test func queuedChangesSurviveRestart() async throws {
        let s = try await setUp()
        try await s.perform(.archive, mailbox: "INBOX", uids: [2], undoWindow: 0)
        // App quits before flushing: reopen the same encrypted store with a new syncer.
        let reopened = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: key)
        #expect(try reopened.messages(accountID: "acct", mailbox: "INBOX").map(\.uid).sorted() == [1, 3])
        let s2 = AccountSyncer(accountID: "acct", store: reopened, session: server)
        #expect(try await s2.flushOutbox().sent == 1)
        #expect(await server.subjects(in: "Archive") == ["Message 2"])
        _ = s
    }

    @Test func hiddenMessagesAreNotSearchable() async throws {
        let s = try await setUp()
        #expect(try store.search("message").count == 3)
        try await s.perform(.trash, mailbox: "INBOX", uids: [1])
        #expect(try store.search("message").count == 2)
    }
}

@Suite struct FolderRoleGuessTests {
    @Test(arguments: [
        ("INBOX", FolderRole.inbox), ("Sent Messages", .sent), ("INBOX.Sent", .sent), ("Sent Items", .sent),
        ("Deleted Messages", .trash), ("Deleted Items", .trash), ("INBOX.Trash", .trash), ("[Gmail]/Spam", .junk),
        ("Junk E-mail", .junk), ("Archive", .archive), ("[Gmail]/All Mail", .all), ("Drafts", .drafts),
    ])
    func knownNames(name: String, role: FolderRole) {
        #expect(FolderRole.guess(fromName: name) == role)
    }

    @Test func unknownNamesHaveNoRole() {
        #expect(FolderRole.guess(fromName: "Receipts") == nil)
        #expect(FolderRole.guess(fromName: "Projects/Trash talk") == nil)
    }
}

/// What the MCP server relies on: a change queued by another process (a second connection to
/// the same encrypted file, with a session that cannot reach a server) is noticed and sent by
/// the process that syncs.
@Suite struct CrossProcessOutboxTests {
    @Test func changeQueuedByAnotherConnectionIsSentByTheEngine() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-xproc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent("mail.sqlite").path
        let key = Data.randomStoreKey()
        let engineStore = try MailStore(path: path, key: key)
        let server = FakeIMAPSession()
        for i in 1...3 { await server.deliver("Message \(i)") }
        try await server.createFolder("Archive")
        let engine = AccountSyncer(accountID: "acct", store: engineStore, session: server)
        try await engine.syncFolderList()
        _ = try await engine.syncFolder("INBOX")
        let before = try engineStore.dataVersion()

        // "The MCP process": its own connection, no network.
        let agentStore = try MailStore(path: path, key: key)
        let agent = AccountSyncer(accountID: "acct", store: agentStore, session: OfflineIMAPSession())
        _ = try await agent.perform(.archive, mailbox: "INBOX", uids: [2], undoWindow: 0)
        _ = try await agent.perform(.flag(true), mailbox: "INBOX", uids: [1])
        await #expect(throws: OfflineIMAPSession.Offline.self) { _ = try await agent.syncFolder("INBOX") }

        #expect(try engineStore.dataVersion() != before)          // the engine can tell something changed
        #expect(try engineStore.dataVersion() == engineStore.dataVersion())   // and its own reads do not change it
        let result = try await engine.flushOutbox()
        #expect(result.sent == 2)
        #expect(await server.subjects(in: "Archive") == ["Message 2"])
        #expect(await server.header(1)?.flagged == true)
        #expect(try agentStore.pendingChanges(accountID: "acct").isEmpty)
    }
}
