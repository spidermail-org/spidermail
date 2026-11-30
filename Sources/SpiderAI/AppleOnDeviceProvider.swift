import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Apple's on-device model (macOS 26 and later, Apple Intelligence on). Uses `SystemLanguageModel`
/// only, never Private Cloud Compute, so nothing leaves the Mac and there is nothing for the ledger.
public struct AppleOnDeviceProvider: AIProvider {
    public init() {}

    public var destination: String { "On this Mac" }
    public var isOnDevice: Bool { true }

    /// nil when available, else why not (for Settings).
    public static var unavailableReason: String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(.deviceNotEligible): return "This Mac cannot run Apple's on-device model."
            case .unavailable(.appleIntelligenceNotEnabled): return "Turn on Apple Intelligence in System Settings to use it."
            case .unavailable(.modelNotReady): return "Apple's on-device model is still downloading. Try again later."
            case .unavailable: return "Apple's on-device model is not available."
            }
        }
        #endif
        return "Apple's on-device model needs macOS 26 or later."
    }

    public func respond(_ request: AIRequest) async throws -> String {
        if let why = Self.unavailableReason { throw AIError.unavailable(why) }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            var instructions = request.system
            if let schema = request.schema {
                let shape = (try? String(decoding: JSONEncoder().encode(AnyJSON.object(schema)), as: UTF8.self)) ?? ""
                instructions += "\n\nAnswer with only a JSON object matching this JSON Schema, no other text:\n\(shape)"
            }
            let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
            return try await session.respond(to: request.prompt).content
        }
        #endif
        throw AIError.unavailable("Apple's on-device model needs macOS 26 or later.")
    }
}
