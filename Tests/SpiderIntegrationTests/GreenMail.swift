import Foundation
import SwiftMail

/// Shared helpers for the GreenMail integration suites.
///
/// Every test gets its own mailbox: GreenMail creates a user on first delivery, with the
/// address as the password. Suites run in parallel (and the dev app may be connected to the
/// shared test users), so sharing one inbox made tests race over counts, moves and IDLE.
enum GreenMail {
    static let imapPort = 3143
    static let smtpPort = 3025

    /// A new, empty-but-for-one-setup-message mailbox nobody else uses. Password = address.
    static func freshUser() async throws -> String {
        let user = "t-\(UUID().uuidString.prefix(8).lowercased())@spider.test"
        let smtp = SMTPServer(host: "127.0.0.1", port: smtpPort, transportSecurity: .plainText)
        try await smtp.connect()
        _ = try await smtp.sendEmail(Email(sender: EmailAddress(address: "setup@spider.test"),
                                           recipients: [EmailAddress(address: user)],
                                           subject: "setup", textBody: "creates the mailbox"))
        try? await smtp.disconnect()
        // Delivery is asynchronous inside GreenMail: wait until the account accepts a login.
        for _ in 0..<40 {
            let imap = IMAPServer(host: "127.0.0.1", port: imapPort, transportSecurity: .plainText)
            do {
                try await imap.connect()
                try await imap.login(username: user, password: user)
                try? await imap.disconnect()
                return user
            } catch {
                try? await imap.disconnect()
                try await Task.sleep(for: .milliseconds(50))
            }
        }
        throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "GreenMail never created \(user)"])
    }

    /// What the server itself says about a subject in a folder, over a separate connection.
    static func serverState(user: String, subject: String, folder: String) async throws -> (found: Bool, seen: Bool) {
        let server = IMAPServer(host: "127.0.0.1", port: imapPort, transportSecurity: .plainText)
        try await server.connect()
        try await server.login(username: user, password: user)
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

    static func createFolders(_ names: [String], user: String) async throws {
        let admin = IMAPServer(host: "127.0.0.1", port: imapPort, transportSecurity: .plainText)
        try await admin.connect()
        try await admin.login(username: user, password: user)
        for name in names { try? await admin.createMailbox(name) }
        try await admin.disconnect()
    }
}
