import CryptoKit
import Foundation

/// A licence key and the trial clock. Everything is decided on this Mac: a key is a short payload
/// signed with Ed25519 by the website after a purchase, and the app checks the signature against a
/// public key built into it. No connection is ever made to check a licence.
///
/// Key text: `SM1-<base64url(payload JSON)>.<base64url(signature over those payload bytes)>`.
/// The signature covers the payload bytes exactly as they appear in the key, so nothing depends on
/// how either side orders or spaces JSON.
public enum License {
    public static let prefix = "SM1-"
    public static let trialDays = 7

    public struct Info: Codable, Equatable, Sendable {
        /// Format version of the payload.
        public var v: Int
        /// The purchase this key was issued for (the payment provider's transaction ID).
        public var txn: String
        /// Day of issue, `yyyy-MM-dd`.
        public var at: String
    }

    public enum State: Equatable, Sendable {
        /// The build carries no public key: nothing to check, nothing is limited.
        case notRequired
        case trial(daysLeft: Int)
        case licensed(Info)
        case expired
    }

    /// The payload of `key` when its signature is valid for `publicKeyHex` (32 bytes as 64 hex
    /// digits), else nil. Spaces and line breaks from copy and paste are ignored.
    public static func verify(_ key: String, publicKeyHex: String) -> Info? {
        let text = key.filter { !$0.isWhitespace }
        guard text.hasPrefix(prefix), let raw = bytes(hex: publicKeyHex), raw.count == 32,
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { return nil }
        let parts = text.dropFirst(prefix.count).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, let payload = data(base64URL: String(parts[0])), let signature = data(base64URL: String(parts[1])),
              signature.count == 64, publicKey.isValidSignature(signature, for: payload),
              let info = try? JSONDecoder().decode(Info.self, from: payload), info.v == 1, !info.txn.isEmpty else { return nil }
        return info
    }

    /// Where the app stands. A valid key wins; without one the trial runs `trialDays` from the
    /// first launch. A first-launch date in the future (clock set back, then forward) counts as now.
    public static func state(key: String?, firstLaunch: Date, now: Date = Date(), publicKeyHex: String?) -> State {
        guard let publicKeyHex, !publicKeyHex.isEmpty else { return .notRequired }
        if let key, let info = verify(key, publicKeyHex: publicKeyHex) { return .licensed(info) }
        let used = max(0, now.timeIntervalSince(min(firstLaunch, now)))
        let left = Double(trialDays) - used / 86_400
        return left > 0 ? .trial(daysLeft: Int(left.rounded(.up))) : .expired
    }

    static func bytes(hex: String) -> Data? {
        let digits = Array(hex.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        guard digits.count % 2 == 0 else { return nil }
        var out = Data(capacity: digits.count / 2)
        for i in stride(from: 0, to: digits.count, by: 2) {
            guard let byte = UInt8(String(decoding: digits[i ..< i + 2], as: UTF8.self), radix: 16) else { return nil }
            out.append(byte)
        }
        return out
    }

    static func data(base64URL text: String) -> Data? {
        var s = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s.append("=") }
        return Data(base64Encoded: s)
    }
}
