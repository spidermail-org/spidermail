import Foundation
import SpiderStore
import SpiderSync
import SwiftMail
import Testing

/// Outbox against the local GreenMail server. Skipped unless SPIDER_GREENMAIL=1.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPIDER_GREENMAIL"] == "1"), .timeLimit(.minutes(1)))
struct OutboxGreenMailTests {
    let base = AccountSyncerGreenMailTests()

    /// What the server itself says about a subject, over a separate connection.
    func serverState(subject: String, folder: String) async throws -> (found: Bool, seen: Bool) {
        let server = IMAPServer(host: "127.0.0.1", port: 3143, transportSecurity: .plainText)
        try await server.connect()
        try await server.login(username: base.user, password: "alice")
        let selection = try await server.selectMailbox(folder)
        var result = (found: false, seen: false)
        if selection.messageCount > 0, let all = selection.latest(selection.messageCount) {
            for info in try await server.fetchMessageInfosBulk(using: all) where info.subject == subject {
                result = (true, info.flags.contains(.seen))
            }
        }
        try await server.disconnect()
        return result
    }

    @Test func markReadAndArchiveReachTheServer() async throws {
        // GreenMail has no Archive/Trash by default and no SPECIAL-USE: roles come from the names.
        let admin = IMAPServer(host: "127.0.0.1", port: 3143, transportSecurity: .plainText)
        try await admin.connect()
        try await admin.login(username: base.user, password: "alice")
        for name in ["Archive", "Trash"] { try? await admin.createMailbox(name) }
        try await admin.disconnect()

        let store = try base.tempStore()
        let session = try await SwiftMailIMAPSession.connect(endpoint: base.endpoint, username: base.user, password: "alice")
        let syncer = AccountSyncer(accountID: base.user, store: store, session: session, initialWindow: 50)
        let folders = try await syncer.syncFolderList()
        #expect(folders.first { $0.name == "Archive" }?.role == "archive")

        let subject = "Outbox probe \(UUID().uuidString.prefix(8))"
        try await base.send(subject, html: "<p>outbox</p>")
        _ = try await syncer.syncFolder("INBOX")
        let message = try #require(try store.messages(accountID: base.user, mailbox: "INBOX", limit: 100).first { $0.subject == subject })

        try await syncer.perform(.markRead(true), mailbox: "INBOX", uids: [message.uid])
        #expect(try await syncer.flushOutbox().sent == 1)
        #expect(try await serverState(subject: subject, folder: "INBOX") == (found: true, seen: true))

        try await syncer.perform(.archive, mailbox: "INBOX", uids: [message.uid], undoWindow: 0)
        #expect(try await syncer.flushOutbox().sent == 1)
        #expect(try await serverState(subject: subject, folder: "INBOX").found == false)
        #expect(try await serverState(subject: subject, folder: "Archive") == (found: true, seen: true))

        _ = try await syncer.syncFolder("Archive")
        #expect(try store.messages(accountID: base.user, mailbox: "Archive", limit: 100).contains { $0.subject == subject })
        await session.disconnect()
    }
}
