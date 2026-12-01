import Foundation
import GRDB

/// A reusable message: a name, an optional subject and the text.
public struct MailTemplate: Codable, Equatable, Sendable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "template"
    public var id: Int64?
    public var name: String
    public var subject: String
    public var body: String

    public init(id: Int64? = nil, name: String, subject: String = "", body: String) {
        self.id = id; self.name = name; self.subject = subject; self.body = body
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }

    /// The text with placeholders filled in: {first_name} and {name} from the first recipient
    /// (the part of the address before @ when there is no name), {date} as today's date.
    /// With no recipient yet, {first_name} and {name} are left out cleanly ("Hi {first_name}," -> "Hi,").
    public func filled(recipientName: String?, recipientAddress: String?, today: Date = Date()) -> (subject: String, body: String) {
        let full = recipientName?.trimmingCharacters(in: .whitespaces).nonEmpty
            ?? recipientAddress?.split(separator: "@").first.map(String.init)
        // "Lindqvist, Elin" -> Elin; "Elin Lindqvist" -> Elin
        let first = full.map { n -> String in
            if let comma = n.firstIndex(of: ",") { return n[n.index(after: comma)...].trimmingCharacters(in: .whitespaces).components(separatedBy: " ").first ?? n }
            return n.components(separatedBy: " ").first ?? n
        }
        func fill(_ s: String) -> String {
            var out = s
            for (key, value) in [("{first_name}", first), ("{name}", full)] {
                if let value { out = out.replacingOccurrences(of: key, with: value) }
                else { out = out.replacingOccurrences(of: " " + key, with: "").replacingOccurrences(of: key, with: "") }
            }
            return out.replacingOccurrences(of: "{date}", with: today.formatted(date: .long, time: .omitted))
        }
        return (fill(subject), fill(body))
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

extension MailStore {
    static func registerTemplateMigration(_ m: inout DatabaseMigrator) {
        m.registerMigration("v15-templates") { db in
            try db.create(table: "template") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("name", .text).notNull()
                t.column("subject", .text).notNull()
                t.column("body", .text).notNull()
            }
        }
    }

    public func templates() throws -> [MailTemplate] {
        try dbQueue.read { db in try MailTemplate.order(Column("name").collating(.localizedCaseInsensitiveCompare)).fetchAll(db) }
    }

    /// Saves a template; one with the same name (ignoring case) is replaced.
    @discardableResult
    public func saveTemplate(_ template: MailTemplate) throws -> MailTemplate {
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM template WHERE lower(name) = lower(?) AND id IS NOT ?", arguments: [template.name, template.id])
            var t = template
            try t.save(db)
            return t
        }
    }

    public func deleteTemplate(id: Int64) throws {
        _ = try dbQueue.write { db in try MailTemplate.deleteOne(db, key: id) }
    }
}
