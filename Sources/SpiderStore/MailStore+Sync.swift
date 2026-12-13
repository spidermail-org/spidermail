import Foundation
import GRDB

/// A server folder and its sync checkpoint.
public struct StoredFolder: Codable, Equatable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "folder"

    public var id: Int64?
    public var accountID: String
    public var name: String
    /// inbox, sent, drafts, trash, junk, archive, flagged, all, or nil for a user folder.
    public var role: String?
    public var selectable: Bool
    public var uidValidity: Int64?
    public var uidNext: Int64?
    public var highestModSeq: Int64?
    public var messageCount: Int64
    public var lastSyncedAt: Date?
    /// The lowest UID of the unbroken run of mail held from the newest down: older mail is
    /// loaded from below it. 1 = everything is held. nil = synced before this was recorded.
    /// (Server search stores single older messages too, so the lowest stored UID is not it.)
    public var windowLow: Int64?

    public init(
        id: Int64? = nil, accountID: String, name: String, role: String?, selectable: Bool = true,
        uidValidity: Int64? = nil, uidNext: Int64? = nil, highestModSeq: Int64? = nil,
        messageCount: Int64 = 0, lastSyncedAt: Date? = nil, windowLow: Int64? = nil
    ) {
        self.windowLow = windowLow
        self.id = id
        self.accountID = accountID
        self.name = name
        self.role = role
        self.selectable = selectable
        self.uidValidity = uidValidity
        self.uidNext = uidNext
        self.highestModSeq = highestModSeq
        self.messageCount = messageCount
        self.lastSyncedAt = lastSyncedAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

/// A downloaded message body. `raw` is the original RFC 822 source; `html` has already been
/// through the privacy pipeline. Everything is inside the encrypted database.
public struct StoredBody: Codable, Equatable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "message_body"

    public var messageRowID: Int64
    public var raw: Data
    public var text: String?
    public var html: String?
    public var trackersRemoved: Int64
    public var remoteBlocked: Int64
    public var attachmentNames: String
    public var fetchedAt: Date
    /// Plain text used for full-text search (v9): the text part, or the visible text of the HTML.
    public var searchText: String = ""

    public init(
        messageRowID: Int64, raw: Data, text: String?, html: String?,
        trackersRemoved: Int, remoteBlocked: Int, attachmentNames: [String], fetchedAt: Date = Date(),
        searchText: String = ""
    ) {
        self.searchText = searchText
        self.messageRowID = messageRowID
        self.raw = raw
        self.text = text
        self.html = html
        self.trackersRemoved = Int64(trackersRemoved)
        self.remoteBlocked = Int64(remoteBlocked)
        self.attachmentNames = attachmentNames.joined(separator: "\n")
        self.fetchedAt = fetchedAt
    }
}

/// Flag state of one message, as reported by the server.
public struct FlagState: Equatable, Sendable {
    public var uid: Int64
    public var seen: Bool
    public var flagged: Bool
    public var answered: Bool

    public init(uid: Int64, seen: Bool, flagged: Bool, answered: Bool) {
        self.uid = uid
        self.seen = seen
        self.flagged = flagged
        self.answered = answered
    }
}

