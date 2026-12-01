import Foundation
import SpiderSync

/// Claude through the Messages API with the user's own API key. No SDK exists for Swift, so this
/// is raw HTTP as documented: `x-api-key`, `anthropic-version`, JSON body.
public struct AnthropicProvider: AIProvider {
    public static let defaultModel = "claude-opus-5-5"
    /// Models that accept server-side refusal fallbacks (`fallbacks: "default"`).
    static let fallbackModels: Set<String> = ["claude-opus-5-5", "claude-sonnet-5-5", "claude-opus-5", "claude-fable-5-2", "claude-fable-5-1"]
    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    let apiKey: String
    let model: String
    /// Thinking depth. Summaries and short replies do well at "low".
    let effort: String
    let session: URLSession
    let ledger: NetworkLedger?

    public init(apiKey: String, model: String = Self.defaultModel, effort: String = "low",
                session: URLSession = .ephemeralAI, ledger: NetworkLedger?) {
        self.apiKey = apiKey; self.model = model.isEmpty ? Self.defaultModel : model; self.effort = effort
        self.session = session; self.ledger = ledger
    }

    public var destination: String { "api.anthropic.com" }
    public var isOnDevice: Bool { false }

    func body(_ request: AIRequest) -> AnyJSON {
        var outputConfig: [String: AnyJSON] = ["effort": .string(effort)]
        if let schema = request.schema { outputConfig["format"] = ["type": "json_schema", "schema": .object(schema)] }
        var body: [String: AnyJSON] = [
            "model": .string(model),
            "max_tokens": .number(Double(request.maxTokens)),
            "system": .string(request.system),
            "messages": [["role": "user", "content": .string(request.prompt)]],
            "output_config": .object(outputConfig),
        ]
        if Self.fallbackModels.contains(model) { body["fallbacks"] = "default" }
        return .object(body)
    }

    public func respond(_ request: AIRequest) async throws -> String {
        var http = URLRequest(url: Self.endpoint, timeoutInterval: 90)
        http.httpMethod = "POST"
        http.setValue("application/json", forHTTPHeaderField: "content-type")
        http.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        http.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        if Self.fallbackModels.contains(model) { http.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta") }
        http.httpBody = try JSONEncoder().encode(body(request))

        ledger?.record(.ai, host: "api.anthropic.com", port: 443, encrypted: true, accountID: nil, detail: "\(request.purpose) (\(model))")
        let (data, response) = try await AIHTTP.send(http, session: session)
        let json = try? JSONDecoder().decode(AnyJSON.self, from: data)
        guard (200..<300).contains(response.statusCode) else {
            if response.statusCode == 401 { throw AIError.rejectedKey }
            throw AIError.http(status: response.statusCode, message: json?["error"]?["message"]?.string ?? "no details")
        }
        guard let json else { throw AIError.badResponse("not JSON") }
        // Always check the stop reason before reading content.
        switch json["stop_reason"]?.string {
        case "refusal": throw AIError.refused
        case "max_tokens": throw AIError.truncated
        default: break
        }
        let text = (json["content"]?.array ?? [])
            .filter { $0["type"]?.string == "text" }
            .compactMap { $0["text"]?.string }
            .joined()
        guard !text.isEmpty else { throw AIError.badResponse("no text") }
        return text
    }
}

/// An OpenAI-style `/chat/completions` endpoint: OpenAI, OpenRouter, or a model server on this
/// Mac (Ollama `http://127.0.0.1:11434/v1`, LM Studio `http://127.0.0.1:1234/v1`). The model name
/// is the user's to set; we do not guess other vendors' model names.
public struct OpenAICompatibleProvider: AIProvider {
    let baseURL: URL
    let apiKey: String?
    let model: String
    let session: URLSession
    let ledger: NetworkLedger?

