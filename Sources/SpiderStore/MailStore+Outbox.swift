import Foundation
import GRDB

/// A change the user made that still has to reach the server. The local effect is applied
/// when it is queued (flags change, moved messages are hidden), so the UI never waits.
public struct PendingChange: Codable, Equatable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "pending_change"

    public enum Kind: String, Codable, Sendable {
        case markSeen, markUnseen, flag, unflag, move
        /// \\Deleted + UID EXPUNGE: permanent, never undoable once sent.
        case expunge

        public var isMove: Bool { self == .move }
        /// Moves and permanent deletes hide their messages until the server confirms.
        public var hidesMessages: Bool { self == .move || self == .expunge }
        public var isFlagChange: Bool { !hidesMessages }
        public var inverse: Kind? {
            switch self {
            case .markSeen: .markUnseen
            case .markUnseen: .markSeen
            case .flag: .unflag
            case .unflag: .flag
            case .move, .expunge: nil
            }
        }
    }

    public var id: Int64?
    public var accountID: String
    public var mailbox: String
    public var kind: Kind
    /// Comma-separated UIDs in `mailbox`.
    public var uidList: String
    /// Destination folder for moves.
    public var target: String?
    /// Not sent before this time (the undo window for moves).
    public var notBefore: Date
    public var attempts: Int
    public var lastError: String?
    public var createdAt: Date

    public init(accountID: String, mailbox: String, kind: Kind, uids: [Int64], target: String? = nil, notBefore: Date = Date()) {
        self.accountID = accountID
        self.mailbox = mailbox
        self.kind = kind
        self.uidList = uids.sorted().map(String.init).joined(separator: ",")
        self.target = target
        self.notBefore = notBefore
        self.attempts = 0
        self.createdAt = Date()
    }

    public var uids: [Int64] { uidList.split(separator: ",").compactMap { Int64($0) } }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

extension MailStore {
    static func registerOutboxMigration(_ m: inout DatabaseMigrator) {
        m.registerMigration("v3-outbox") { db in
            try db.create(table: "pending_change") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("accountID", .text).notNull()
                t.column("mailbox", .text).notNull()
                t.column("kind", .text).notNull()
                t.column("uidList", .text).notNull()
                t.column("target", .text)
                t.column("notBefore", .datetime).notNull()
                t.column("attempts", .integer).notNull().defaults(to: 0)
                t.column("lastError", .text)
                t.column("createdAt", .datetime).notNull()
            }
            // Set while a queued move has not reached the server: the message is hidden from lists.
            try db.alter(table: "message") { t in
                t.add(column: "hiddenByChange", .integer)
            }
        }
    }

    /// Queues a change and applies its local effect in one transaction.
    @discardableResult
    public func enqueue(_ change: PendingChange) throws -> PendingChange {
        try dbQueue.write { db in
            var change = change
            try change.insert(db)
            let filter = Column("accountID") == change.accountID && Column("mailbox") == change.mailbox
                && change.uids.contains(Column("uid"))
            let messages = StoredMessage.filter(filter)
            switch change.kind {
            case .markSeen: try messages.updateAll(db, Column("seen").set(to: true))
            case .markUnseen: try messages.updateAll(db, Column("seen").set(to: false))
            case .flag: try messages.updateAll(db, Column("flagged").set(to: true))
            case .unflag: try messages.updateAll(db, Column("flagged").set(to: false))
            case .move, .expunge: try messages.updateAll(db, Column("hiddenByChange").set(to: change.id))
            }
            return change
        }
    }

    /// Cancels a queued move that has not been sent yet and shows its messages again.
    /// Returns false if it is no longer pending (already sent, or failed and rolled back).
    public func cancelPendingMove(id: Int64) throws -> Bool {
        try dbQueue.write { db in
            guard let change = try PendingChange.fetchOne(db, key: id), change.kind.isMove else { return false }
            // Already on its way to the server: too late to undo locally.
            if try Bool.fetchOne(db, sql: "SELECT sending FROM pending_change WHERE id = ?", arguments: [id]) == true { return false }
            try db.execute(sql: "UPDATE message SET hiddenByChange = NULL WHERE hiddenByChange = ?", arguments: [id])
            try change.delete(db)
            return true
        }
    }

    static func registerOutboxClaimMigration(_ m: inout DatabaseMigrator) {
        m.registerMigration("v16-outbox-sending") { db in
            // Set just before a change is sent, in the same step that checks it still exists, so
            // Undo cannot report success for a move that is already going out.
            try db.alter(table: "pending_change") { t in t.add(column: "sending", .boolean).notNull().defaults(to: false) }
        }
    }

    /// Marks a change as being sent. False if it no longer exists (it was undone meanwhile).
    public func claimChange(_ change: PendingChange) throws -> Bool {
        guard let id = change.id else { return false }
        return try dbQueue.write { db in
            try db.execute(sql: "UPDATE pending_change SET sending = 1 WHERE id = ?", arguments: [id])
            return db.changesCount > 0
        }
    }

    /// The change was not sent after all (nothing reached the server); it can be undone again.
    public func releaseChange(_ change: PendingChange) throws {
        guard let id = change.id else { return }
        try dbQueue.write { db in try db.execute(sql: "UPDATE pending_change SET sending = 0 WHERE id = ?", arguments: [id]) }
    }

    public func dueChanges(accountID: String, now: Date = Date()) throws -> [PendingChange] {
        try dbQueue.read { db in
            try PendingChange
                .filter(Column("accountID") == accountID && Column("notBefore") <= now)
                .order(Column("id"))
                .fetchAll(db)
        }
    }

    public func pendingChanges(accountID: String) throws -> [PendingChange] {
        try dbQueue.read { db in
            try PendingChange.filter(Column("accountID") == accountID).order(Column("id")).fetchAll(db)
        }
    }

    /// The server applied the change. A move's local rows go away; the destination folder's
    /// next sync brings the messages back under their new UIDs.
    public func completeChange(_ change: PendingChange) throws {
        try dbQueue.write { db in
            if change.kind.hidesMessages, let id = change.id {
                _ = try StoredMessage.filter(Column("hiddenByChange") == id).deleteAll(db)
            }
            _ = try change.delete(db)
        }
    }

    /// Records a failed attempt. With `giveUp`, the change is dropped: a hidden move is shown
    /// again, and a flag change stops shielding the message, so the next sync restores the
    /// server's real state.
    public func failChange(_ change: PendingChange, error: String, giveUp: Bool) throws {
        try dbQueue.write { db in
            guard let id = change.id else { return }
            if giveUp {
                try db.execute(sql: "UPDATE message SET hiddenByChange = NULL WHERE hiddenByChange = ?", arguments: [id])
                _ = try change.delete(db)
            } else {
                try db.execute(sql: "UPDATE pending_change SET attempts = attempts + 1, sending = 0, lastError = ? WHERE id = ?",
                               arguments: [error, id])
            }
        }
    }

    /// UIDs in a folder whose flags have a change queued; sync must not overwrite them yet.
    public func uidsWithPendingFlagChanges(accountID: String, mailbox: String) throws -> Set<Int64> {
        try dbQueue.read { db in
            let changes = try PendingChange
                .filter(Column("accountID") == accountID && Column("mailbox") == mailbox)
                .fetchAll(db)
            return Set(changes.filter(\.kind.isFlagChange).flatMap(\.uids))
        }
    }
}
