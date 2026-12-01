import Foundation
import SpiderSync

/// Performs RFC 8058 one-click unsubscribes: a POST with `List-Unsubscribe=One-Click` from an
/// ephemeral session (no cookies, no cache, no credential storage), recorded in the ledger.
public struct OneClickUnsubscriber: Sendable {
    let http: LedgeredHTTP

    public struct Failed: Error, CustomStringConvertible { public let description: String }

    /// `configuration` is injectable for tests; it is always made cookie-free.
    public init(ledger: NetworkLedger?, configuration: URLSessionConfiguration = .ephemeral) {
        http = LedgeredHTTP(ledger: ledger, configuration: configuration, timeout: 20)
    }

    public func unsubscribe(_ url: URL, accountID: String?) async throws {
        guard url.scheme?.lowercased() == "https", let host = url.host else {
            throw Failed(description: "One-click unsubscribe needs an https address.")
        }
        // The address comes from the email: it must not make this Mac POST to itself or to a
        // device on the local network.
        guard Self.isPublicHost(host) else { throw Failed(description: "This unsubscribe address points at a private network.") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("List-Unsubscribe=One-Click".utf8)
        let (_, response) = try await http.send(request, kind: .unsubscribe, accountID: accountID,
                                                detail: "One-click unsubscribe (RFC 8058)", redirects: .sameHost)
        guard (200..<300).contains(response.statusCode) else {
            throw Failed(description: "The list answered with status \(response.statusCode).")
        }
    }
}

extension OneClickUnsubscriber {
    /// False for localhost, .local/.internal names, IPv6 literals and private or link-local IPv4.
    static func isPublicHost(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]."))
        if h.isEmpty || h == "localhost" || h.hasSuffix(".localhost") || h.hasSuffix(".local") || h.hasSuffix(".internal") || h.contains(":") { return false }
        let parts = h.split(separator: ".").map { Int($0) }
        if parts.count == 4, parts.allSatisfy({ $0 != nil }) {
            let p = parts.map { $0! }
            if p[0] == 10 || p[0] == 127 || p[0] == 0 || (p[0] == 169 && p[1] == 254) || (p[0] == 172 && (16...31).contains(p[1])) || (p[0] == 192 && p[1] == 168) || p[0] >= 224 { return false }
        }
        if !h.contains(".") { return false }   // a bare name resolves on the local network
        return true
    }
}
