import Foundation
import GRDB

extension MailStore {
    /// Messages from several folders (possibly of different accounts), newest first: the
    /// unified "All Inboxes" list.
    public func messages(inFolders folders: [(accountID: String, mailbox: String)], limit: Int = 500) throws -> [StoredMessage] {
        guard !folders.isEmpty else { return [] }
        let clause = folders.map { _ in "(accountID = ? AND mailbox = ?)" }.joined(separator: " OR ")
        var arguments = StatementArguments()
        for f in folders { _ = arguments.append(contentsOf: [f.accountID, f.mailbox]) }
        _ = arguments.append(contentsOf: [limit])
        return try dbQueue.read { db in
            try StoredMessage.fetchAll(db, sql: """
                SELECT * FROM message WHERE (\(clause)) AND hiddenByChange IS NULL
                ORDER BY date DESC, uid DESC LIMIT ?
                """, arguments: arguments)
        }
    }

    /// Which of these messages have their body downloaded.
    public func downloadedBodies(among rowIDs: [Int64]) throws -> Set<Int64> {
        guard !rowIDs.isEmpty else { return [] }
        return try dbQueue.read { db in
            var found = Set<Int64>()
            // In groups: SQLite limits the number of values in one statement.
            for start in stride(from: 0, to: rowIDs.count, by: 500) {
                let group = Array(rowIDs[start..<min(start + 500, rowIDs.count)])
                let marks = Array(repeating: "?", count: group.count).joined(separator: ",")
                found.formUnion(try Int64.fetchAll(db, sql: "SELECT messageRowID FROM message_body WHERE messageRowID IN (\(marks))",
                                                   arguments: StatementArguments(group)))
            }
            return found
        }
    }

    public func messages(rowIDs: [Int64]) throws -> [StoredMessage] {
        guard !rowIDs.isEmpty else { return [] }
        return try dbQueue.read { db in
            try StoredMessage.filter(rowIDs.contains(Column("id")) && Column("hiddenByChange") == nil).fetchAll(db)
        }
    }

    /// Flagged messages in every folder of every account, newest first (the Flagged mailbox).
    public func flaggedMessages(limit: Int = 500) throws -> [StoredMessage] {
        try dbQueue.read { db in
            try StoredMessage.filter(Column("flagged") == true && Column("hiddenByChange") == nil)
                .order(Column("date").desc).limit(limit).fetchAll(db)
        }
    }

    public func flaggedCount() throws -> Int {
        try dbQueue.read { db in try StoredMessage.filter(Column("flagged") == true && Column("hiddenByChange") == nil).fetchCount(db) }
    }

    /// Removes everything stored for one account: messages and bodies, folders, queued changes,
    /// queued sends, drafts and its network ledger entries. Nothing on the server is touched.
    public func deleteAccountData(accountID: String) throws {
        try dbQueue.write { db in
            for table in ["message", "folder", "pending_change", "outgoing", "draft", "network_event", "snooze", "signature", "agent_action", "reply_dismissal"] {
                try db.execute(sql: "DELETE FROM \(table) WHERE accountID = ?", arguments: [accountID])
            }
        }
    }
}