extension MailStore {
    static func registerSyncMigration(_ m: inout DatabaseMigrator) {
        m.registerMigration("v2-sync") { db in
            try db.create(table: "folder") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("accountID", .text).notNull()
                t.column("name", .text).notNull()
                t.column("role", .text)
                t.column("selectable", .boolean).notNull().defaults(to: true)
                t.column("uidValidity", .integer)
                t.column("uidNext", .integer)
                t.column("highestModSeq", .integer)
                t.column("messageCount", .integer).notNull().defaults(to: 0)
                t.column("lastSyncedAt", .datetime)
                t.uniqueKey(["accountID", "name"])
            }
            try db.alter(table: "message") { t in
                t.add(column: "seen", .boolean).notNull().defaults(to: false)
                t.add(column: "flagged", .boolean).notNull().defaults(to: false)
                t.add(column: "answered", .boolean).notNull().defaults(to: false)
                t.add(column: "size", .integer)
                t.add(column: "inReplyTo", .text)
                t.add(column: "listUnsubscribe", .text)
            }
            try db.create(index: "message_folder_date", on: "message", columns: ["accountID", "mailbox", "date"])
            try db.create(table: "message_body") { t in
                t.primaryKey("messageRowID", .integer).references("message", onDelete: .cascade)
                t.column("raw", .blob).notNull()
                t.column("text", .text)
                t.column("html", .text)
                t.column("trackersRemoved", .integer).notNull()
                t.column("remoteBlocked", .integer).notNull()
                t.column("attachmentNames", .text).notNull()
                t.column("fetchedAt", .datetime).notNull()
            }
        }
    }

    // MARK: Folders

    /// Inserts new folders and updates role/selectable of known ones, keeping their sync checkpoints.
    public func upsertFolders(_ folders: [StoredFolder]) throws {
        try dbQueue.write { db in
            for folder in folders {
                if var existing = try StoredFolder
                    .filter(Column("accountID") == folder.accountID && Column("name") == folder.name)
                    .fetchOne(db) {
                    existing.role = folder.role
                    existing.selectable = folder.selectable
                    try existing.update(db)
                } else {
                    try folder.insert(db)
                }
            }
        }
    }

    /// Forgets folders the server no longer has (deleted or renamed elsewhere), with everything
    /// stored from them. Returns the removed names.
    @discardableResult
    public func removeFolders(accountID: String, notIn names: Set<String>) throws -> [String] {
        try dbQueue.write { db in
            let gone = try String.fetchAll(db, sql: "SELECT name FROM folder WHERE accountID = ?", arguments: [accountID])
                .filter { !names.contains($0) }
            for name in gone {
                _ = try StoredMessage.filter(Column("accountID") == accountID && Column("mailbox") == name).deleteAll(db)
                try db.execute(sql: "DELETE FROM folder WHERE accountID = ? AND name = ?", arguments: [accountID, name])
            }
            return gone
        }
    }

    public func folders(accountID: String) throws -> [StoredFolder] {
        try dbQueue.read { db in
            try StoredFolder.filter(Column("accountID") == accountID).order(Column("name")).fetchAll(db)
        }
    }

    public func folder(accountID: String, name: String) throws -> StoredFolder? {
        try dbQueue.read { db in
            try StoredFolder.filter(Column("accountID") == accountID && Column("name") == name).fetchOne(db)
        }
    }

    static func registerWindowMigration(_ m: inout DatabaseMigrator) {
        m.registerMigration("v20-folder-window") { db in
            try db.alter(table: "folder") { t in t.add(column: "windowLow", .integer) }
        }
    }

    public func saveFolder(_ folder: StoredFolder) throws {
        try dbQueue.write { db in try folder.update(db) }
    }

    /// Drops every local message of a folder (bodies cascade). Used when UIDVALIDITY changes.
    public func resetFolder(accountID: String, name: String) throws {
        try dbQueue.write { db in
            _ = try StoredMessage.filter(Column("accountID") == accountID && Column("mailbox") == name).deleteAll(db)
            // Queued changes name UIDs of the old numbering: sending them now would flag, move or
            // permanently delete different messages.
            try db.execute(sql: "DELETE FROM pending_change WHERE accountID = ? AND mailbox = ?", arguments: [accountID, name])
            try db.execute(sql: "UPDATE draft SET serverFolder = NULL, serverUID = NULL WHERE accountID = ? AND serverFolder = ?", arguments: [accountID, name])
            try db.execute(
                sql: "UPDATE folder SET uidValidity = NULL, uidNext = NULL, highestModSeq = NULL, lastSyncedAt = NULL, windowLow = NULL WHERE accountID = ? AND name = ?",
                arguments: [accountID, name]
            )
        }
    }

    /// Records a folder's UIDVALIDITY without touching its sync checkpoints (first contact by
    /// server search, before the folder has ever been synced).
    public func setFolderUIDValidity(accountID: String, name: String, _ value: Int64) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE folder SET uidValidity = ? WHERE accountID = ? AND name = ?", arguments: [value, accountID, name])
        }
    }

    /// Forgets a folder's CONDSTORE checkpoint, so its next sync checks every flag again. Used
    /// when local flags may disagree with the server without the server having changed
    /// (a flag change that was given up and rolled back).
    public func forgetModSeq(accountID: String, name: String) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE folder SET highestModSeq = NULL WHERE accountID = ? AND name = ?",
                           arguments: [accountID, name])
        }
    }

    // MARK: Messages

    public func uids(accountID: String, mailbox: String) throws -> Set<Int64> {
        try dbQueue.read { db in
            Set(try Int64.fetchAll(db, sql: "SELECT uid FROM message WHERE accountID = ? AND mailbox = ?",
                                   arguments: [accountID, mailbox]))
        }
    }

    public func messages(accountID: String, mailbox: String, limit: Int = 200) throws -> [StoredMessage] {
        try dbQueue.read { db in
            try StoredMessage
                .filter(Column("accountID") == accountID && Column("mailbox") == mailbox && Column("hiddenByChange") == nil)
                .order(Column("date").desc, Column("uid").desc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    public func message(accountID: String, mailbox: String, uid: Int64) throws -> StoredMessage? {
        try dbQueue.read { db in
            try StoredMessage
                .filter(Column("accountID") == accountID && Column("mailbox") == mailbox && Column("uid") == uid)
                .fetchOne(db)
        }
    }

    public func unreadCount(accountID: String, mailbox: String) throws -> Int {
        try dbQueue.read { db in
            try StoredMessage
                .filter(Column("accountID") == accountID && Column("mailbox") == mailbox && Column("seen") == false
                        && Column("hiddenByChange") == nil)
                .fetchCount(db)
        }
    }

    /// Applies server flag state; returns how many local rows changed.
    @discardableResult
    public func applyFlags(accountID: String, mailbox: String, _ states: [FlagState]) throws -> Int {
        try dbQueue.write { db in
            var changed = 0
            for s in states {
                try db.execute(
                    sql: """
                        UPDATE message SET seen = ?, flagged = ?, answered = ?
                        WHERE accountID = ? AND mailbox = ? AND uid = ?
                          AND (seen != ? OR flagged != ? OR answered != ?)
                        """,
                    arguments: [s.seen, s.flagged, s.answered, accountID, mailbox, s.uid, s.seen, s.flagged, s.answered]
                )
                changed += db.changesCount
            }
            return changed
        }
    }

    @discardableResult
    public func deleteMessages(accountID: String, mailbox: String, uids: some Collection<Int64>) throws -> Int {
        guard !uids.isEmpty else { return 0 }
        return try dbQueue.write { db in
            // In chunks: one bound variable per UID, and SQLite caps the number of variables.
            var deleted = 0
            let all = Array(uids)
            for start in stride(from: 0, to: all.count, by: 5000) {
                let chunk = all[start..<min(start + 5000, all.count)]
                deleted += try StoredMessage
                    .filter(Column("accountID") == accountID && Column("mailbox") == mailbox && chunk.contains(Column("uid")))
                    .deleteAll(db)
            }
            return deleted
        }
    }

    /// The list preview text; also feeds full-text search through the synchronized FTS table.
    public func setSnippet(messageRowID: Int64, _ snippet: String) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE message SET snippet = ? WHERE id = ?", arguments: [snippet, messageRowID])
        }
    }

    // MARK: Bodies

    public func saveBody(_ body: StoredBody) throws {
        try dbQueue.write { db in
            try body.upsert(db)
            // The downloaded body is the final word (and fills in mail synced before v11).
            try db.execute(sql: "UPDATE message SET hasAttachment = ? WHERE id = ?",
                           arguments: [!body.attachmentNames.isEmpty, body.messageRowID])
        }
    }

    public func body(messageRowID: Int64) throws -> StoredBody? {
        try dbQueue.read { db in try StoredBody.fetchOne(db, key: messageRowID) }
    }
}