    public init(baseURL: URL, apiKey: String?, model: String, session: URLSession = .ephemeralAI, ledger: NetworkLedger?) {
        self.baseURL = baseURL; self.apiKey = apiKey?.isEmpty == true ? nil : apiKey; self.model = model
        self.session = session; self.ledger = ledger
    }

    public var isLocal: Bool { ["127.0.0.1", "localhost", "::1"].contains(baseURL.host?.lowercased() ?? "") }
    public var destination: String { baseURL.host.map { h in baseURL.port.map { "\(h):\($0)" } ?? h } ?? baseURL.absoluteString }
    public var isOnDevice: Bool { false }  // a local server is still a connection (and is in the ledger)

    public func respond(_ request: AIRequest) async throws -> String {
        guard !model.isEmpty else { throw AIError.unavailable("Set a model name for this provider in Settings.") }
        guard baseURL.scheme == "https" || isLocal else { throw AIError.unavailable("Use https, except for a model server on this Mac.") }
        var http = URLRequest(url: baseURL.appendingPathComponent("chat/completions"), timeoutInterval: isLocal ? 180 : 90)
        http.httpMethod = "POST"
        http.setValue("application/json", forHTTPHeaderField: "content-type")
        if let apiKey { http.setValue("Bearer \(apiKey)", forHTTPHeaderField: "authorization") }
        var system = request.system
        var body: [String: AnyJSON] = ["model": .string(model)]
        if let schema = request.schema {
            let shape = (try? String(decoding: JSONEncoder().encode(AnyJSON.object(schema)), as: UTF8.self)) ?? ""
            system += "\n\nAnswer with only a JSON object matching this JSON Schema, no other text:\n\(shape)"
            body["response_format"] = ["type": "json_object"]
        }
        body["messages"] = [["role": "system", "content": .string(system)], ["role": "user", "content": .string(request.prompt)]]
        http.httpBody = try JSONEncoder().encode(AnyJSON.object(body))

        ledger?.record(.ai, host: baseURL.host ?? "?", port: baseURL.port ?? (baseURL.scheme == "https" ? 443 : 80),
                       encrypted: baseURL.scheme == "https", accountID: nil, detail: "\(request.purpose) (\(model))")
        let (data, response) = try await AIHTTP.send(http, session: session)
        let json = try? JSONDecoder().decode(AnyJSON.self, from: data)
        guard (200..<300).contains(response.statusCode) else {
            if response.statusCode == 401 { throw AIError.rejectedKey }
            throw AIError.http(status: response.statusCode, message: json?["error"]?["message"]?.string ?? json?["error"]?.string ?? "no details")
        }
        let choice = json?["choices"]?.array?.first
        if choice?["finish_reason"]?.string == "length" { throw AIError.truncated }
        guard let text = choice?["message"]?["content"]?.string, !text.isEmpty else { throw AIError.badResponse("no text") }
        return text
    }
}

enum AIHTTP {
    /// Sends once, and once more after a short wait on rate limits and overloads (429, 5xx, 529).
    static func send(_ request: URLRequest, session: URLSession) async throws -> (Data, HTTPURLResponse) {
        for attempt in 0..<2 {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw AIError.badResponse("no HTTP response") }
            let retryable = http.statusCode == 429 || http.statusCode >= 500
            if retryable, attempt == 0 {
                // The server's number, kept between 0 and 10 s (a huge or negative value must not hang or trap).
                let asked = Double(http.value(forHTTPHeaderField: "retry-after") ?? "") ?? 2
                let wait = asked.isFinite ? max(0, min(asked, 10)) : 2
                try await Task.sleep(for: .seconds(wait))
                continue
            }
            return (data, http)
        }
        throw AIError.badResponse("unreachable")
    }
}

extension URLSession {
    /// No cookies, no cache, no stored credentials: each AI call stands alone.
    public static let ephemeralAI: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()
}

/// A redirect would carry the mail text, and the key header, to a host the user did not choose
/// and the ledger did not record. AI endpoints answer directly; a redirect is refused and
/// surfaces as its 3xx status.
final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
