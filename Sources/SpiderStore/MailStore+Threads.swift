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
            try Self.assignThreadsByScan(db, rowIDs: rows)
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

    /// The v7 migration's own threading, kept as it was when v7 shipped (it reads every message of
    /// the account per link). Used only by that migration: at v7 the `message_ref` table of v17
    /// does not exist yet, and a migration must keep doing what it did.
    static func assignThreadsByScan(_ db: Database, rowIDs: [Int64]) throws {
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

    /// `message_ref`: one row per Message-ID a message names in In-Reply-To or References. Threading
    /// asks "who else names this ID?" several times per message; without this table every such
    /// question read the whole account (syncing 10,000 messages took over 100 s, and four times
    /// that for twice as many). Rows go when their message is deleted.
    static func registerThreadIndexMigration(_ m: inout DatabaseMigrator) {
        m.registerMigration("v17-message-refs") { db in
            try db.create(table: "message_ref") { t in
                t.column("messageRowID", .integer).notNull().references("message", onDelete: .cascade)
                t.column("accountID", .text).notNull()
                t.column("ref", .text).notNull()
                t.primaryKey(["messageRowID", "ref"])
            }
            try db.create(index: "message_ref_lookup", on: "message_ref", columns: ["accountID", "ref"])
            // Unread counts run for every folder after every sync; this keeps them from reading the folder.
            try db.execute(sql: "CREATE INDEX message_unread ON message(accountID, mailbox) WHERE seen = 0 AND hiddenByChange IS NULL")
            try rebuildMessageRefs(db)
        }
    }

    /// Fills `message_ref` from the headers of every stored message (the upgrade of an existing mailbox).
    static func rebuildMessageRefs(_ db: Database) throws {
        try db.execute(sql: "DELETE FROM message_ref")
        let rows = try Row.fetchCursor(db, sql: "SELECT id, accountID, inReplyTo, \"references\" FROM message")
        var pending: [(Int64, String, String)] = []
        while let row = try rows.next() {
            for ref in Set(messageIDs(in: row["inReplyTo"]) + messageIDs(in: row["references"])) {
                pending.append((row["id"], row["accountID"], ref))
            }
        }
        let insert = try db.makeStatement(sql: "INSERT OR IGNORE INTO message_ref (messageRowID, accountID, ref) VALUES (?, ?, ?)")
        for (id, account, ref) in pending { try insert.execute(arguments: [id, account, ref]) }
    }

    /// Puts each message in a conversation by Message-ID links (In-Reply-To and References),
    /// in either direction, across folders. Two conversations a message links are merged.
    /// Never by subject: unrelated mails with the same subject stay apart. IDs are matched whole,
    /// through `message_ref` and the Message-ID index (never LIKE: "_" is a wildcard there).
    static func assignThreads(_ db: Database, rowIDs: [Int64]) throws {
        // INDEXED BY: left alone, SQLite picks the (accountID, threadID) index for "threadID IS NOT
        // NULL" and reads every message of the account, which is the slowness this was meant to remove.
        // Threads that hold `id`: as a message's own ID (the parent itself, or a copy in another
        // folder), or as something another message names (a sibling, or a reply that came first).
        let lookup = try db.makeStatement(sql: """
            SELECT threadID FROM message INDEXED BY message_messageid
            WHERE accountID = :a AND messageID = :k AND id != :self AND threadID IS NOT NULL
            UNION
            SELECT m.threadID FROM message_ref r JOIN message m ON m.id = r.messageRowID
            WHERE r.accountID = :a AND r.ref = :k AND m.id != :self AND m.threadID IS NOT NULL
            """)
        let clearRefs = try db.makeStatement(sql: "DELETE FROM message_ref WHERE messageRowID = ?")
        let addRef = try db.makeStatement(sql: "INSERT OR IGNORE INTO message_ref (messageRowID, accountID, ref) VALUES (?, ?, ?)")
        for rowID in rowIDs {
            guard let row = try Row.fetchOne(db, sql: "SELECT accountID, messageID, inReplyTo, \"references\" FROM message WHERE id = ?",
                                             arguments: [rowID]) else { continue }
            let account: String = row["accountID"]
            let messageID: String? = row["messageID"]
            let parents = Set(messageIDs(in: row["inReplyTo"]) + messageIDs(in: row["references"]))
            // Headers can change on a re-sync: the index always holds what the row says now.
            try clearRefs.execute(arguments: [rowID])
            for parent in parents { try addRef.execute(arguments: [rowID, account, parent]) }
            var found = Set<String>()
            for key in parents.union(messageID.map { [$0] } ?? []) {
                found.formUnion(try String.fetchAll(lookup, arguments: ["a": account, "k": key, "self": rowID]))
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
    ///
    /// Only the newest messages are read. The conversations at the top of the list are the ones
    /// whose latest message is newest, so the first `limit` different conversations met while
    /// walking each folder from its newest message down are exactly the list; nothing older can
    /// belong above them. Each folder is walked along its date index, so the cost depends on
    /// `limit`, not on how much mail the folder holds.
    public func conversations(inFolders folders: [(accountID: String, mailbox: String)], category: MailCategory? = nil,
                              limit: Int = 500) throws -> [Conversation] {
        guard !folders.isEmpty, limit > 0 else { return [] }
        let scope = "(" + folders.map { _ in "(accountID = ? AND mailbox = ?)" }.joined(separator: " OR ") + ")"
            + (category == nil ? "" : " AND category = ?")
        var scopeArguments = StatementArguments()
        for f in folders { _ = scopeArguments.append(contentsOf: [f.accountID, f.mailbox]) }
        if let category { _ = scopeArguments.append(contentsOf: [category.rawValue]) }

        return try dbQueue.read { db in
            let newest = try db.makeStatement(sql: """
                SELECT * FROM message INDEXED BY message_folder_date WHERE accountID = ? AND mailbox = ? AND hiddenByChange IS NULL
                \(category == nil ? "" : "AND category = ?")
                ORDER BY date DESC LIMIT ?
                """)
            func key(_ m: StoredMessage) -> String { m.accountID + "\u{1F}" + (m.threadID ?? "row:\(m.id ?? 0)") }
            func newerFirst(_ a: StoredMessage, _ b: StoredMessage) -> Bool {
                let x = a.date ?? .distantPast, y = b.date ?? .distantPast
                return x != y ? x > y : a.uid > b.uid
            }
            var window = max(limit * 2, 200)
            var heads: [StoredMessage] = []
            while true {
                var rows: [StoredMessage] = []
                // Anything at or below this date may have siblings we did not read: not decided yet.
                var undecided: Date?
                for f in folders {
                    var arguments: StatementArguments = [f.accountID, f.mailbox]
                    if let category { _ = arguments.append(contentsOf: [category.rawValue]) }
                    _ = arguments.append(contentsOf: [window])
                    let part = try StoredMessage.fetchAll(newest, arguments: arguments)
                    if part.count == window {  // the folder has more, older than these
                        let oldest = part.last?.date ?? .distantPast
                        undecided = max(undecided ?? .distantPast, oldest)
                    }
                    rows += part
                }
                rows.sort(by: newerFirst)
                var seen = Set<String>()
                heads = rows.filter { seen.insert(key($0)).inserted }
                guard let cutoff = undecided else { break }  // every folder was read to its end
                let settled = heads.prefix { ($0.date ?? .distantPast) > cutoff }.count
                if settled >= limit { break }
                window *= 4
            }
            heads = Array(heads.prefix(limit))

            // The indexes are named on purpose: given the choice, SQLite reads a whole folder for each
            // conversation here (27 s for a 100,000-message mailbox, measured).
            // Totals per conversation: its size across all folders (a message filed in two folders
            // counts once), and whether anything in the folders shown is unread or flagged.
            let size = try db.makeStatement(sql: """
                SELECT COUNT(DISTINCT COALESCE(messageID, id)) FROM message INDEXED BY message_thread
                WHERE accountID = ? AND threadID = ? AND hiddenByChange IS NULL
                """)
            let state = try db.makeStatement(sql: """
                SELECT COALESCE(MAX(CASE WHEN seen = 0 THEN 1 ELSE 0 END), 0) AS anyUnread, COALESCE(MAX(flagged), 0) AS anyFlagged
                FROM message INDEXED BY message_thread WHERE accountID = ? AND threadID = ? AND hiddenByChange IS NULL AND \(scope)
                """)
            return try heads.map { head in
                guard let thread = head.threadID else {
                    return Conversation(latest: head, count: 1, hasUnread: !head.seen, isFlagged: head.flagged)
                }
                let count = try Int.fetchOne(size, arguments: [head.accountID, thread]) ?? 1
                var arguments: StatementArguments = [head.accountID, thread]
                _ = arguments.append(contentsOf: scopeArguments)
                let row = try Row.fetchOne(state, arguments: arguments)
                return Conversation(latest: head, count: count, hasUnread: row?["anyUnread"] ?? !head.seen, isFlagged: row?["anyFlagged"] ?? head.flagged)
            }
        }
    }

    /// The list computed the plain way: rank every message of the folders. Exact and simple, but
    /// its cost grows with the folder (half a second for 100,000 messages). Kept as the reference
    /// that `conversations` is tested against.
    func conversationsByFullScan(inFolders folders: [(accountID: String, mailbox: String)], category: MailCategory? = nil,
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
    public func threadMessagesForReplyState(accountID: String, threadID: String, ignoring: Set<String>? = nil) throws -> [StoredMessage] {
        let ignored = try ignoring ?? replyStateIgnoredFolders(accountID: accountID)
        return try threadMessages(accountID: accountID, threadID: threadID).filter { !ignored.contains($0.mailbox) }
    }

    /// Drafts, Trash and Junk of an account. Callers that check many conversations fetch this once.
    public func replyStateIgnoredFolders(accountID: String) throws -> Set<String> {
        Set(try folders(accountID: accountID).filter { ["drafts", "trash", "junk"].contains($0.role ?? "") }.map(\.name))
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
