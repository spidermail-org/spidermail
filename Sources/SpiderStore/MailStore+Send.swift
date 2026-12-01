import Foundation
import GRDB

/// A message in the outgoing queue. `payload` is the encoded message (opaque to the store).
public struct OutgoingRecord: Codable, Equatable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "outgoing"

    public enum State: String, Codable, Sendable {
        /// Waiting for its send time (the Undo Send window, or a retry backoff).
        case queued
        /// Claimed by a sender. Found in this state at launch = the app died mid-send.
        case sending
    }

    public var id: Int64?
    public var accountID: String
    public var payload: Data
    public var state: State
    public var notBefore: Date
    public var attempts: Int
    public var lastError: String?
    public var createdAt: Date

    public init(accountID: String, payload: Data, notBefore: Date) {
        self.accountID = accountID
        self.payload = payload
        self.state = .queued
        self.notBefore = notBefore
        self.attempts = 0
        self.createdAt = Date()
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

/// A message being written. `note` explains why a draft came back from the outgoing queue.
public struct DraftRecord: Codable, Equatable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "draft"

    public var id: Int64?
    public var accountID: String
    public var payload: Data
    public var note: String?
    public var updatedAt: Date
    /// Where the latest copy of this draft lives on the server (v5), so it can be replaced.
    public var serverFolder: String?
    public var serverUID: Int64?

    public init(id: Int64? = nil, accountID: String, payload: Data, note: String? = nil,
                serverFolder: String? = nil, serverUID: Int64? = nil) {
        self.id = id
        self.accountID = accountID
        self.payload = payload
        self.note = note
        self.updatedAt = Date()
        self.serverFolder = serverFolder
        self.serverUID = serverUID
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

extension MailStore {
    static func registerSendMigration(_ m: inout DatabaseMigrator) {
        m.registerMigration("v4-send") { db in
            try db.create(table: "outgoing") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("accountID", .text).notNull()
                t.column("payload", .blob).notNull()
                t.column("state", .text).notNull()
                t.column("notBefore", .datetime).notNull()
                t.column("attempts", .integer).notNull().defaults(to: 0)
                t.column("lastError", .text)
                t.column("createdAt", .datetime).notNull()
            }
            try db.create(table: "draft") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("accountID", .text).notNull()
                t.column("payload", .blob).notNull()
                t.column("note", .text)
                t.column("updatedAt", .datetime).notNull()
            }
        }
        m.registerMigration("v5-server-drafts") { db in
            try db.alter(table: "draft") { t in
                t.add(column: "serverFolder", .text)
                t.add(column: "serverUID", .integer)
            }
        }
    }

    /// Records where the newest server copy of a draft is.
    public func setDraftServerCopy(id: Int64, folder: String?, uid: Int64?) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE draft SET serverFolder = ?, serverUID = ? WHERE id = ?", arguments: [folder, uid, id])
        }
    }

    // MARK: Drafts

    /// Inserts a new draft, or updates only the content of an existing one. The server-copy
    /// columns and the note are kept: autosave must not forget where the server copy is.
    @discardableResult
    public func saveDraft(_ draft: DraftRecord) throws -> DraftRecord {
        try dbQueue.write { db in
            if let id = draft.id, var existing = try DraftRecord.fetchOne(db, key: id) {
                existing.payload = draft.payload
                existing.updatedAt = Date()
                try existing.update(db)
                return existing
            }
            // Saving an existing draft whose row is gone (it was sent or discarded meanwhile)
            // must not bring it back.
            if draft.id != nil { return draft }
            var d = draft
            d.updatedAt = Date()
            try d.insert(db)
            return d
        }
    }

    /// Moves a draft to another account (its From changed). The old account's server copy is no
    /// longer this draft's: the caller queues its removal first.
    public func setDraftAccount(id: Int64, accountID: String) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE draft SET accountID = ?, serverFolder = NULL, serverUID = NULL WHERE id = ?", arguments: [accountID, id])
        }
    }

    /// The local draft that owns a given server copy, if any.
    public func draft(accountID: String, serverFolder: String, serverUID: Int64) throws -> DraftRecord? {
        try dbQueue.read { db in
            try DraftRecord.filter(Column("accountID") == accountID && Column("serverFolder") == serverFolder
                                   && Column("serverUID") == serverUID).fetchOne(db)
        }
    }

    public func draft(id: Int64) throws -> DraftRecord? {
        try dbQueue.read { db in try DraftRecord.fetchOne(db, key: id) }
    }

    public func drafts(accountID: String) throws -> [DraftRecord] {
        try dbQueue.read { db in
            try DraftRecord.filter(Column("accountID") == accountID).order(Column("updatedAt").desc).fetchAll(db)
        }
    }

    public func deleteDraft(id: Int64) throws {
        _ = try dbQueue.write { db in try DraftRecord.deleteOne(db, key: id) }
    }

    // MARK: Outgoing queue

    /// Moves a draft into the outgoing queue in one transaction (the draft disappears).
    public func queueOutgoing(accountID: String, payload: Data, notBefore: Date, replacingDraft draftID: Int64?) throws -> OutgoingRecord {
        try dbQueue.write { db in
            if let draftID { _ = try DraftRecord.deleteOne(db, key: draftID) }
            var record = OutgoingRecord(accountID: accountID, payload: payload, notBefore: notBefore)
            try record.insert(db)
            return record
        }
    }

    /// Takes a queued message back out (Undo Send), only if no sender has claimed it yet.
    public func cancelOutgoing(id: Int64) throws -> OutgoingRecord? {
        try dbQueue.write { db in
            guard let record = try OutgoingRecord.fetchOne(db, key: id), record.state == .queued else { return nil }
            _ = try record.delete(db)
            return record
        }
    }

    public func outgoing(accountID: String) throws -> [OutgoingRecord] {
        try dbQueue.read { db in
            try OutgoingRecord.filter(Column("accountID") == accountID).order(Column("id")).fetchAll(db)
        }
    }

    /// Atomically claims every due queued message for sending. A message is only ever claimed
    /// once, so concurrent flushes cannot send it twice.
    public func claimDueOutgoing(accountID: String, now: Date = Date()) throws -> [OutgoingRecord] {
        try dbQueue.write { db in
            let due = try OutgoingRecord
                .filter(Column("accountID") == accountID && Column("state") == OutgoingRecord.State.queued.rawValue && Column("notBefore") <= now)
                .order(Column("id"))
                .fetchAll(db)
            for var record in due {
                record.state = .sending
                try record.update(db)
            }
            return due.map { var r = $0; r.state = .sending; return r }
        }
    }

    /// Messages left in `sending` by a previous run that died mid-send.
    public func interruptedOutgoing(accountID: String) throws -> [OutgoingRecord] {
        try dbQueue.read { db in
            try OutgoingRecord
                .filter(Column("accountID") == accountID && Column("state") == OutgoingRecord.State.sending.rawValue)
                .fetchAll(db)
        }
    }

    public func completeOutgoing(id: Int64) throws {
        _ = try dbQueue.write { db in try OutgoingRecord.deleteOne(db, key: id) }
    }

    /// Puts a claimed message back in the queue for a later attempt.
    public func requeueOutgoing(id: Int64, error: String, notBefore: Date) throws {
        try dbQueue.write { db in
            try db.execute(sql: """
                UPDATE outgoing SET state = 'queued', attempts = attempts + 1, lastError = ?, notBefore = ? WHERE id = ?
                """, arguments: [error, notBefore, id])
        }
    }

    /// Gives up on a message: it becomes a draft again, with `note` saying what happened.
    @discardableResult
    public func returnOutgoingToDrafts(id: Int64, note: String) throws -> DraftRecord? {
        try dbQueue.write { db in
            guard let record = try OutgoingRecord.fetchOne(db, key: id) else { return nil }
            _ = try record.delete(db)
            var draft = DraftRecord(accountID: record.accountID, payload: record.payload, note: note)
            try draft.insert(db)
            return draft
        }
    }
}
