import Foundation
import GRDB

/// Finding the mail a question is about, on this Mac, before anything is shown to an AI.
extension MailStore {
    /// Words that say nothing about which mail is meant.
    static let questionStopWords: Set<String> = [
        "a", "an", "the", "is", "are", "was", "were", "be", "been", "am", "do", "does", "did", "have", "has", "had", "i", "me", "my", "mine",
        "we", "our", "us", "you", "your", "it", "its", "this", "that", "these", "those", "of", "in", "on", "at", "to", "for", "with", "from",
        "by", "about", "and", "or", "but", "not", "no", "what", "when", "where", "who", "whom", "which", "why", "how", "much", "many",
        "can", "could", "should", "would", "will", "shall", "may", "there", "any", "some", "all", "get", "got", "tell", "show", "find",
        "email", "emails", "mail", "message", "messages", "say", "said", "says", "sent", "send", "please", "last", "latest", "recent",
    ]

    /// The search words in a question ("When is dinner with Sam?" -> dinner, sam).
    public static func keywords(in question: String) -> [String] {
        var seen = Set<String>()
        return question.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 && !questionStopWords.contains($0) && seen.insert($0).inserted }
    }

    /// The messages most likely to answer `question`: any of its keywords in subject, sender,
    /// preview or downloaded text, best matches first (subject and sender count more than body
    /// text; newer mail wins ties). Hidden (archived-pending) rows are left out.
    public func relevantMessages(for question: String, accountIDs: [String], limit: Int = 10) throws -> [StoredMessage] {
        let words = Self.keywords(in: question)
        guard !words.isEmpty, !accountIDs.isEmpty, let pattern = FTS5Pattern(matchingAnyTokenIn: words.joined(separator: " ")) else { return [] }
        return try dbQueue.read { db in
            var score: [Int64: Double] = [:]
            // bm25 is negative; more negative = better. Header matches are weighted up.
            for row in try Row.fetchAll(db, sql: "SELECT rowid, bm25(message_ft) AS r FROM message_ft WHERE message_ft MATCH ? ORDER BY r LIMIT 200", arguments: [pattern]) {
                score[row["rowid"], default: 0] += -(row["r"] as Double) * 2
            }
            for row in try Row.fetchAll(db, sql: "SELECT rowid, bm25(body_ft) AS r FROM body_ft WHERE body_ft MATCH ? ORDER BY r LIMIT 200", arguments: [pattern]) {
                score[row["rowid"], default: 0] += -(row["r"] as Double)
            }
            guard !score.isEmpty else { return [] }
            let ids = Array(score.keys)
            let marks = databaseQuestionMarks(count: ids.count), accounts = databaseQuestionMarks(count: accountIDs.count)
            let messages = try StoredMessage.fetchAll(db, sql: """
                SELECT * FROM message WHERE id IN (\(marks)) AND accountID IN (\(accounts)) AND hiddenByChange IS NULL
                """, arguments: StatementArguments(ids) + StatementArguments(accountIDs))
            // The same mail in Inbox and All Mail counts once (keep the better-scored copy).
            var best: [String: StoredMessage] = [:]
            for m in messages {
                let key = m.accountID + "\u{1F}" + (m.messageID ?? "row-\(m.id ?? 0)")
                if let other = best[key], score[other.id ?? 0, default: 0] >= score[m.id ?? 0, default: 0] { continue }
                best[key] = m
            }
            return best.values.sorted { a, b in
                let (sa, sb) = (score[a.id ?? 0, default: 0], score[b.id ?? 0, default: 0])
                if abs(sa - sb) > 0.000_001 { return sa > sb }
                return (a.date ?? .distantPast) > (b.date ?? .distantPast)
            }.prefix(limit).map { $0 }
        }
    }
}

func databaseQuestionMarks(count: Int) -> String { Array(repeating: "?", count: count).joined(separator: ",") }
