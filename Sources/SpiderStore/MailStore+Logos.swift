import Foundation
import GRDB

/// A sender domain's verified logo as a PNG, or the fact that it has none (so it is not asked
/// about again for a while).
public struct SenderLogo: Codable, FetchableRecord, PersistableRecord, Sendable, Equatable {
    public static let databaseTableName = "sender_logo"
    public var domain: String
    public var png: Data?
    public var checkedAt: Date

    public init(domain: String, png: Data?, checkedAt: Date = Date()) {
        self.domain = domain.lowercased(); self.png = png; self.checkedAt = checkedAt
    }
}

extension MailStore {
    static func registerLogoMigration(_ m: inout DatabaseMigrator) {
        m.registerMigration("v19-sender-logos") { db in
            try db.create(table: "sender_logo") { t in
                t.primaryKey("domain", .text)
                t.column("png", .blob)
                t.column("checkedAt", .datetime).notNull()
            }
            try db.alter(table: "message") { t in t.add(column: "senderVerified", .boolean) }
        }
    }

    public func saveSenderLogo(_ logo: SenderLogo) throws {
        try dbQueue.write { db in try logo.upsert(db) }
    }

    /// Every domain looked up since `since`, with or without a logo.
    public func senderLogos(checkedSince since: Date = .distantPast) throws -> [SenderLogo] {
        try dbQueue.read { db in try SenderLogo.filter(Column("checkedAt") >= since).fetchAll(db) }
    }

    public func deleteSenderLogos() throws {
        try dbQueue.write { db in _ = try SenderLogo.deleteAll(db) }
    }

    public func setSenderVerified(messageRowID: Int64, _ verified: Bool) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE message SET senderVerified = ? WHERE id = ?", arguments: [verified, messageRowID])
        }
    }
}
