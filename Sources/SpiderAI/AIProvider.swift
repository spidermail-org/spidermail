import Foundation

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

/// Minimal JSON value, so schemas and request bodies stay Sendable and Codable.
public enum AnyJSON: Codable, Sendable, Equatable, ExpressibleByStringLiteral, ExpressibleByBooleanLiteral,
                     ExpressibleByIntegerLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    case string(String), number(Double), bool(Bool), array([AnyJSON]), object([String: AnyJSON]), null

    public init(stringLiteral value: String) { self = .string(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(arrayLiteral elements: AnyJSON...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, AnyJSON)...) { self = .object(Dictionary(elements, uniquingKeysWith: { a, _ in a })) }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([AnyJSON].self) { self = .array(a) }
        else { self = .object(try c.decode([String: AnyJSON].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): if n == n.rounded(), abs(n) < 1e15 { try c.encode(Int(n)) } else { try c.encode(n) }
        case .bool(let b): try c.encode(b)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        case .null: try c.encodeNil()
        }
    }

    public subscript(key: String) -> AnyJSON? { if case .object(let o) = self { o[key] } else { nil } }
    public var string: String? { if case .string(let s) = self { s } else { nil } }
    public var array: [AnyJSON]? { if case .array(let a) = self { a } else { nil } }
}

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
