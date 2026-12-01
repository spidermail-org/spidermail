import Foundation
import SpiderNet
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
    /// How this account signs in. nil (accounts saved before OAuth existed) means password.
    var auth: AuthKind?

    enum AuthKind: String, Codable, Sendable { case password, microsoft, google }
    var usesMicrosoft: Bool { auth == .microsoft }
    var usesOAuth: Bool { auth == .microsoft || auth == .google }

    /// Other addresses this account can send from (aliases, a second address on your domain).
    /// Your provider must already accept them as senders for this account.
    var aliases: [MailAddress]?

    var passwordKeychainAccount: String { "\(username)@\(imap.host)" }
    /// The account's own address first, then its aliases.
    var identities: [MailAddress] { [address] + (aliases ?? []).filter { $0.address.caseInsensitiveCompare(email) != .orderedSame } }
    var address: MailAddress { MailAddress(name: displayName == email ? nil : displayName, address: email) }
    /// Gmail files sent mail into Sent by itself; appending our own copy would duplicate it.
    var serverSavesSentCopy: Bool { imap.host.lowercased().hasSuffix("gmail.com") }

    static let passwordService = "com.nihaln.spidermail.imap-password"
    /// OAuth tokens (JSON), same Keychain account as the password would use.
    static let oauthTokensService = "com.nihaln.spidermail.oauth-tokens"
    static let storeKeyService = "com.nihaln.spidermail.store-key"
}

/// Where the app keeps its files: Application Support/SpiderMail (inside the sandbox container).
enum AppPaths {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var name = "SpiderMail"
        #if DEBUG
        // SPIDER_DEV_PROFILE=demo keeps a second, separate set of files (accounts, store, engine lock),
        // so a recording or a test run shows only its own test accounts, never the real ones.
        if let profile = ProcessInfo.processInfo.environment["SPIDER_DEV_PROFILE"],
           !profile.isEmpty, profile.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) {
            name += "-" + profile
        }
        #endif
        let dir = base.appendingPathComponent(name, isDirectory: true)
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
    /// Microsoft account servers. Outlook.com values are from Microsoft's "POP, IMAP, and SMTP
    /// settings for Outlook.com" page (checked 2026-11-30). Microsoft 365 work/school values
    /// are NOT stated on Microsoft's pages we read: unverified, and editable in the sign-in sheet.
    static func microsoft(for email: String) -> (imap: ServerEndpoint, smtp: ServerEndpoint, verified: Bool) {
        let domain = email.split(separator: "@").last.map { String($0).lowercased() } ?? ""
        let personal = ["outlook.com", "hotmail.com", "live.com", "msn.com"].contains(domain)
        let imap = ServerEndpoint(host: "outlook.office365.com", port: 993, security: .implicitTLS)
        let smtp = personal
            ? ServerEndpoint(host: "smtp-mail.outlook.com", port: 587, security: .startTLS)
            : ServerEndpoint(host: "smtp.office365.com", port: 587, security: .startTLS)
        return (imap, smtp, personal)
    }

    /// The registered Microsoft app (client) ID, from the build setting SPIDER_MICROSOFT_CLIENT_ID.
    /// A public identifier, not a secret. Empty until an app registration exists.
    static var microsoftClientID: String? {
        let id = (Bundle.main.object(forInfoDictionaryKey: "SpiderMicrosoftClientID") as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        return id.isEmpty || id.hasPrefix("$(") ? nil : id
    }

    /// The Google OAuth client (type "Desktop app") from the build settings SPIDER_GOOGLE_CLIENT_ID
    /// and SPIDER_GOOGLE_CLIENT_SECRET (set in the gitignored Signing.xcconfig). nil = no Google sign-in.
    static var google: OAuthProvider? {
        func setting(_ key: String) -> String? {
            let v = (Bundle.main.object(forInfoDictionaryKey: key) as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            return v.isEmpty || v.hasPrefix("$(") ? nil : v
        }
        guard let id = setting("SpiderGoogleClientID") else { return nil }
        return .google(clientID: id, clientSecret: setting("SpiderGoogleClientSecret"))
    }

    /// The provider an OAuth account signs in with, when this build is set up for it.
    static func oauthProvider(for kind: AccountConfig.AuthKind?) -> OAuthProvider? {
        switch kind {
        case .microsoft: microsoftClientID.map { .microsoft(clientID: $0) }
        case .google: google
        default: nil
        }
    }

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
