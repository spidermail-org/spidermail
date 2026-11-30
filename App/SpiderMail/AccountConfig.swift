import Foundation
import SpiderSync

/// Non-secret account settings, stored as JSON in Application Support.
/// The password lives in the Keychain under `passwordKeychainAccount`.
struct AccountConfig: Codable, Equatable, Identifiable, Sendable {
    var id: String { email }
    var email: String
    var displayName: String
    var imap: ServerEndpoint
    /// Outgoing server; nil for accounts saved before sending existed. Uses the same password.
    var smtp: ServerEndpoint?
    var username: String

    var passwordKeychainAccount: String { "\(username)@\(imap.host)" }
    var address: MailAddress { MailAddress(name: displayName == email ? nil : displayName, address: email) }
    /// Gmail files sent mail into Sent by itself; appending our own copy would duplicate it.
    var serverSavesSentCopy: Bool { imap.host.lowercased().hasSuffix("gmail.com") }

    static let passwordService = "app.spidermail.imap-password"
    static let storeKeyService = "app.spidermail.store-key"
}

/// Where the app keeps its files: Application Support/SpiderMail (inside the sandbox container).
enum AppPaths {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("SpiderMail", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    static var accountsFile: URL { directory.appendingPathComponent("accounts.json") }
    static var storeFile: URL { directory.appendingPathComponent("mail.sqlite") }
}

enum AccountRegistry {
    static func load() -> [AccountConfig] {
        guard let data = try? Data(contentsOf: AppPaths.accountsFile) else { return [] }
        return (try? JSONDecoder().decode([AccountConfig].self, from: data)) ?? []
    }

    static func save(_ accounts: [AccountConfig]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(accounts).write(to: AppPaths.accountsFile, options: .atomic)
    }
}

/// Known provider defaults, so most people only type their address and app password.
enum ProviderPresets {
    static func smtp(for email: String) -> ServerEndpoint? {
        let domain = email.split(separator: "@").last.map { String($0).lowercased() } ?? ""
        switch domain {
        case "gmail.com", "googlemail.com": return .init(host: "smtp.gmail.com", port: 465, security: .implicitTLS)
        case "icloud.com", "me.com", "mac.com": return .init(host: "smtp.mail.me.com", port: 587, security: .startTLS)
        case "fastmail.com", "fastmail.fm": return .init(host: "smtp.fastmail.com", port: 465, security: .implicitTLS)
        case "yahoo.com", "ymail.com": return .init(host: "smtp.mail.yahoo.com", port: 465, security: .implicitTLS)
        default: return nil
        }
    }

    static func imap(for email: String) -> ServerEndpoint? {
        let domain = email.split(separator: "@").last.map { String($0).lowercased() } ?? ""
        switch domain {
        case "gmail.com", "googlemail.com": return .init(host: "imap.gmail.com", port: 993, security: .implicitTLS)
        case "icloud.com", "me.com", "mac.com": return .init(host: "imap.mail.me.com", port: 993, security: .implicitTLS)
        case "fastmail.com", "fastmail.fm": return .init(host: "imap.fastmail.com", port: 993, security: .implicitTLS)
        case "yahoo.com", "ymail.com": return .init(host: "imap.mail.yahoo.com", port: 993, security: .implicitTLS)
        default: return nil
        }
    }
}
