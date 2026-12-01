import Foundation
import SpiderStore
import SpiderNet
import SpiderSync
import SwiftMail
import Testing

/// AccountSyncer + SwiftMailIMAPSession against the local GreenMail server.
/// Skipped unless SPIDER_GREENMAIL=1 (see SwiftMailGreenMailTests).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPIDER_GREENMAIL"] == "1"), .serialized)
struct AccountSyncerGreenMailTests {
    let endpoint = ServerEndpoint(host: "127.0.0.1", port: 3143, security: .plainText)
    /// A mailbox of this test's own (password = address); see GreenMail.freshUser.
    let user: String

    init() async throws {
        user = try await GreenMail.freshUser()
    }

    func tempStore() throws -> MailStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-it-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
    }

    func send(_ subject: String, html: String) async throws {
        let smtp = SMTPServer(host: "127.0.0.1", port: 3025, transportSecurity: .plainText)
        try await smtp.connect()
        try await smtp.login(username: user, password: user)
        _ = try await smtp.sendEmail(Email(
            sender: EmailAddress(name: "Papier Weekly", address: "news@papier.example"),
            recipients: [EmailAddress(address: user)],
            subject: subject, textBody: "Plain \(subject)", htmlBody: html
        ))
        try await smtp.disconnect()
    }

    @Test func syncNewMailBodyAndKeepUnread() async throws {
        let store = try tempStore()
        let session = try await SwiftMailIMAPSession.connect(endpoint: endpoint, username: user, password: user)
        let syncer = AccountSyncer(accountID: user, store: store, session: session, initialWindow: 20)
        try await syncer.syncFolderList()
        _ = try await syncer.syncFolder("INBOX")

        let subject = "Sync probe \(UUID().uuidString.prefix(8))"
        try await send(subject, html: #"<p>Hello</p><img src="https://t.yesware.com/t/1" width="1" height="1">"#)
        // Other suites share this inbox and may deliver concurrently, so expect "at least ours".
        let report = try await syncer.syncFolder("INBOX")
        #expect(report.added >= 1)

        let message = try #require(try store.messages(accountID: user, mailbox: "INBOX", limit: 50).first { $0.subject == subject })
        #expect(message.seen == false)

        let body = try await syncer.body(mailbox: "INBOX", uid: message.uid)
        #expect(body.trackersRemoved == 1)
        #expect(body.html?.contains("yesware") == false)

        // Fetching the body must not have set \Seen on the server.
        _ = try await syncer.syncFolder("INBOX")
        #expect(try store.message(accountID: user, mailbox: "INBOX", uid: message.uid)?.seen == false)
        await session.disconnect()
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPIDER_GREENMAIL"] == "1"), .timeLimit(.minutes(1)))
struct PushGreenMailTests {
    @Test func idlePushDeliversNewMail() async throws {
        let base = try await AccountSyncerGreenMailTests()
        let store = try base.tempStore()
        let session = try await SwiftMailIMAPSession.connect(endpoint: base.endpoint, username: base.user, password: base.user)
        let syncer = AccountSyncer(accountID: base.user, store: store, session: session, initialWindow: 5)
        try await syncer.syncFolderList()

        var reports = syncer.push(folder: "INBOX").makeAsyncIterator()
        _ = try await reports.next()  // catch-up sync

        let subject = "Push probe \(UUID().uuidString.prefix(8))"
        let clock = ContinuousClock()
        let sent = clock.now
        try await base.send(subject, html: "<p>push</p>")

        // Other suites may deliver too: keep reading pushed syncs until ours is stored.
        // The suite's time limit fails the test if push never delivers it.
        var arrived = false
        while !arrived, try await reports.next() != nil {
            arrived = try store.messages(accountID: base.user, mailbox: "INBOX", limit: 50).contains { $0.subject == subject }
        }
        print("IDLE push: send -> stored in \(clock.now - sent)")
        #expect(arrived)
        await session.disconnect()
    }
}
