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

    /// Tabs that have any mail in the given folders (Social and Forums show only when used).
    public func categoriesPresent(inFolders folders: [(accountID: String, mailbox: String)]) throws -> Set<MailCategory> {
        guard !folders.isEmpty else { return [] }
        return try dbQueue.read { db in
            var found = Set<MailCategory>()
            // One index probe per folder and tab (`message_category`), not a scan of the folder.
            for f in folders {
                for c in MailCategory.allCases where !found.contains(c) {
                    let hit = try Bool.fetchOne(db, sql: """
                        SELECT EXISTS(SELECT 1 FROM message WHERE accountID = ? AND mailbox = ? AND category = ? AND hiddenByChange IS NULL)
                        """, arguments: [f.accountID, f.mailbox, c.rawValue]) ?? false
                    if hit { found.insert(c) }
                }
            }
            return found
        }
    }

    /// Sets the tabs the mail server reports for the messages of one folder in a UID range:
    /// UIDs listed under a tab get it, every other message in the range is Primary. Senders you
    /// moved yourself (`sender_category`) keep your choice. Returns how many rows changed.
    @discardableResult
    public func applyServerCategories(accountID: String, mailbox: String, uids: ClosedRange<Int64>,
                                      _ byCategory: [MailCategory: Set<Int64>]) throws -> Int {
        var target: [Int64: MailCategory] = [:]
        // Fixed order, ending with Primary: a UID the server lists under Primary and another tab
        // is Primary (that is where Gmail shows it), and any other overlap resolves the same way
        // every time.
        for c in MailCategory.allCases.reversed() { for uid in byCategory[c] ?? [] { target[uid] = c } }
        return try dbQueue.write { db in
            let corrected = Set(try String.fetchAll(db, sql: "SELECT address FROM sender_category"))
            var changed = 0
            for row in try Row.fetchAll(db, sql: """
                SELECT id, uid, category, lower(fromAddress) AS sender FROM message
                WHERE accountID = ? AND mailbox = ? AND uid BETWEEN ? AND ?
                """, arguments: [accountID, mailbox, uids.lowerBound, uids.upperBound]) {
                let wanted = target[row["uid"]] ?? .primary
                guard wanted.rawValue != (row["category"] as String), !corrected.contains(row["sender"]) else { continue }
                try db.execute(sql: "UPDATE message SET category = ? WHERE id = ?", arguments: [wanted.rawValue, row["id"] as Int64])
                changed += 1
            }
            return changed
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
