import Foundation
import GRDB

/// One thing an AI agent did through the MCP server: what it read or changed, and when.
/// Shown in the app (Agent Activity), so agent access is as visible as network access.
public struct AgentAction: Codable, Equatable, Sendable, FetchableRecord, MutablePersistableRecord, Identifiable {
    public static let databaseTableName = "agent_action"
    public var id: Int64?
    public var at: Date
    /// The MCP client's name as it reported it ("claude-code"), or "unknown".
    public var client: String
    public var tool: String
    /// What was read or changed, in words: "Read \"Invoice November\"", "Archived 3 messages".
    public var summary: String
    public var accountID: String?
    /// True for tools that change something (archive, trash, flag, mark read, draft).
    public var changed: Bool

    public init(at: Date = Date(), client: String, tool: String, summary: String, accountID: String? = nil, changed: Bool) {
        self.at = at; self.client = client; self.tool = tool; self.summary = summary; self.accountID = accountID; self.changed = changed
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

extension MailStore {
    static func registerAgentMigration(_ m: inout DatabaseMigrator) {
        m.registerMigration("v13-agent") { db in
            try db.create(table: "agent_action") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("at", .datetime).notNull().indexed()
                t.column("client", .text).notNull()
                t.column("tool", .text).notNull()
                t.column("summary", .text).notNull()
                t.column("accountID", .text)
                t.column("changed", .boolean).notNull()
            }
            // Bodies the MCP server was asked for but that are still only on the mail server.
            // The MCP process has no IMAP connection; the running app downloads them.
            try db.create(table: "body_request") { t in
                t.primaryKey("messageRowID", .integer).references("message", onDelete: .cascade)
                t.column("requestedAt", .datetime).notNull()
            }
        }
    }

    public static let agentLogRetention: TimeInterval = 30 * 24 * 3600

    public func logAgentAction(_ action: AgentAction) throws {
        try dbQueue.write { db in
            var a = action
            try a.insert(db)
            try db.execute(sql: "DELETE FROM agent_action WHERE at < ?", arguments: [Date().addingTimeInterval(-Self.agentLogRetention)])
        }
    }

    public func agentActions(limit: Int = 500) throws -> [AgentAction] {
        try dbQueue.read { db in try AgentAction.order(Column("id").desc).limit(limit).fetchAll(db) }
    }

    public func clearAgentActions() throws {
        _ = try dbQueue.write { db in try AgentAction.deleteAll(db) }
    }

    // MARK: Body requests

    public func requestBody(messageRowID: Int64) throws {
        try dbQueue.write { db in
            try db.execute(sql: "INSERT OR IGNORE INTO body_request (messageRowID, requestedAt) VALUES (?, ?)", arguments: [messageRowID, Date()])
        }
    }

    /// Requests newer than `maxAge` (an abandoned request is not worth a download), oldest first.
    public func pendingBodyRequests(maxAge: TimeInterval = 120) throws -> [Int64] {
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM body_request WHERE requestedAt < ?", arguments: [Date().addingTimeInterval(-maxAge)])
            return try Int64.fetchAll(db, sql: "SELECT messageRowID FROM body_request ORDER BY requestedAt")
        }
    }

    public func clearBodyRequest(messageRowID: Int64) throws {
        try dbQueue.write { db in try db.execute(sql: "DELETE FROM body_request WHERE messageRowID = ?", arguments: [messageRowID]) }
    }

    // MARK: Changes by another process

    /// SQLite's data version: changes when another connection (another process) commits a
    /// write, never for this connection's own writes. The app polls it to notice what the MCP
    /// server queued.
    public func dataVersion() throws -> Int64 {
        try dbQueue.read { db in try Int64.fetchOne(db, sql: "PRAGMA data_version") ?? 0 }
    }
}
