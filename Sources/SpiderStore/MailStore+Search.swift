import Foundation
import GRDB

/// A search as typed: free text plus Gmail-style filters.
///
///   from:elin   from:"Elin Lindqvist"   is:unread   is:read   is:flagged (is:starred)   has:attachment
///   newer_than:7d (also w, m, y: weeks, months of 30 days, years of 365)
///
/// Anything else, including an unknown `word:value`, is searched as text. Several `from:` must
/// all match, as in Gmail.
public struct SearchQuery: Equatable, Sendable {
    public var text: String = ""
    public var from: [String] = []
    /// true = is:unread, false = is:read, nil = either.
    public var unread: Bool?
    public var flagged = false
    public var hasAttachment = false
    /// newer_than: only mail from the last this many days.
    public var newerThanDays: Int?

    public init(text: String = "", from: [String] = [], unread: Bool? = nil, flagged: Bool = false, hasAttachment: Bool = false,
                newerThanDays: Int? = nil) {
        self.text = text; self.from = from; self.unread = unread; self.flagged = flagged; self.hasAttachment = hasAttachment
        self.newerThanDays = newerThanDays
    }

    public var hasFilters: Bool { !from.isEmpty || unread != nil || flagged || hasAttachment || newerThanDays != nil }

    /// "7d", "2w", "1m", "1y" as days; nil for anything else.
    static func days(_ value: String) -> Int? {
        guard let unit = value.last, let n = Int(value.dropLast()), n > 0, n < 10_000 else { return nil }
        switch unit {
        case "d": return n
        case "w": return n * 7
        case "m": return n * 30
        case "y": return n * 365
        default: return nil
        }
    }

