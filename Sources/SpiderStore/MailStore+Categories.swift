import Foundation
import GRDB

extension MailStore {
    static func registerCategoryMigration(_ m: inout DatabaseMigrator) {
        m.registerMigration("v8-categories") { db in
            try db.alter(table: "message") { t in
                t.add(column: "category", .text).notNull().defaults(to: MailCategory.primary.rawValue)
            }
            try db.create(index: "message_category", on: "message", columns: ["accountID", "mailbox", "category"])
            // Existing mail, from what is stored (the List-Id/Precedence/Auto-Submitted headers
            // are only fetched for new mail).
            for row in try Row.fetchAll(db, sql: "SELECT id, fromAddress, subject, listUnsubscribe FROM message") {
                let category = MailClassifier.classify(.init(
                    fromAddress: row["fromAddress"], subject: row["subject"],
                    listUnsubscribe: (row["listUnsubscribe"] as String?) != nil))
                try db.execute(sql: "UPDATE message SET category = ? WHERE id = ?", arguments: [category.rawValue, row["id"] as Int64])
            }
        }
    }

    /// Unread conversations per tab, over the given folders.
    public func unreadConversationsByCategory(inFolders folders: [(accountID: String, mailbox: String)]) throws -> [MailCategory: Int] {
        guard !folders.isEmpty else { return [:] }
        let clause = folders.map { _ in "(accountID = ? AND mailbox = ?)" }.joined(separator: " OR ")
        var arguments = StatementArguments()
        for f in folders { _ = arguments.append(contentsOf: [f.accountID, f.mailbox]) }
        return try dbQueue.read { db in
            var counts: [MailCategory: Int] = [:]
            for row in try Row.fetchAll(db, sql: """
                SELECT category, COUNT(DISTINCT accountID || '|' || COALESCE(threadID, id)) AS n FROM message
                WHERE (\(clause)) AND seen = 0 AND hiddenByChange IS NULL GROUP BY category
                """, arguments: arguments) {
                if let c = MailCategory(rawValue: row["category"]) { counts[c] = row["n"] }
            }
            return counts
        }
    }

    /// Conversations waiting on you: the newest message overall (Sent included) is from someone
    /// else, the conversation is Primary, recent, and that message asks something.
    public func toReplyConversations(inFolders folders: [(accountID: String, mailbox: String)], myAddresses: [String],
                                     since: Date = Date().addingTimeInterval(-14 * 86_400)) throws -> [Conversation] {
        let mine = Set(myAddresses.map { $0.lowercased() })
        var ignored: [String: Set<String>] = [:]
        return try conversations(inFolders: folders, category: .primary).filter { c in
            guard let date = c.latest.date, date >= since, let thread = c.latest.threadID else { return false }
            let account = c.latest.accountID
            if ignored[account] == nil { ignored[account] = try replyStateIgnoredFolders(accountID: account) }
            guard let last = try threadMessagesForReplyState(accountID: account, threadID: thread, ignoring: ignored[account]).last,
                  !mine.contains(last.fromAddress.lowercased()) else { return false }
            if let lastID = last.id, try isReplyDismissed(accountID: last.accountID, threadID: thread, lastMessageRowID: lastID) {
                return false
            }
            return MailClassifier.asksSomething(subject: last.subject, newText: last.snippet)
        }
    }
}
