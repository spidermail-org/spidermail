import Foundation
import GRDB

/// A conversation as the message list shows it: its newest message in the folder being viewed,
/// plus totals over the whole conversation (all folders, duplicates counted once).
public struct Conversation: Equatable, Sendable {
    public var latest: StoredMessage
    public var count: Int
    public var hasUnread: Bool
    public var isFlagged: Bool
}

extension MailStore {
    static func registerThreadMigration(_ m: inout DatabaseMigrator) {
        m.registerMigration("v7-threads") { db in
            try db.alter(table: "message") { t in
                t.add(column: "references", .text)
                t.add(column: "threadID", .text)
            }
            try db.create(index: "message_thread", on: "message", columns: ["accountID", "threadID"])
            try db.create(index: "message_messageid", on: "message", columns: ["accountID", "messageID"])
            // Thread what is already stored, oldest first.
            let rows = try Int64.fetchAll(db, sql: "SELECT id FROM message ORDER BY date, id")
            try Self.assignThreads(db, rowIDs: rows)
        }
    }

    /// Message-IDs ("<…>") in a header value such as References or In-Reply-To.
    static func messageIDs(in value: String?) -> [String] {
        guard let value else { return [] }
        var ids: [String] = []
        var current: String?
        for ch in value {
            if ch == "<" { current = "<" } else if ch == ">", var c = current { c.append(">"); ids.append(c); current = nil }
            else if current != nil, !ch.isWhitespace { current!.append(ch) }
        }
        return ids
    }

    /// Puts each message in a conversation by Message-ID links (In-Reply-To and References),
    /// in either direction, across folders. Two conversations a message links are merged.
    /// Never by subject: unrelated mails with the same subject stay apart. Matching uses instr(),
    /// not LIKE: "_" (common in Message-IDs) is a LIKE wildcard.
    static func assignThreads(_ db: Database, rowIDs: [Int64]) throws {
        for rowID in rowIDs {
            guard let row = try Row.fetchOne(db, sql: "SELECT accountID, messageID, inReplyTo, \"references\" FROM message WHERE id = ?",
                                             arguments: [rowID]) else { continue }
            let account: String = row["accountID"]
            let messageID: String? = row["messageID"]
            let parents = Set(messageIDs(in: row["inReplyTo"]) + messageIDs(in: row["references"]))
            var found = Set<String>()
            for parent in parents {
                // The parent itself, or siblings that reference the same parent even when the
                // parent is not stored (older than the sync window, deleted, in another folder).
                found.formUnion(try String.fetchAll(db, sql: """
                    SELECT DISTINCT threadID FROM message
                    WHERE accountID = ? AND id != ? AND threadID IS NOT NULL
                      AND (messageID = ? OR instr(inReplyTo, ?) > 0 OR instr("references", ?) > 0)
                    """, arguments: [account, rowID, parent, parent, parent]))
            }
            if let messageID {
                // Replies that arrived first, and copies of the same message in other folders.
                found.formUnion(try String.fetchAll(db, sql: """
                    SELECT DISTINCT threadID FROM message
                    WHERE accountID = ? AND id != ? AND threadID IS NOT NULL
                      AND (messageID = ? OR instr(inReplyTo, ?) > 0 OR instr("references", ?) > 0)
                    """, arguments: [account, rowID, messageID, messageID, messageID]))
            }
            let thread = found.min() ?? messageID ?? "row:\(rowID)"
            for other in found where other != thread {
                try db.execute(sql: "UPDATE message SET threadID = ? WHERE accountID = ? AND threadID = ?", arguments: [thread, account, other])
            }
            try db.execute(sql: "UPDATE message SET threadID = ? WHERE id = ?", arguments: [thread, rowID])
        }
    }

