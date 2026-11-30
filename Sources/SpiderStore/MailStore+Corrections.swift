import Foundation
import GRDB

extension MailStore {
    static func registerCorrectionsMigration(_ m: inout DatabaseMigrator) {
        m.registerMigration("v9-body-search-corrections") { db in
            // Full-text search over downloaded bodies.
            try db.alter(table: "message_body") { t in
                t.add(column: "searchText", .text).notNull().defaults(to: "")
            }
            for row in try Row.fetchAll(db, sql: "SELECT messageRowID, text, html FROM message_body") {
                let text: String? = row["text"]
                let html: String? = row["html"]
                let search = text ?? html.map(Self.roughPlainText) ?? ""
                try db.execute(sql: "UPDATE message_body SET searchText = ? WHERE messageRowID = ?",
                               arguments: [search, row["messageRowID"] as Int64])
            }
            try db.create(virtualTable: "body_ft", using: FTS5()) { t in
                t.synchronize(withTable: "message_body")
                t.tokenizer = .unicode61()
                t.column("searchText")
            }
            // Your corrections to the inbox tabs, per sender address.
            try db.create(table: "sender_category") { t in
                t.primaryKey("address", .text)
                t.column("category", .text).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            // "No reply needed": a conversation leaves To Reply until a newer message arrives.
            try db.create(table: "reply_dismissal") { t in
                t.column("accountID", .text).notNull()
                t.column("threadID", .text).notNull()
                t.column("lastMessageRowID", .integer).notNull()
                t.primaryKey(["accountID", "threadID"])
            }
        }
    }

    /// Tag-stripping for the one-time backfill of HTML-only bodies (new bodies get proper text).
    static func roughPlainText(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: Sender corrections

    /// Puts a sender's mail in a tab from now on, and re-sorts what is already here.
    public func setSenderCategory(_ address: String, _ category: MailCategory) throws {
        let key = address.lowercased()
        try dbQueue.write { db in
            try db.execute(sql: """
                INSERT INTO sender_category (address, category, updatedAt) VALUES (?, ?, ?)
                ON CONFLICT(address) DO UPDATE SET category = excluded.category, updatedAt = excluded.updatedAt
                """, arguments: [key, category.rawValue, Date()])
            try db.execute(sql: "UPDATE message SET category = ? WHERE lower(fromAddress) = ?", arguments: [category.rawValue, key])
        }
    }

    public func senderCategory(_ address: String) throws -> MailCategory? {
        try dbQueue.read { db in
            try String.fetchOne(db, sql: "SELECT category FROM sender_category WHERE address = ?", arguments: [address.lowercased()])
                .flatMap(MailCategory.init(rawValue:))
        }
    }

    // MARK: To Reply dismissals

    /// Takes a conversation out of To Reply until a message newer than `lastMessageRowID` arrives.
    public func dismissReply(accountID: String, threadID: String, lastMessageRowID: Int64) throws {
        try dbQueue.write { db in
            try db.execute(sql: """
                INSERT INTO reply_dismissal (accountID, threadID, lastMessageRowID) VALUES (?, ?, ?)
                ON CONFLICT(accountID, threadID) DO UPDATE SET lastMessageRowID = excluded.lastMessageRowID
                """, arguments: [accountID, threadID, lastMessageRowID])
        }
    }

    func isReplyDismissed(accountID: String, threadID: String, lastMessageRowID: Int64) throws -> Bool {
        try dbQueue.read { db in
            try Int64.fetchOne(db, sql: "SELECT lastMessageRowID FROM reply_dismissal WHERE accountID = ? AND threadID = ?",
                               arguments: [accountID, threadID]) == lastMessageRowID
        }
    }
}
