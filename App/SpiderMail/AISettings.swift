import Foundation
import SpiderAI
import SpiderNet
import SpiderSync

/// Which AI the user chose. Off by default. Non-secret choices live in UserDefaults; API keys in
/// the Keychain. Nothing is sent anywhere until the user clicks an AI action.
enum AIProviderKind: String, CaseIterable, Identifiable, Codable {
    case off, appleOnDevice, localServer, anthropic, openAI, openRouter
    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: "Off"
        case .appleOnDevice: "Apple Intelligence (on this Mac)"
        case .localServer: "Model server on this Mac (Ollama, LM Studio)"
        case .anthropic: "Anthropic (your API key)"
        case .openAI: "OpenAI (your API key)"
        case .openRouter: "OpenRouter (your API key)"
        }
    }
    var needsKey: Bool { [.anthropic, .openAI, .openRouter].contains(self) }
    var needsModel: Bool { [.localServer, .openAI, .openRouter].contains(self) }
    var isCloud: Bool { needsKey }
    var defaultBaseURL: String {
        switch self {
        case .localServer: "http://127.0.0.1:11434/v1"
        case .openAI: "https://api.openai.com/v1"
        case .openRouter: "https://openrouter.ai/api/v1"
        default: ""
        }
    }
    var defaultModel: String { self == .anthropic ? AnthropicProvider.defaultModel : "" }
    var host: String {
        switch self {
        case .anthropic: "api.anthropic.com"
        case .openAI: "api.openai.com"
        case .openRouter: "openrouter.ai"
        default: ""
        }
    }
}

struct AIConfig: Codable, Equatable {
    var kind: AIProviderKind = .off
    var model = ""
    var baseURL = ""

    static let defaultsKey = "aiConfig"
    static let keyService = "com.nihaln.spidermail.ai-key"

    static func load() -> AIConfig {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let config = try? JSONDecoder().decode(AIConfig.self, from: data) else { return AIConfig() }
        return config
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.defaultsKey) }
    }

    /// Builds the provider, reading the key from the Keychain (off the main thread).
    func makeProvider(ledger: NetworkLedger?) async throws -> any AIProvider {
        switch kind {
        case .off:
            throw AIError.notConfigured
        case .appleOnDevice:
            return AppleOnDeviceProvider()
        case .anthropic:
            guard let key = try await Self.key(for: kind) else { throw AIError.unavailable("Add your Anthropic API key in Settings > AI.") }
            return AnthropicProvider(apiKey: key, model: model.isEmpty ? kind.defaultModel : model, http: LedgeredHTTP(ledger: ledger, timeout: 180))
        case .localServer, .openAI, .openRouter:
            let base = baseURL.isEmpty ? kind.defaultBaseURL : baseURL
            guard let url = URL(string: base) else { throw AIError.unavailable("The server address is not valid.") }
            let key = kind.needsKey ? try await Self.key(for: kind) : nil
            if kind.needsKey, key == nil { throw AIError.unavailable("Add your API key in Settings > AI.") }
            return OpenAICompatibleProvider(baseURL: url, apiKey: key, model: model, http: LedgeredHTTP(ledger: ledger, timeout: 180))
        }
    }

    static func key(for kind: AIProviderKind) async throws -> String? {
        try await Keychain.readAsync(service: keyService, account: kind.rawValue).map { String(decoding: $0, as: UTF8.self) }
    }

    static func setKey(_ key: String, for kind: AIProviderKind) async throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            await Keychain.deleteAsync(service: keyService, account: kind.rawValue)
        } else {
            try await Keychain.writeAsync(Data(trimmed.utf8), service: keyService, account: kind.rawValue)
        }
    }
}
