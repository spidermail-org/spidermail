import Foundation
import SpiderStore
import SpiderSync
import SwiftMail
import Testing

/// Compose -> queue -> SMTP -> IMAP round trip on GreenMail. Skipped unless SPIDER_GREENMAIL=1.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPIDER_GREENMAIL"] == "1"), .timeLimit(.minutes(1)))
struct SendGreenMailTests {
    let base: AccountSyncerGreenMailTests

    init() async throws {
        base = try await AccountSyncerGreenMailTests()
    }

    @Test func sendSaveSentCopyAndThreadAReply() async throws {
        let admin = IMAPServer(host: "127.0.0.1", port: 3143, transportSecurity: .plainText)
        try await admin.connect()
        try await admin.login(username: base.user, password: base.user)
        try? await admin.createMailbox("Sent")
        try await admin.disconnect()

        let store = try base.tempStore()
        let session = try await SwiftMailIMAPSession.connect(endpoint: base.endpoint, username: base.user, password: base.user)
        let smtp = SwiftMailSMTPTransport(endpoint: .init(host: "127.0.0.1", port: 3025, security: .plainText), username: base.user, password: base.user)
        let syncer = AccountSyncer(accountID: base.user, store: store, session: session, initialWindow: 100, smtp: smtp)
        try await syncer.syncFolderList()
        _ = try await syncer.syncFolder("INBOX")

        let me = MailAddress(name: "Alice", address: base.user)
        let subject = "Send probe \(UUID().uuidString.prefix(8)) – Grüße"
        let first = OutgoingMessage(from: me, to: [me], subject: subject, text: "First message, with ümlauts.")
        _ = try await syncer.queueSend(first, fromDraft: nil, delay: 0)
        let r1 = try await syncer.flushSends()
        #expect(r1.sent == 1)
        #expect(r1.sentCopyFailures.isEmpty)

        _ = try await syncer.syncFolder("INBOX")
        _ = try await syncer.syncFolder("Sent")
        let received = try #require(try store.messages(accountID: base.user, mailbox: "INBOX", limit: 200).first { $0.subject == subject })
        #expect(received.messageID == first.messageID)
        #expect(try store.messages(accountID: base.user, mailbox: "Sent", limit: 200).contains { $0.subject == subject })

        // Reply built from the received raw source, sent, and threaded.
        let body = try await syncer.body(mailbox: "INBOX", uid: received.uid)
        #expect(body.text?.contains("ümlauts") == true)
        let reply = try ComposeFactory.make(.reply, original: body.raw, me: me)
        _ = try await syncer.queueSend(reply, fromDraft: nil, delay: 0)
        #expect(try await syncer.flushSends().sent == 1)

        _ = try await syncer.syncFolder("INBOX")
        let replyReceived = try #require(try store.messages(accountID: base.user, mailbox: "INBOX", limit: 200).first { $0.subject == "Re: \(subject)" })
        #expect(replyReceived.inReplyTo == first.messageID)
        await session.disconnect()
    }
}
