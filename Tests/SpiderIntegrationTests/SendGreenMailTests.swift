import Foundation
import SpiderStore
import SpiderNet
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

    /// Formatted mail goes out as HTML plus a plain-text alternative; unformatted mail as plain
    /// text only. Both arrive and render through our own privacy pipeline.
    @Test func richTextSendsHTMLWithPlainAlternative() async throws {
        let store = try base.tempStore()
        let session = try await SwiftMailIMAPSession.connect(endpoint: base.endpoint, username: base.user, password: base.user)
        let smtp = SwiftMailSMTPTransport(endpoint: .init(host: "127.0.0.1", port: 3025, security: .plainText), username: base.user, password: base.user)
        let syncer = AccountSyncer(accountID: base.user, store: store, session: session, initialWindow: 100, smtp: smtp)
        try await syncer.syncFolderList()
        let me = MailAddress(address: base.user)
        let tag = UUID().uuidString.prefix(8)

        var rich = OutgoingMessage(from: me, to: [me], subject: "Rich \(tag)")
        let r = RichText([
            .init(.paragraph, [.init("Agenda for "), .init("Friday", bold: true), .init(": see "), .init("the doc", link: "https://docs.example/a")]),
            .init(.bullet, [.init("budget")]), .init(.bullet, [.init("hiring", italic: true)]),
        ])
        rich.rich = r
        rich.text = r.plainText
        var plain = OutgoingMessage(from: me, to: [me], subject: "Plain \(tag)", text: "Just text.")
        plain.rich = nil
        for m in [rich, plain] { _ = try await syncer.queueSend(m, fromDraft: nil, delay: 0) }
        #expect(try await syncer.flushSends().sent == 2)
        _ = try await syncer.syncFolder("INBOX")

        let all = try store.messages(accountID: base.user, mailbox: "INBOX", limit: 50)
        let richIn = try #require(all.first { $0.subject == "Rich \(tag)" })
        let parsed = try EMLParser.parse(try await syncer.body(mailbox: "INBOX", uid: richIn.uid).raw)
        #expect(parsed.htmlBody?.contains("<b>Friday</b>") == true)
        #expect(parsed.htmlBody?.contains("<ul><li>budget</li><li><i>hiring</i></li></ul>") == true)
        #expect(parsed.htmlBody?.contains(#"<a href="https://docs.example/a">the doc</a>"#) == true)
        #expect(parsed.textBody?.contains("• budget") == true)
        #expect(parsed.textBody?.contains("the doc <https://docs.example/a>") == true)

        let plainIn = try #require(all.first { $0.subject == "Plain \(tag)" })
        let plainParsed = try EMLParser.parse(try await syncer.body(mailbox: "INBOX", uid: plainIn.uid).raw)
        #expect(plainParsed.htmlBody == nil)
        #expect(plainParsed.textBody?.contains("Just text.") == true)
        await session.disconnect()
    }

    /// An invitation answer travels as real mail and arrives as a calendar REPLY the organizer's
    /// side can read: method, UID and the attendee's answer intact.
    @Test func inviteReplyArrivesAsCalendarReply() async throws {
        let store = try base.tempStore()
        let session = try await SwiftMailIMAPSession.connect(endpoint: base.endpoint, username: base.user, password: base.user)
        let smtp = SwiftMailSMTPTransport(endpoint: .init(host: "127.0.0.1", port: 3025, security: .plainText), username: base.user, password: base.user)
        let syncer = AccountSyncer(accountID: base.user, store: store, session: session, initialWindow: 100, smtp: smtp)
        try await syncer.syncFolderList()
        let ics = ["BEGIN:VCALENDAR", "METHOD:REQUEST", "BEGIN:VEVENT", "UID:round-trip-\(UUID().uuidString)", "SEQUENCE:1",
                   "DTSTART;TZID=Europe/Berlin:20261215T140000", "ORGANIZER;CN=Organizer:mailto:\(base.user)",
                   "ATTENDEE:mailto:\(base.user)", "SUMMARY:Round trip", "END:VEVENT", "END:VCALENDAR", ""].joined(separator: "\r\n")
        let invite = try #require(CalendarInvite.parse(Data(ics.utf8)))
        let reply = try #require(invite.replyMessage(.tentative, me: MailAddress(name: "Guest", address: base.user)))
        _ = try await syncer.queueSend(reply, fromDraft: nil, delay: 0)
        #expect(try await syncer.flushSends().sent == 1)
        _ = try await syncer.syncFolder("INBOX")
        let received = try #require(try store.messages(accountID: base.user, mailbox: "INBOX", limit: 50).first { $0.subject == "Tentatively accepted: Round trip" })
        let raw = try await syncer.body(mailbox: "INBOX", uid: received.uid).raw
        let back = try #require(CalendarInvite.find(inRaw: raw))
        #expect(back.method == "REPLY" && back.uid == invite.uid && back.sequence == 1)
        #expect(String(decoding: back.data, as: UTF8.self).contains("PARTSTAT=TENTATIVE"))
        let text = String(decoding: raw, as: UTF8.self).lowercased()
        #expect(text.contains("text/calendar") && text.contains("method=reply"))
        await session.disconnect()
    }
}
