import Foundation
import SpiderStore
import SpiderNet
import SpiderSync
import SwiftMail
import Testing

/// Search filters on a real IMAP server: SEARCH FROM / UNSEEN, and "has attachment" decided
/// from the Content-Type header before any body is downloaded. Skipped unless SPIDER_GREENMAIL=1.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPIDER_GREENMAIL"] == "1"), .timeLimit(.minutes(1)))
struct SearchFilterGreenMailTests {
    let base: AccountSyncerGreenMailTests

    init() async throws {
        base = try await AccountSyncerGreenMailTests()
    }

    func send(_ subject: String, from: String, attachment: Bool) async throws {
        let smtp = SMTPServer(host: "127.0.0.1", port: 3025, transportSecurity: .plainText)
        try await smtp.connect()
        try await smtp.login(username: base.user, password: base.user)
        _ = try await smtp.sendEmail(Email(
            sender: EmailAddress(address: from), recipients: [EmailAddress(address: base.user)],
            subject: subject, textBody: "Body of \(subject)",
            attachments: attachment ? [SwiftMail.Attachment(filename: "lease.pdf", mimeType: "application/pdf", data: Data("%PDF-1.4".utf8))] : nil
        ))
        try await smtp.disconnect()
    }

    @Test func filtersAgainstARealServer() async throws {
        let tag = UUID().uuidString.prefix(6)
        try await send("Lease \(tag) signed", from: "maya@lease.example", attachment: true)
        try await send("Lease \(tag) question", from: "maya@lease.example", attachment: false)
        try await send("Lease \(tag) ride", from: "tomas@ride.example", attachment: true)

        let store = try base.tempStore()
        let session = try await SwiftMailIMAPSession.connect(endpoint: base.endpoint, username: base.user, password: base.user)
        let syncer = AccountSyncer(accountID: base.user, store: store, session: session)
        try await syncer.syncFolderList()
        _ = try await syncer.syncFolder("INBOX")

        // From BODYSTRUCTURE at sync, before any body is downloaded.
        let stored = try store.messages(accountID: base.user, mailbox: "INBOX", limit: 10)
        #expect(stored.first { $0.subject.hasSuffix("signed") }?.hasAttachment == true)
        #expect(stored.first { $0.subject.hasSuffix("question") }?.hasAttachment == false)
        #expect(try store.search("lease from:maya has:attachment").map(\.subject) == ["Lease \(tag) signed"])

        // Server: SEARCH TEXT + FROM + UNSEEN; attachments checked here. GreenMail matches FROM
        // against the whole address only (RFC 3501 says substring, as Gmail and Dovecot do),
        // hence the full address.
        let ids = try await syncer.searchServer("\(tag) from:maya@lease.example is:unread has:attachment")
        #expect(try store.messages(rowIDs: ids).map(\.subject) == ["Lease \(tag) signed"])
        #expect(try await syncer.searchServer("\(tag) from:maya@lease.example is:unread").count == 2)
        #expect(try await syncer.searchServer("\(tag) from:maya@lease.example is:read").isEmpty)
        await session.disconnect()
    }
}
