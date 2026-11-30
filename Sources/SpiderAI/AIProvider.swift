import Foundation
import SpiderStore

/// One request to a language model: instructions, the user turn, and optionally the JSON shape
/// the answer must have.
public struct AIRequest: Sendable {
    public var system: String
    public var prompt: String
    /// JSON Schema for a structured answer (object at the top), or nil for plain text.
    public var schema: [String: AnyJSON]?
    public var maxTokens: Int
    /// What the request is for and how much it carries, for the network ledger
    /// ("Summarize: 3 messages, 8,412 characters").
    public var purpose: String

    public init(system: String, prompt: String, schema: [String: AnyJSON]? = nil, maxTokens: Int = 2000, purpose: String) {
        self.system = system; self.prompt = prompt; self.schema = schema; self.maxTokens = maxTokens; self.purpose = purpose
    }
}

public enum AIError: Error, Equatable, CustomStringConvertible {
    case notConfigured
    case unavailable(String)
    case rejectedKey
    case refused
    case truncated
    case badResponse(String)
    case http(status: Int, message: String)

    public var description: String {
        switch self {
        case .notConfigured: "AI is turned off. Choose a provider in Settings."
        case .unavailable(let why): why
        case .rejectedKey: "The provider rejected the API key. Check it in Settings."
        case .refused: "The model declined this request."
        case .truncated: "The answer was cut off. Try a shorter message."
        case .badResponse(let s): "Unexpected answer from the model: \(s)"
        case .http(let status, let message): "The AI provider returned an error (\(status)): \(message)"
        }
    }
}

/// A language model that can answer an `AIRequest`. Implementations that reach the network must
/// record each call in the network ledger before sending it.
public protocol AIProvider: Sendable {
    /// Where the text goes, for the UI: "On this Mac", "api.anthropic.com", "127.0.0.1:11434".
    var destination: String { get }
    /// True when nothing leaves the Mac.
    var isOnDevice: Bool { get }
    func respond(_ request: AIRequest) async throws -> String
}

/// The JSON value type lives in SpiderStore (shared with the MCP server).
public typealias AnyJSON = SpiderStore.AnyJSON

/// Reads a JSON object from model output, tolerating text or code fences around it (models
/// without a strict JSON mode sometimes add them).
public func extractJSONObject(_ text: String) -> AnyJSON? {
    if let data = text.data(using: .utf8), let value = try? JSONDecoder().decode(AnyJSON.self, from: data), case .object = value {
        return value
    }
    guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
          let data = String(text[start...end]).data(using: .utf8) else { return nil }
    return try? JSONDecoder().decode(AnyJSON.self, from: data)
}
