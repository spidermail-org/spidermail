import Foundation
import SpiderStore
import Testing
@testable import SpiderMCP

struct EchoTools: MCPToolProvider {
    var tools: [MCPTool] {
        [MCPTool(name: "echo", title: "Echo", description: "Echo", inputSchema: ["type": "object"], readOnly: true),
         MCPTool(name: "fail", title: "Fail", description: "Fail", inputSchema: ["type": "object"], readOnly: false)]
    }
    var instructions: String { "Be careful." }
    func call(_ name: String, arguments: AnyJSON, client: String) async -> MCPToolResult {
        name == "fail" ? .error("nope") : MCPToolResult("\(client): \(arguments["text"]?.string ?? "")\nline two")
    }
}

@Suite struct MCPServerTests {
    let server = MCPServer(provider: EchoTools(), version: "0.1.0")

    func send(_ json: String) async throws -> AnyJSON {
        let line = try #require(await server.handle(line: json))
        #expect(!line.contains("\n"), "one message per line")
        return try JSONDecoder().decode(AnyJSON.self, from: Data(line.utf8))
    }

    @Test func legacyHandshakeAndCall() async throws {
        let initResult = try await send(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"claude-code","version":"2"}}}"#)
        #expect(initResult["result"]?["protocolVersion"]?.string == "2025-06-18")   // same version back when supported
        #expect(initResult["result"]?["serverInfo"]?["name"]?.string == "spider-mail")
        #expect(initResult["result"]?["capabilities"]?["tools"] != nil)
        #expect(initResult["result"]?["instructions"]?.string == "Be careful.")
        #expect(await server.handle(line: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
        #expect(try await send(#"{"jsonrpc":"2.0","id":"p","method":"ping"}"#)["result"] == .object([:]))

        let list = try await send(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        let tools = try #require(list["result"]?["tools"]?.array)
        #expect(tools.map { $0["name"]?.string } == ["echo", "fail"])
        #expect(tools[0]["annotations"]?["readOnlyHint"] == .bool(true) && tools[1]["annotations"]?["readOnlyHint"] == .bool(false))
        #expect(list["result"]?["resultType"] == nil)   // legacy results carry no 2026 fields

        let call = try await send(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"echo","arguments":{"text":"hi"}}}"#)
        #expect(call["id"] == .number(3))
        #expect(call["result"]?["content"]?.array?.first?["text"]?.string == "claude-code: hi\nline two")
        #expect(call["result"]?["isError"] == .bool(false))
    }

    @Test func unknownLegacyVersionGetsOurNewest() async throws {
        let r = try await send(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#)
        #expect(r["result"]?["protocolVersion"]?.string == "2025-11-25")
    }

    @Test func modernStatelessRequests() async throws {
        let meta = #""_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{},"io.modelcontextprotocol/clientInfo":{"name":"new-client","version":"1"}}"#
        let discover = try await send(#"{"jsonrpc":"2.0","id":"d","method":"server/discover","params":{\#(meta)}}"#)
        #expect(discover["result"]?["supportedVersions"]?.array == [.string("2026-07-28")])
        #expect(discover["result"]?["resultType"]?.string == "complete")
        #expect(discover["result"]?["cacheScope"]?.string == "private" && discover["result"]?["ttlMs"] == .number(0))
        #expect(discover["result"]?["_meta"]?["io.modelcontextprotocol/serverInfo"]?["version"]?.string == "0.1.0")

        let list = try await send(#"{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{\#(meta)}}"#)
        #expect(list["result"]?["resultType"]?.string == "complete" && list["result"]?["cacheScope"]?.string == "private")
        let call = try await send(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"echo","arguments":{"text":"x"},\#(meta)}}"#)
        #expect(call["result"]?["content"]?.array?.first?["text"]?.string?.hasPrefix("new-client: x") == true)   // no handshake needed
        #expect(call["result"]?["resultType"]?.string == "complete")

        let old = try await send(#"{"jsonrpc":"2.0","id":3,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2030-01-01"}}}"#)
        #expect(old["error"]?["code"] == .number(-32022))
        #expect(old["error"]?["data"]?["supported"]?.array == [.string("2026-07-28")])
        #expect(old["error"]?["data"]?["requested"]?.string == "2030-01-01")
    }

    @Test func errors() async throws {
        #expect(try await send(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"rm_rf"}}"#)["error"]?["code"] == .number(-32602))
        #expect(try await send(#"{"jsonrpc":"2.0","id":2,"method":"resources/list"}"#)["error"]?["code"] == .number(-32601))
        #expect(try await send("not json")["error"]?["code"] == .number(-32700))
        // A tool that fails is a normal result with isError, so the model can see why.
        let failed = try await send(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"fail","arguments":{}}}"#)
        #expect(failed["result"]?["isError"] == .bool(true) && failed["error"] == nil)
        #expect(await server.handle(line: "") == nil)
        #expect(await server.handle(line: #"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":1}}"#) == nil)
    }
}
