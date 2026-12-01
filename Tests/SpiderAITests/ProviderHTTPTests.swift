import Foundation
import SpiderStore
import SpiderNet
import SpiderSync
import Testing
@testable import SpiderAI

/// Answers requests from a queue and records them. Used only by this suite (static state).
final class AIStubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var responses: [(Int, String, [String: String])] = []
    nonisolated(unsafe) static var requests: [URLRequest] = []
    nonisolated(unsafe) static var bodies: [Data] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        if let stream = request.httpBodyStream {
            stream.open(); var data = Data(); var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable { let n = stream.read(&buf, maxLength: buf.count); if n <= 0 { break }; data.append(buf, count: n) }
            stream.close(); Self.bodies.append(data)
        } else { Self.bodies.append(request.httpBody ?? Data()) }
        let (status, body, headers) = Self.responses.isEmpty ? (500, "{}", [:]) : Self.responses.removeFirst()
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite(.serialized) struct ProviderHTTPTests {
    let store: MailStore
    let ledger: NetworkLedger

    init() throws {
        AIStubProtocol.responses = []; AIStubProtocol.requests = []; AIStubProtocol.bodies = []
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-ai-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
        ledger = NetworkLedger(store: store)
    }

    /// The app's HTTP client, answered by the stub instead of the network.
    func http(_ ledger: NetworkLedger?) -> LedgeredHTTP {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AIStubProtocol.self]
        return LedgeredHTTP(ledger: ledger, configuration: config)
    }

    func body(_ i: Int = 0) throws -> AnyJSON { try JSONDecoder().decode(AnyJSON.self, from: AIStubProtocol.bodies[i]) }

    static let ok = #"{"type":"message","content":[{"type":"thinking","thinking":""},{"type":"text","text":"Short summary."}],"stop_reason":"end_turn"}"#

    @Test func anthropicRequestShape() async throws {
        AIStubProtocol.responses = [(200, Self.ok, [:])]
        let p = AnthropicProvider(apiKey: "sk-test", http: http(ledger))
        let out = try await p.respond(AIRequest(system: "sys", prompt: "mail", schema: MailAI.repliesSchema, maxTokens: 800, purpose: "Reply suggestions: 1 message, 90 characters"))
        #expect(out == "Short summary.")   // thinking blocks skipped
        let r = try #require(AIStubProtocol.requests.first)
        #expect(r.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(r.value(forHTTPHeaderField: "x-api-key") == "sk-test")
        #expect(r.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        #expect(r.value(forHTTPHeaderField: "anthropic-beta") == "server-side-fallback-2026-07-01")
        let b = try body()
        #expect(b["model"]?.string == "claude-opus-5-5")
        #expect(b["fallbacks"]?.string == "default")
        #expect(b["output_config"]?["effort"]?.string == "low")
        #expect(b["output_config"]?["format"]?["type"]?.string == "json_schema")
        #expect(b["temperature"] == nil && b["thinking"] == nil)  // rejected by this API version / model
        #expect(b["messages"]?.array?.first?["content"]?.string == "mail")
        // Ledger: host and purpose, never the key or the text.
        let event = try #require(try store.networkEvents().first)
        #expect(event.kind == "ai" && event.host == "api.anthropic.com" && event.encrypted)
        #expect(event.detail.hasPrefix("Reply suggestions") && !event.detail.contains("sk-test") && !event.detail.contains("mail\""))
    }

    @Test func anthropicErrorsAndRefusal() async throws {
        let p = AnthropicProvider(apiKey: "bad", http: http(nil))
        let req = AIRequest(system: "s", prompt: "p", purpose: "x")
        AIStubProtocol.responses = [(401, #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#, [:])]
        await #expect(throws: AIError.rejectedKey) { try await p.respond(req) }
        AIStubProtocol.responses = [(200, #"{"content":[],"stop_reason":"refusal","stop_details":{"type":"refusal","category":"cyber"}}"#, [:])]
        await #expect(throws: AIError.refused) { try await p.respond(req) }
        AIStubProtocol.responses = [(200, #"{"content":[{"type":"text","text":"cut"}],"stop_reason":"max_tokens"}"#, [:])]
        await #expect(throws: AIError.truncated) { try await p.respond(req) }
        // Overloaded once, then fine: retried a single time.
        AIStubProtocol.responses = [(529, #"{"type":"error","error":{"type":"overloaded_error","message":"busy"}}"#, ["retry-after": "0"]), (200, Self.ok, [:])]
        AIStubProtocol.requests = []
        #expect(try await p.respond(req) == "Short summary.")
        #expect(AIStubProtocol.requests.count == 2)
    }

    @Test func modelsWithoutFallbacksDoNotSendThem() async throws {
        AIStubProtocol.responses = [(200, Self.ok, [:])]
        _ = try await AnthropicProvider(apiKey: "k", model: "claude-haiku-5-5", http: http(nil))
            .respond(AIRequest(system: "s", prompt: "p", purpose: "x"))
        #expect(AIStubProtocol.requests.first?.value(forHTTPHeaderField: "anthropic-beta") == nil)
        #expect(try body()["fallbacks"] == nil)
        #expect(try body()["model"]?.string == "claude-haiku-5-5")
    }

    @Test func openAICompatibleLocalAndRemote() async throws {
        AIStubProtocol.responses = [(200, #"{"choices":[{"message":{"role":"assistant","content":"{\"replies\":[\"ok\"]}"},"finish_reason":"stop"}]}"#, [:])]
        let local = OpenAICompatibleProvider(baseURL: URL(string: "http://127.0.0.1:11434/v1")!, apiKey: nil, model: "llama3.2", http: http(ledger))
        #expect(local.isLocal && local.destination == "127.0.0.1:11434")
        let out = try await local.respond(AIRequest(system: "s", prompt: "p", schema: MailAI.repliesSchema, purpose: "Reply suggestions"))
        #expect(out.contains("replies"))
        let r = try #require(AIStubProtocol.requests.first)
        #expect(r.url?.absoluteString == "http://127.0.0.1:11434/v1/chat/completions")
        #expect(r.value(forHTTPHeaderField: "authorization") == nil)
        #expect(try body()["response_format"]?["type"]?.string == "json_object")
        #expect(try store.networkEvents().first?.host == "127.0.0.1")   // local servers are in the ledger too

        // A remote endpoint must be https.
        let plain = OpenAICompatibleProvider(baseURL: URL(string: "http://example.com/v1")!, apiKey: "k", model: "m", http: http(nil))
        await #expect(throws: AIError.self) { try await plain.respond(AIRequest(system: "s", prompt: "p", purpose: "x")) }
        let noModel = OpenAICompatibleProvider(baseURL: URL(string: "https://api.example.com/v1")!, apiKey: "k", model: "", http: http(nil))
        await #expect(throws: AIError.self) { try await noModel.respond(AIRequest(system: "s", prompt: "p", purpose: "x")) }
    }
}
