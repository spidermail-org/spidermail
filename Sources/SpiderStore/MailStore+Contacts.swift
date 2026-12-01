import Foundation
import GRDB

/// Someone to suggest while typing a recipient.
public struct AddressSuggestion: Equatable, Sendable {
    public var name: String?
    public var address: String
    public init(name: String?, address: String) { self.name = name; self.address = address }
}

/// Recipient suggestions and follow-ups, from mail already on this Mac. No Contacts permission,
/// no address book upload: people you wrote to (recorded when a message is sent) and people who
/// wrote to you.
extension MailStore {
    static func registerContactMigration(_ m: inout DatabaseMigrator) {
        m.registerMigration("v14-contacts") { db in
            try db.create(table: "contact") { t in
                t.primaryKey("address", .text)  // lowercased
                t.column("name", .text)
                t.column("uses", .integer).notNull()
                t.column("lastUsed", .datetime).notNull()
            }
        }
    }

    /// Remembers people a message was sent to.
    public func recordContacts(_ people: [(name: String?, address: String)]) throws {
        try dbQueue.write { db in
            for person in people {
                let address = person.address.trimmingCharacters(in: .whitespaces).lowercased()
                guard address.contains("@") else { continue }
                try db.execute(sql: """
                    INSERT INTO contact (address, name, uses, lastUsed) VALUES (?, ?, 1, ?)
                    ON CONFLICT(address) DO UPDATE SET uses = uses + 1, lastUsed = excluded.lastUsed,
                        name = COALESCE(excluded.name, name)
                    """, arguments: [address, person.name, Date()])
            }
        }
    }

    /// People matching what was typed: those you have written to first (most often first), then
    /// people who wrote to you (Primary mail only, so no-reply senders stay out). Matches at the
    /// start of the address or of a word in the name come before matches in the middle.
    public func addressSuggestions(matching typed: String, excluding: [String] = [], limit: Int = 6) throws -> [AddressSuggestion] {
        let q = typed.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        let skip = Set(excluding.map { $0.lowercased() })
        struct Row { var name: String?; var address: String; var score: Double }
        var rows: [String: Row] = [:]
        try dbQueue.read { db in
            for r in try GRDB.Row.fetchAll(db, sql: """
                SELECT address, name, uses FROM contact
                WHERE instr(address, ?) > 0 OR instr(lower(COALESCE(name, '')), ?) > 0 LIMIT 200
                """, arguments: [q, q]) {
                let address: String = r["address"]
                rows[address] = Row(name: r["name"], address: address, score: 1000 + Double(r["uses"] as Int))
            }
            for r in try GRDB.Row.fetchAll(db, sql: """
                SELECT lower(fromAddress) AS address, max(fromName) AS name, count(*) AS n FROM message
                WHERE category = 'primary' AND (instr(lower(fromAddress), ?) > 0 OR instr(lower(fromName), ?) > 0)
                  AND mailbox NOT IN (SELECT name FROM folder WHERE folder.accountID = message.accountID AND role IN ('junk', 'trash'))
                GROUP BY lower(fromAddress) ORDER BY n DESC LIMIT 200
                """, arguments: [q, q]) {
                let address: String = r["address"]
                let name: String? = (r["name"] as String?).flatMap { $0.isEmpty ? nil : $0 }
                if var existing = rows[address] {
                    existing.score += Double(r["n"] as Int)
                    if existing.name == nil { existing.name = name }
                    rows[address] = existing
                } else {
                    rows[address] = Row(name: name, address: address, score: Double(r["n"] as Int))
                }
            }
        }
        func startsWord(_ row: Row) -> Bool {
            row.address.hasPrefix(q) || (row.name ?? "").lowercased().split(separator: " ").contains { $0.hasPrefix(q) }
        }
        return rows.values
            .filter { !skip.contains($0.address) }
            .sorted { a, b in
                let (sa, sb) = (startsWord(a), startsWord(b))
                if sa != sb { return sa }
                if a.score != b.score { return a.score > b.score }
                return a.address < b.address
            }
            .prefix(limit).map { AddressSuggestion(name: $0.name, address: $0.address) }
    }

    /// Follow-ups: conversations where you wrote last, at least `after` ago (and at most 30 days),
    /// and nobody has answered. `sentFolders` are the accounts' Sent folders.
    public func awaitingReplyConversations(sentFolders: [(accountID: String, mailbox: String)], myAddresses: [String],
                                           after: TimeInterval, now: Date = Date()) throws -> [Conversation] {
        let mine = Set(myAddresses.map { $0.lowercased() })
        let newest = now.addingTimeInterval(-after), oldest = now.addingTimeInterval(-30 * 86_400)
        var ignored: [String: Set<String>] = [:]
        return try conversations(inFolders: sentFolders).filter { c in
            // Cheap checks first: the row itself must be yours and in the time window.
            guard let rowDate = c.latest.date, rowDate >= oldest, let thread = c.latest.threadID else { return false }
            let account = c.latest.accountID
            if ignored[account] == nil { ignored[account] = try replyStateIgnoredFolders(accountID: account) }
            guard let last = try threadMessagesForReplyState(accountID: account, threadID: thread, ignoring: ignored[account]).last,
                  mine.contains(last.fromAddress.lowercased()),
                  let date = last.date, date <= newest, date >= oldest else { return false }
            if let lastID = last.id, try isReplyDismissed(accountID: last.accountID, threadID: thread, lastMessageRowID: lastID) { return false }
            return true
        }
    }
}
