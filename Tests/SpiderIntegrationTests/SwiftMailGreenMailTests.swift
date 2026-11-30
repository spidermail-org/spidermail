import Foundation
import SwiftMail
import Testing

/// End-to-end checks of SwiftMail against the local GreenMail server (dev/docker-compose.yml).
/// Skipped unless SPIDER_GREENMAIL=1, so `swift test` stays offline by default:
///
///   docker compose -f dev/docker-compose.yml up -d
///   SPIDER_GREENMAIL=1 swift test --filter SwiftMailGreenMailTests
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPIDER_GREENMAIL"] == "1"), .serialized)
struct SwiftMailGreenMailTests {
    static let user = "alice@spider.test"
    static let password = "alice"

    func imap() async throws -> IMAPServer {
        let server = IMAPServer(host: "127.0.0.1", port: 3143, transportSecurity: .plainText)
        try await server.connect()
        try await server.login(username: Self.user, password: Self.password)
        return server
    }

    func smtp() async throws -> SMTPServer {
        let server = SMTPServer(host: "127.0.0.1", port: 3025, transportSecurity: .plainText)
        try await server.connect()
        try await server.login(username: Self.user, password: Self.password)
        return server
    }

    func send(subject: String, html: String? = nil, attachment: SwiftMail.Attachment? = nil) async throws {
        let server = try await smtp()
        let email = Email(
            sender: EmailAddress(name: "Åsa Björk", address: "asa@studio.example"),
            recipients: [EmailAddress(name: "Alice", address: Self.user)],
            subject: subject,
            textBody: "Plain body for \(subject)",
            htmlBody: html,
            attachments: attachment.map { [$0] }
        )
        _ = try await server.sendEmail(email)
        try await server.disconnect()
    }

    @Test func sendThenFetchFullMessage() async throws {
        let subject = "Förslag \(UUID().uuidString.prefix(8))"
        let html = #"<p>Hej</p><img src="https://papier.us1.list-manage.com/track/open.php?u=1" width="1" height="1">"#
        let pdf = SwiftMail.Attachment(filename: "résumé.pdf", mimeType: "application/pdf", data: Data("%PDF-1.4 fake".utf8))
        try await send(subject: subject, html: html, attachment: pdf)

        let server = try await imap()
        let inbox = try await server.selectMailbox("INBOX")
        let latest = try #require(inbox.latest(5))
        var found: Message?
        for try await message in server.fetchMessages(using: latest) where message.subject == subject {
            found = message
        }
        let message = try #require(found, "sent message not found in INBOX")
        #expect(message.textBody?.contains("Plain body for \(subject)") == true)
        #expect(message.htmlBody?.contains("list-manage.com") == true)
        #expect(message.attachments.map { $0.filename ?? $0.suggestedFilename } == ["résumé.pdf"])
        #expect(message.attachments.first?.decodedData() == Data("%PDF-1.4 fake".utf8))
        #expect(message.fromAddresses.first.map { "\($0)" }?.contains("asa@studio.example") == true)
        try await server.disconnect()
    }

    @Test func idleSeesNewMailQuickly() async throws {
        let server = try await imap()
        let session = try await server.idle(on: "INBOX")

        let clock = ContinuousClock()
        let sentAt = clock.now
        try await send(subject: "IDLE probe \(UUID().uuidString.prefix(8))")

        let gotExists = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await event in session.events {
                    if case .exists = event { return true }
                }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(10))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        let latency = clock.now - sentAt
        try await session.done()
        try await server.disconnect()

        #expect(gotExists, "no EXISTS event within 10 s of sending")
        print("IDLE latency (send -> EXISTS): \(latency)")
    }
}
