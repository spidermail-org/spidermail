import Foundation
import Security

/// Minimal generic-password Keychain access. Secrets never go anywhere else.
enum Keychain {
    enum Failure: Error, CustomStringConvertible {
        case status(OSStatus)
        var description: String {
            if case .status(let s) = self { return "Keychain error \(s): \(SecCopyErrorMessageString(s, nil) as String? ?? "unknown")" }
            return "Keychain error"
        }
    }

    static func read(service: String, account: String) throws -> Data? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ] as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure.status(status) }
        return result as? Data
    }

    static func write(_ data: Data, service: String, account: String) throws {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw Failure.status(update) }
        var item = query
        item[kSecValueData] = data
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let add = SecItemAdd(item as CFDictionary, nil)
        guard add == errSecSuccess else { throw Failure.status(add) }
    }

    // Async versions run off the main thread: a Keychain call can block on a system prompt,
    // and on the main thread that freezes the whole app until the prompt is answered.
    static func readAsync(service: String, account: String) async throws -> Data? {
        try await Task.detached { try read(service: service, account: account) }.value
    }

    static func writeAsync(_ data: Data, service: String, account: String) async throws {
        try await Task.detached { try write(data, service: service, account: account) }.value
    }

    static func deleteAsync(service: String, account: String) async {
        await Task.detached { delete(service: service, account: account) }.value
    }

    static func delete(service: String, account: String) {
        SecItemDelete([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ] as CFDictionary)
    }
}
