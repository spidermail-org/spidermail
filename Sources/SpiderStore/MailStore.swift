import Foundation
import GRDB
import Security

/// A message as stored locally: what the list view and search need. Bodies live in `message_body`.
public struct StoredMessage: Codable, Equatable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "message"

    public var id: Int64?
    public var accountID: String
    public var mailbox: String
    public var uid: Int64
    public var messageID: String?
    public var subject: String
    public var fromName: String
    public var fromAddress: String
    public var date: Date?
    public var snippet: String
    // v2
    public var seen: Bool
    public var flagged: Bool
    public var answered: Bool
    public var size: Int64?
    public var inReplyTo: String?
    public var listUnsubscribe: String?
    /// The list supports RFC 8058 one-click unsubscribe (List-Unsubscribe-Post header).
    public var listUnsubscribePost: Bool = false
    /// Raw References header (v7) and the conversation this message belongs to.
    public var references: String?
    public var threadID: String?
    /// Inbox tab (v8): the server's own tab where it has them (Gmail), else decided on this Mac
    /// by MailClassifier.
    public var category: MailCategory = .primary
    /// v11: has attachments? From BODYSTRUCTURE at sync; nil = not known (synced before v11).
    public var hasAttachment: Bool?
    /// v19: the receiving server confirmed the sender (`SenderVerification`), read from the
    /// downloaded source. nil = not downloaded, or downloaded before v19 and not looked at yet.
    public var senderVerified: Bool?

    public init(
        id: Int64? = nil, accountID: String, mailbox: String, uid: Int64, messageID: String?,
        subject: String, fromName: String, fromAddress: String, date: Date?, snippet: String,
        seen: Bool = false, flagged: Bool = false, answered: Bool = false,
        size: Int64? = nil, inReplyTo: String? = nil, listUnsubscribe: String? = nil
    ) {
        self.id = id
        self.accountID = accountID
        self.mailbox = mailbox
        self.uid = uid
        self.messageID = messageID
        self.subject = subject
        self.fromName = fromName
        self.fromAddress = fromAddress
        self.date = date
        self.snippet = snippet
        self.seen = seen
        self.flagged = flagged
        self.answered = answered
        self.size = size
        self.inReplyTo = inReplyTo
        self.listUnsubscribe = listUnsubscribe
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

/// Encrypted local mail store. The whole SQLite file is encrypted with SQLCipher;
/// the key is supplied by the caller (the app keeps it in the Keychain).
public final class MailStore: Sendable {
    public let dbQueue: DatabaseQueue

    public init(path: String, key: Data) throws {
        precondition(key.count == 32, "MailStore key must be 32 bytes")
        var config = Configuration()
        // The MCP server process reads and queues changes while the app syncs: wait for the
        // other process's short write instead of failing with SQLITE_BUSY.
        config.busyMode = .timeout(5)
        // WAL: the other process's reads no longer wait for our writes (and ours for theirs).
        config.journalMode = .wal
        config.prepareDatabase { db in
            // Raw 256-bit key, skips SQLCipher's PBKDF2 (the key is already random, not a password).
            try db.execute(sql: "PRAGMA key = \"x'\(key.hexString)'\"")
        }
        dbQueue = try DatabaseQueue(path: path, configuration: config)
        try Self.migrator.migrate(dbQueue)
    }

    static var migrator: DatabaseMigrator {
        var m = DatabaseMigrator()
        m.registerMigration("v1") { db in
            try db.create(table: "message") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("accountID", .text).notNull()
                t.column("mailbox", .text).notNull()
                t.column("uid", .integer).notNull()
                t.column("messageID", .text)
                t.column("subject", .text).notNull()
                t.column("fromName", .text).notNull()
                t.column("fromAddress", .text).notNull()
                t.column("date", .datetime)
                t.column("snippet", .text).notNull()
                t.uniqueKey(["accountID", "mailbox", "uid"])
            }
            try db.create(index: "message_date", on: "message", columns: ["date"])
            try db.create(virtualTable: "message_ft", using: FTS5()) { t in
                t.synchronize(withTable: "message")
                t.tokenizer = .unicode61()
                t.column("subject")
                t.column("fromName")
                t.column("fromAddress")
                t.column("snippet")
            }
        }
        registerSyncMigration(&m)    // v2, MailStore+Sync.swift
        registerOutboxMigration(&m)  // v3, MailStore+Outbox.swift
        registerSendMigration(&m)    // v4 + v5, MailStore+Send.swift
        registerLedgerMigration(&m)  // v6, MailStore+Ledger.swift
        registerThreadMigration(&m)  // v7, MailStore+Threads.swift
        registerCategoryMigration(&m) // v8, MailStore+Categories.swift
        registerCorrectionsMigration(&m) // v9, MailStore+Corrections.swift
        registerSnoozeMigration(&m)   // v10, MailStore+Snooze.swift
        registerSearchMigration(&m)   // v11, MailStore+Search.swift
        registerImageSenderMigration(&m) // v12, MailStore+ImageSenders.swift
        registerAgentMigration(&m)    // v13, MailStore+Agent.swift
        registerContactMigration(&m)  // v14, MailStore+Contacts.swift
        registerTemplateMigration(&m) // v15, MailStore+Templates.swift
        registerOutboxClaimMigration(&m) // v16, MailStore+Outbox.swift
        registerThreadIndexMigration(&m) // v17, MailStore+Threads.swift
        registerSearchTriggerMigration(&m) // v18, MailStore+Search.swift
        registerLogoMigration(&m)     // v19, MailStore+Logos.swift
        registerWindowMigration(&m)   // v20, MailStore+Sync.swift
        return m
    }

    /// Inserts or updates by (accountID, mailbox, uid).
    public func upsert(_ messages: [StoredMessage]) throws {
        try dbQueue.write { db in
            for message in messages {
                try message.upsert(db)
            }
        }
    }

    public func count() throws -> Int {
        try dbQueue.read { try StoredMessage.fetchCount($0) }
    }

}

extension Data {
    var hexString: String { map { String(format: "%02x", $0) }.joined() }

    /// 32 random bytes from the system CSPRNG, for a new store key.
    public static func randomStoreKey() -> Data {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed")
        return Data(bytes)
    }
}