    /// Inserts/updates messages and threads the new ones, in one transaction.
    public func upsertThreaded(_ messages: [StoredMessage]) throws {
        try dbQueue.write { db in
            var rowIDs: [Int64] = []
            for message in messages {
                try message.upsert(db)
                if let id = try Int64.fetchOne(db, sql: "SELECT id FROM message WHERE accountID = ? AND mailbox = ? AND uid = ?",
                                               arguments: [message.accountID, message.mailbox, message.uid]) {
                    rowIDs.append(id)
                }
            }
            try Self.assignThreads(db, rowIDs: rowIDs)
        }
    }

    /// One row per conversation among messages in the given folders, newest first.
    public func conversations(inFolders folders: [(accountID: String, mailbox: String)], category: MailCategory? = nil,
                              limit: Int = 500) throws -> [Conversation] {
        guard !folders.isEmpty else { return [] }
        var clause = "(" + folders.map { _ in "(m.accountID = ? AND m.mailbox = ?)" }.joined(separator: " OR ") + ")"
        var arguments = StatementArguments()
        for f in folders { _ = arguments.append(contentsOf: [f.accountID, f.mailbox]) }
        if let category {
            clause += " AND m.category = ?"
            _ = arguments.append(contentsOf: [category.rawValue])
        }
        _ = arguments.append(contentsOf: [limit])
        return try dbQueue.read { db in
            try Row.fetchAll(db, sql: """
                WITH ranked AS (
                    SELECT m.*,
                           ROW_NUMBER() OVER (PARTITION BY m.accountID, m.threadID ORDER BY m.date DESC, m.uid DESC) AS rn,
                           MAX(CASE WHEN m.seen = 0 THEN 1 ELSE 0 END) OVER (PARTITION BY m.accountID, m.threadID) AS anyUnread,
                           MAX(m.flagged) OVER (PARTITION BY m.accountID, m.threadID) AS anyFlagged
                    FROM message m
                    WHERE (\(clause)) AND m.hiddenByChange IS NULL
                )
                SELECT r.*, (
                    SELECT COUNT(DISTINCT COALESCE(t.messageID, t.id)) FROM message t
                    WHERE t.accountID = r.accountID AND t.threadID = r.threadID AND t.hiddenByChange IS NULL
                ) AS threadCount
                FROM ranked r WHERE r.rn = 1
                ORDER BY r.date DESC, r.uid DESC LIMIT ?
                """, arguments: arguments).map { row in
                Conversation(latest: try StoredMessage(row: row), count: row["threadCount"],
                             hasUnread: row["anyUnread"], isFlagged: row["anyFlagged"])
            }
        }
    }

    /// Every message of a conversation, oldest first, across folders, one copy per Message-ID.
    public func threadMessages(accountID: String, threadID: String) throws -> [StoredMessage] {
        let all = try dbQueue.read { db in
            try StoredMessage
                .filter(Column("accountID") == accountID && Column("threadID") == threadID && Column("hiddenByChange") == nil)
                .order(Column("date"), Column("id"))
                .fetchAll(db)
        }
        var seen = Set<String>()
        return all.filter { m in m.messageID.map { seen.insert($0).inserted } ?? true }
    }

    /// A conversation as it counts for "who wrote last": without Drafts, Trash and Junk, so an
    /// unsent draft reply or a deleted message does not look like the latest word.
    public func threadMessagesForReplyState(accountID: String, threadID: String) throws -> [StoredMessage] {
        let ignored = Set(try folders(accountID: accountID).filter { ["drafts", "trash", "junk"].contains($0.role ?? "") }.map(\.name))
        return try threadMessages(accountID: accountID, threadID: threadID).filter { !ignored.contains($0.mailbox) }
    }

    /// The messages of a conversation in one folder (what an action on a conversation row moves).
    public func threadMessages(accountID: String, threadID: String, mailbox: String) throws -> [StoredMessage] {
        try dbQueue.read { db in
            try StoredMessage
                .filter(Column("accountID") == accountID && Column("threadID") == threadID
                        && Column("mailbox") == mailbox && Column("hiddenByChange") == nil)
                .order(Column("date"))
                .fetchAll(db)
        }
    }
}
