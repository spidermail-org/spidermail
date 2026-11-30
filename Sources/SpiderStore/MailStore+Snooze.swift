import Foundation
import GRDB

/// A snoozed message: where it came from and when it comes back. Keyed by Message-ID because
/// its UID changes when it moves to the Snoozed folder and back.
public struct SnoozeRecord: Codable, Equatable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "snooze"

    public var accountID: String
    public var messageID: String
    public var originalMailbox: String
    public var until: Date
    public var createdAt: Date

    public init(accountID: String, messageID: String, originalMailbox: String, until: Date, createdAt: Date = Date()) {
        self.accountID = accountID
        self.messageID = messageID
        self.originalMailbox = originalMailbox
        self.until = until
        self.createdAt = createdAt
    }
}

extension MailStore {
    static func registerSnoozeMigration(_ m: inout DatabaseMigrator) {
        m.registerMigration("v10-snooze") { db in
            try db.create(table: "snooze") { t in
                t.column("accountID", .text).notNull()
                t.column("messageID", .text).notNull()
                t.column("originalMailbox", .text).notNull()
                t.column("until", .datetime).notNull().indexed()
                t.column("createdAt", .datetime).notNull()
                t.primaryKey(["accountID", "messageID"])
            }
        }
    }

    public func saveSnoozes(_ records: [SnoozeRecord]) throws {
        try dbQueue.write { db in for r in records { try r.upsert(db) } }
    }

    public func dueSnoozes(accountID: String, now: Date = Date()) throws -> [SnoozeRecord] {
        try dbQueue.read { db in
            try SnoozeRecord.filter(Column("accountID") == accountID && Column("until") <= now).order(Column("until")).fetchAll(db)
        }
    }

    public func snoozes(accountID: String) throws -> [SnoozeRecord] {
        try dbQueue.read { db in try SnoozeRecord.filter(Column("accountID") == accountID).order(Column("until")).fetchAll(db) }
    }

    public func removeSnoozes(accountID: String, messageIDs: [String]) throws {
        guard !messageIDs.isEmpty else { return }
        _ = try dbQueue.write { db in
            try SnoozeRecord.filter(Column("accountID") == accountID && messageIDs.contains(Column("messageID"))).deleteAll(db)
        }
    }
}