    /// The search text with some filters taken out and one put in: what a filter button does.
    /// The typed text stays the one source of truth, so buttons and typing never disagree.
    public static func editing(_ input: String, removing: (String) -> Bool, adding: String? = nil) -> String {
        var kept = tokens(input).filter { !removing($0.lowercased()) }
        if let adding { kept.append(adding) }
        return kept.map { token -> String in
            guard token.contains(where: \.isWhitespace) else { return token }
            // Put back the quotes `tokens` removed.
            if let colon = token.firstIndex(of: ":"), !token[..<colon].contains(where: \.isWhitespace) {
                return token[...colon] + "\"" + token[token.index(after: colon)...] + "\""
            }
            return "\"" + token + "\""
        }.joined(separator: " ")
    }
    public var isEmpty: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty && !hasFilters }

    public static func parse(_ input: String) -> SearchQuery {
        var q = SearchQuery()
        var words: [String] = []
        for token in tokens(input) {
            let lower = token.lowercased()
            if lower.hasPrefix("from:"), token.count > 5 {
                q.from.append(String(token.dropFirst(5)).lowercased())
            } else if lower == "from:" {
                continue  // a sender still being typed: not a word to search for
            } else if lower == "is:unread" {
                q.unread = true
            } else if lower == "is:read" {
                q.unread = false
            } else if lower == "is:flagged" || lower == "is:starred" {
                q.flagged = true
            } else if ["has:attachment", "has:attachments", "has:file", "has:files"].contains(lower) {
                q.hasAttachment = true
            } else if lower.hasPrefix("newer_than:"), let days = days(String(lower.dropFirst(11))) {
                q.newerThanDays = days
            } else {
                words.append(token)
            }
        }
        q.text = words.joined(separator: " ")
        return q
    }

    /// Splits on spaces, keeping `from:"two words"` (and "quoted text") together, quotes removed.
    static func tokens(_ input: String) -> [String] {
        var result: [String] = []
        var current = ""
        var quoted = false
        for ch in input {
            if ch == "\"" { quoted.toggle(); continue }
            if ch.isWhitespace && !quoted {
                if !current.isEmpty { result.append(current); current = "" }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// Whether a stored message passes the filters (not the text, which the caller matched).
    /// Used for server search hits, which the server matched on text and sender only.
    public func matchesFilters(_ m: StoredMessage) -> Bool {
        if let unread, m.seen == unread { return false }
        if flagged, !m.flagged { return false }
        if hasAttachment, m.hasAttachment != true { return false }
        if let newerThanDays, (m.date ?? .distantPast) < Date().addingTimeInterval(-Double(newerThanDays) * 86_400) { return false }
        for term in from where !(m.fromAddress.lowercased().contains(term) || m.fromName.lowercased().contains(term)) {
            return false
        }
        return true
    }
}

/// Per-account signature, kept in the encrypted store (it usually holds a name and a phone number).
struct SignatureRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "signature"
    var accountID: String
    var text: String
}

extension MailStore {
    /// The search index copies four columns of `message`. Its update trigger ran on every UPDATE
    /// of a message, so marking mail read, flagging it, hiding it for a move or assigning its
    /// conversation each rewrote its search entry. v18 replaces it with one that runs only when
    /// one of the four columns really changes.
    static func registerSearchTriggerMigration(_ m: inout DatabaseMigrator) {
        m.registerMigration("v18-search-trigger") { db in
            try db.execute(sql: """
                DROP TRIGGER IF EXISTS "__message_ft_au";
                CREATE TRIGGER "__message_ft_au" AFTER UPDATE OF subject, fromName, fromAddress, snippet ON "message"
                WHEN old.subject IS NOT new.subject OR old.fromName IS NOT new.fromName
                  OR old.fromAddress IS NOT new.fromAddress OR old.snippet IS NOT new.snippet
                BEGIN
                    INSERT INTO "message_ft"("message_ft", "rowid", "subject", "fromName", "fromAddress", "snippet")
                    VALUES('delete', old."id", old."subject", old."fromName", old."fromAddress", old."snippet");
                    INSERT INTO "message_ft"("rowid", "subject", "fromName", "fromAddress", "snippet")
                    VALUES (new."id", new."subject", new."fromName", new."fromAddress", new."snippet");
                END;
                """)
        }
    }
}

extension MailStore {
    static func registerSearchMigration(_ m: inout DatabaseMigrator) {
        m.registerMigration("v11-signatures-attachments") { db in
            try db.create(table: "signature") { t in
                t.primaryKey("accountID", .text)
                t.column("text", .text).notNull()
            }
            // Whether a message has attachments: nil = not known yet. Set from BODYSTRUCTURE at
            // insert, and again from the parsed body once it is downloaded.
            try db.alter(table: "message") { t in t.add(column: "hasAttachment", .boolean) }
            try db.execute(sql: """
                UPDATE message SET hasAttachment = (SELECT attachmentNames != '' FROM message_body WHERE messageRowID = message.id)
                WHERE id IN (SELECT messageRowID FROM message_body)
                """)
        }
    }

    // MARK: Search

    /// Local search: free text over subject, sender, preview and downloaded bodies, narrowed by
    /// the query's filters. A query of filters only (e.g. "is:unread has:attachment") lists every
    /// matching message. Newest first.
    public func search(_ input: String, accountID: String? = nil, limit: Int = 50) throws -> [StoredMessage] {
        try search(SearchQuery.parse(input), accountID: accountID, limit: limit)
    }

    public func search(_ query: SearchQuery, accountID: String? = nil, limit: Int = 50) throws -> [StoredMessage] {
        guard !query.isEmpty else { return [] }
        var clauses = ["message.hiddenByChange IS NULL"]
        var arguments: StatementArguments = []
        if !query.text.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let pattern = FTS5Pattern(matchingAllPrefixesIn: query.text) else { return [] }
            clauses.append("""
                (message.id IN (SELECT rowid FROM message_ft WHERE message_ft MATCH ?)
                 OR message.id IN (SELECT rowid FROM body_ft WHERE body_ft MATCH ?))
                """)
            arguments += [pattern, pattern]
        }
        for term in query.from {
            clauses.append("(instr(lower(message.fromAddress), ?) > 0 OR instr(lower(message.fromName), ?) > 0)")
            arguments += [term, term]
        }
        if let unread = query.unread {
            clauses.append("message.seen = ?")
            arguments += [!unread]
        }
        if query.flagged { clauses.append("message.flagged = 1") }
        if query.hasAttachment { clauses.append("message.hasAttachment = 1") }
        if let days = query.newerThanDays {
            clauses.append("message.date >= ?")
            arguments += [Date().addingTimeInterval(-Double(days) * 86_400)]
        }
        if let accountID {
            clauses.append("message.accountID = ?")
            arguments += [accountID]
        }
        arguments += [limit]
        let sql = "SELECT message.* FROM message WHERE " + clauses.joined(separator: " AND ") + " ORDER BY message.date DESC LIMIT ?"
        return try dbQueue.read { db in try StoredMessage.fetchAll(db, sql: sql, arguments: arguments) }
    }

    // MARK: Signatures

    public func signature(accountID: String) throws -> String? {
        try dbQueue.read { db in try SignatureRecord.fetchOne(db, key: accountID)?.text }
    }

    /// Saves a signature; empty text removes it.
    public func setSignature(accountID: String, text: String) throws {
        try dbQueue.write { db in
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                _ = try SignatureRecord.deleteOne(db, key: accountID)
            } else {
                try SignatureRecord(accountID: accountID, text: text).save(db)
            }
        }
    }
}
