import Foundation
import SpiderStore

/// A tool as MCP lists it.
public struct MCPTool: Sendable {
    public var name: String
    public var title: String
    public var description: String
    /// JSON Schema object for the arguments.
    public var inputSchema: AnyJSON
    /// True when the tool changes nothing.
    public var readOnly: Bool

    public init(name: String, title: String, description: String, inputSchema: AnyJSON, readOnly: Bool) {
        self.name = name; self.title = title; self.description = description; self.inputSchema = inputSchema; self.readOnly = readOnly
    }
}

public struct MCPToolResult: Sendable, Equatable {
    public var text: String
    public var isError: Bool
    public init(_ text: String, isError: Bool = false) { self.text = text; self.isError = isError }
    public static func error(_ text: String) -> MCPToolResult { MCPToolResult(text, isError: true) }
}

/// What a server offers. The protocol layer knows nothing about mail.
public protocol MCPToolProvider: Sendable {
    var tools: [MCPTool] { get }
    /// Guidance for the model using the tools.
    var instructions: String { get }
    /// `client` is the calling program's name as it reported it.
    func call(_ name: String, arguments: AnyJSON, client: String) async -> MCPToolResult
}

/// Model Context Protocol server, tools only, for the stdio transport: one JSON-RPC message per
/// line in, one per line out. Speaks both generations of the protocol:
///
/// - 2025-11-25 and earlier: `initialize` handshake, then requests; `ping` supported.
/// - 2026-07-28: stateless; each request names its version in `_meta`, `server/discover` describes
///   the server, results carry `resultType` (and lists `ttlMs` / `cacheScope`).
///
/// A request is treated as modern when it carries `_meta["io.modelcontextprotocol/protocolVersion"]`
/// (or is `server/discover`); `initialize` selects the legacy behaviour.
public actor MCPServer {
    public static let modernVersion = "2026-07-28"
    public static let legacyVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    static let versionKey = "io.modelcontextprotocol/protocolVersion"
    static let clientInfoKey = "io.modelcontextprotocol/clientInfo"
    static let serverInfoKey = "io.modelcontextprotocol/serverInfo"

    let provider: any MCPToolProvider
    let name: String
    let version: String
    /// Client name from a legacy `initialize`.
    private var legacyClient = "unknown"

    public init(provider: any MCPToolProvider, name: String = "spider-mail", version: String) {
        self.provider = provider; self.name = name; self.version = version
    }

    var serverInfo: AnyJSON { ["name": .string(name), "title": "Spider Mail", "version": .string(version)] }

    /// Handles one input line. Returns the response line, or nil for notifications.
    public func handle(line: String) async -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let data = trimmed.data(using: .utf8), let message = try? JSONDecoder().decode(AnyJSON.self, from: data),
              case .object = message else {
            return encode(error: -32700, "Parse error", id: .null)
        }
        guard let method = message["method"]?.string else {
            // A response to something we never asked, or garbage: nothing to answer.
            return message["id"] != nil && message["result"] == nil && message["error"] == nil
                ? encode(error: -32600, "Invalid request", id: message["id"] ?? .null) : nil
        }
        guard let id = message["id"], id != .null else {
            return nil  // notification (notifications/initialized, notifications/cancelled, ...)
        }
        let params = message["params"] ?? .object([:])
        let meta = params["_meta"]
        let requestedVersion = meta?[Self.versionKey]?.string
        let modern = requestedVersion != nil || method == "server/discover"

        if let requestedVersion, requestedVersion != Self.modernVersion {
            return encode(error: -32022, "Unsupported protocol version", id: id,
                          data: ["supported": [.string(Self.modernVersion)], "requested": .string(requestedVersion)])
        }
        let client = meta?[Self.clientInfoKey]?["name"]?.string ?? legacyClient

        switch method {
        case "initialize":
            legacyClient = params["clientInfo"]?["name"]?.string ?? "unknown"
            let asked = params["protocolVersion"]?.string ?? ""
            let chosen = Self.legacyVersions.contains(asked) ? asked : Self.legacyVersions[0]
            return encode(result: [
                "protocolVersion": .string(chosen),
                "capabilities": ["tools": .object([:])],
                "serverInfo": serverInfo,
                "instructions": .string(provider.instructions),
            ], id: id)

        case "server/discover":
            return encode(result: [
                "resultType": "complete",
                "supportedVersions": [.string(Self.modernVersion)],
                "capabilities": ["tools": .object([:])],
                "instructions": .string(provider.instructions),
                "ttlMs": 0,
                "cacheScope": "private",
                "_meta": .object([Self.serverInfoKey: serverInfo]),
            ], id: id)

        case "ping":
            return encode(result: [:], id: id)

        case "tools/list":
            var result: [String: AnyJSON] = ["tools": .array(provider.tools.map(Self.describe))]
            if modern {
                result["resultType"] = "complete"
                result["ttlMs"] = 0
                result["cacheScope"] = "private"
                result["_meta"] = .object([Self.serverInfoKey: serverInfo])
            }
            return encode(result: .object(result), id: id)

        case "tools/call":
            guard let toolName = params["name"]?.string, provider.tools.contains(where: { $0.name == toolName }) else {
                return encode(error: -32602, "Unknown tool: \(params["name"]?.string ?? "")", id: id)
            }
            let arguments = params["arguments"] ?? .object([:])
            guard case .object = arguments else { return encode(error: -32602, "arguments must be an object", id: id) }
            let outcome = await provider.call(toolName, arguments: arguments, client: client)
            var result: [String: AnyJSON] = [
                "content": [["type": "text", "text": .string(outcome.text)]],
                "isError": .bool(outcome.isError),
            ]
            if modern {
                result["resultType"] = "complete"
                result["_meta"] = .object([Self.serverInfoKey: serverInfo])
            }
            return encode(result: .object(result), id: id)

        default:
            return encode(error: -32601, "Method not found: \(method)", id: id)
        }
    }

    static func describe(_ tool: MCPTool) -> AnyJSON {
        [
            "name": .string(tool.name),
            "title": .string(tool.title),
            "description": .string(tool.description),
            "inputSchema": tool.inputSchema,
            "annotations": [
                "title": .string(tool.title),
                "readOnlyHint": .bool(tool.readOnly),
                "destructiveHint": false,   // nothing here deletes for good; moves and flags can be reversed
                "idempotentHint": .bool(tool.readOnly),
                "openWorldHint": false,     // acts on the user's own mailbox only
            ],
        ]
    }

    // One line per message: JSONEncoder never emits raw newlines (they are escaped inside strings).
    func encode(result: AnyJSON, id: AnyJSON) -> String {
        Self.line(["jsonrpc": "2.0", "id": id, "result": result])
    }

    func encode(error code: Int, _ message: String, id: AnyJSON, data: AnyJSON? = nil) -> String {
        var error: [String: AnyJSON] = ["code": .number(Double(code)), "message": .string(message)]
        if let data { error["data"] = data }
        return Self.line(["jsonrpc": "2.0", "id": id, "error": .object(error)])
    }

    static func line(_ value: AnyJSON) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(value)) ?? Data("{}".utf8), as: UTF8.self)
    }
}
