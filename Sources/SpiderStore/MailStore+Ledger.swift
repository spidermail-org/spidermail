import Foundation
import GRDB

/// One outbound connection (or a hand-off to the browser), as recorded by the network ledger.
public struct NetworkEvent: Codable, Equatable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "network_event"

    public var id: Int64?
    public var at: Date
    public var accountID: String?
    /// imap, imapPush, smtp, unsubscribe, remoteContent, browser
    public var kind: String
    public var host: String
    public var port: Int?
    /// True when the connection is encrypted (TLS or STARTTLS).
    public var encrypted: Bool
    public var detail: String

    public init(at: Date = Date(), accountID: String?, kind: String, host: String, port: Int?, encrypted: Bool, detail: String) {
        self.at = at
        self.accountID = accountID
        self.kind = kind
        self.host = host
        self.port = port
        self.encrypted = encrypted
        self.detail = detail
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

/// Per-destination totals for the ledger window.
public struct NetworkDestination: Equatable, Sendable {
    public var host: String
    public var kinds: [String]
    public var count: Int
    public var lastSeen: Date
    public var allEncrypted: Bool
}

extension MailStore {
    static func registerLedgerMigration(_ m: inout DatabaseMigrator) {
        m.registerMigration("v6-ledger-unsubscribe") { db in
            try db.create(table: "network_event") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("at", .datetime).notNull().indexed()
                t.column("accountID", .text)
                t.column("kind", .text).notNull()
                t.column("host", .text).notNull()
                t.column("port", .integer)
                t.column("encrypted", .boolean).notNull()
                t.column("detail", .text).notNull()
            }
            try db.alter(table: "message") { t in
                t.add(column: "listUnsubscribePost", .boolean).notNull().defaults(to: false)
            }
        }
    }

    /// How long ledger entries are kept.
    public static let ledgerRetention: TimeInterval = 30 * 24 * 3600

    public func logNetworkEvent(_ event: NetworkEvent) throws {
        try dbQueue.write { db in
            var e = event
            try e.insert(db)
            try db.execute(sql: "DELETE FROM network_event WHERE at < ?", arguments: [Date().addingTimeInterval(-Self.ledgerRetention)])
        }
    }

    public func networkEvents(limit: Int = 500) throws -> [NetworkEvent] {
        try dbQueue.read { db in try NetworkEvent.order(Column("at").desc, Column("id").desc).limit(limit).fetchAll(db) }
    }

    public func networkDestinations() throws -> [NetworkDestination] {
        try dbQueue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT host, GROUP_CONCAT(DISTINCT kind) AS kinds, COUNT(*) AS n, MAX(at) AS last, MIN(encrypted) AS allEnc
                FROM network_event GROUP BY host ORDER BY last DESC
                """).map { row in
                NetworkDestination(
                    host: row["host"],
                    kinds: (row["kinds"] as String? ?? "").split(separator: ",").map(String.init).sorted(),
                    count: row["n"],
                    lastSeen: row["last"],
                    allEncrypted: row["allEnc"]
                )
            }
        }
    }
}
