import Foundation
import SpiderStore
import Testing
@testable import SpiderSync

@Suite struct PermanentDeleteTests {
    let store: MailStore
    let server = FakeIMAPSession()

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-del-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
    }

    func setUp() async throws -> AccountSyncer {
        for i in 1...3 { await server.deliver("Junk mail \(i)", to: "Trash") }
        await server.deliver("Keep me")
        let s = AccountSyncer(accountID: "acct", store: store, session: server)
        try await s.syncFolderList()
        _ = try await s.syncFolder("Trash")
        _ = try await s.syncFolder("INBOX")
        return s
    }

    func trash() throws -> [Int64] { try store.messages(accountID: "acct", mailbox: "Trash").map(\.uid).sorted() }

    @Test func deletesFromTrashHiddenAtOnceThenGoneOnServer() async throws {
        let s = try await setUp()
        let ticket = try await s.perform(.deletePermanently, mailbox: "Trash", uids: [1, 2])
        #expect(try trash() == [3])
        #expect(try await s.undo(ticket) == false)  // permanent: no undo
        #expect(try await s.flushOutbox().sent == 1)
        #expect(await server.subjects(in: "Trash") == ["Junk mail 3"])
        _ = try await s.syncFolder("Trash")
        #expect(try trash() == [3])
    }

    @Test func refusedOutsideTrashAndJunk() async throws {
        let s = try await setUp()
        await #expect(throws: AccountSyncer.ActionError.onlyFromTrash) {
            try await s.perform(.deletePermanently, mailbox: "INBOX", uids: [1])
        }
    }

    /// A permanent delete names exact UIDs (UID EXPUNGE), so repeating it is safe: a failure is
    /// retried, and only after several failures does the message come back.
    @Test func failedDeleteIsRetriedThenReappears() async throws {
        let s = try await setUp()
        await server.setDeleteFailures(1)
        try await s.perform(.deletePermanently, mailbox: "Trash", uids: [1])
        #expect(try await s.flushOutbox().willRetry == 1)
        #expect(try trash() == [2, 3])                         // still hidden while it waits
        #expect(try await s.flushOutbox().sent == 1)           // second try succeeds
        #expect(await server.subjects(in: "Trash").count == 2)

        await server.setDeleteFailures(10)
        try await s.perform(.deletePermanently, mailbox: "Trash", uids: [2])
        var last = OutboxResult()
        for _ in 1...AccountSyncer.maxFlagAttempts { last = try await s.flushOutbox() }
        #expect(last.rolledBack.first?.contains("permanently") == true)
        #expect(try trash() == [2, 3])
        #expect(try store.pendingChanges(accountID: "acct").isEmpty)
    }
}

@Suite struct ServerDraftTests {
    let store: MailStore
    let server = FakeIMAPSession()
    let smtp = FakeSMTP()
    let me = MailAddress(name: "Alice", address: "alice@spider.test")

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-drafts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
    }

    func setUp(draftsFolder: Bool = true) async throws -> AccountSyncer {
        if draftsFolder { try await server.createFolder("Drafts") }
        let s = AccountSyncer(accountID: "acct", store: store, session: server, smtp: smtp)
        try await s.syncFolderList()
        return s
    }

    func draft(_ subject: String) -> OutgoingMessage {
        OutgoingMessage(from: me, to: [MailAddress(address: "elin@northwind.example")], subject: subject, text: "x")
    }

    @Test func mirrorReplacesTheOldServerCopy() async throws {
        let s = try await setUp()
        let id = try await s.saveDraft(draft("v1"))
        #expect(try await s.mirrorDraft(id: id))
        #expect(await server.subjects(in: "Drafts") == ["v1"])

        try await s.saveDraft(draft("v2"), id: id)
        try await s.mirrorDraft(id: id)
        try await s.flushOutbox()
        #expect(await server.subjects(in: "Drafts") == ["v2"])
    }

    @Test func sendingRemovesTheServerCopy() async throws {
        let s = try await setUp()
        let id = try await s.saveDraft(draft("Sending this"))
        try await s.mirrorDraft(id: id)
        _ = try await s.queueSend(draft("Sending this"), fromDraft: id, delay: 0)
        try await s.flushOutbox()
        try await s.flushSends()
        #expect(await server.subjects(in: "Drafts").isEmpty)
        #expect(await smtp.delivered.count == 1)
    }

    @Test func discardRemovesLocalAndServerCopy() async throws {
        let s = try await setUp()
        let id = try await s.saveDraft(draft("Never mind"))
        try await s.mirrorDraft(id: id)
        try await s.discardDraft(id: id)
        try await s.flushOutbox()
        #expect(await server.subjects(in: "Drafts").isEmpty)
        #expect(try store.drafts(accountID: "acct").isEmpty)
    }

    @Test func skippedWithoutDraftsFolderOrUIDPlus() async throws {
        let s = try await setUp(draftsFolder: false)
        let id = try await s.saveDraft(draft("Local only"))
        #expect(try await s.mirrorDraft(id: id) == false)

        try await server.createFolder("Drafts")
        try await s.syncFolderList()
        await server.setUIDPlus(false)
        #expect(try await s.mirrorDraft(id: id) == false)
        #expect(await server.subjects(in: "Drafts").isEmpty)
    }
}
