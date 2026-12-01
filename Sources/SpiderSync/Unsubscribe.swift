import Foundation

/// How to leave a mailing list, chosen from its List-Unsubscribe headers.
public enum UnsubscribeMethod: Equatable, Sendable {
    /// RFC 8058: one POST, no page, no cookies. Needs List-Unsubscribe-Post and an https URL.
    case oneClick(URL)
    /// RFC 2369 mailto: an email to the list's address, sent like any other message.
    case email(to: String, subject: String, body: String)
    /// Only a web page is offered; it must be opened in the browser, which the list then sees.
    case webPage(URL)

    /// The quietest method the list offers: one-click, then email, then the web page.
    public static func best(listUnsubscribe header: String?, oneClickPost: Bool) -> UnsubscribeMethod? {
        guard let header else { return nil }
        let urls = header.split(separator: ",").compactMap { part -> URL? in
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("<"), trimmed.hasSuffix(">") else { return nil }
            return URL(string: String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces))
        }
        let https = urls.first { $0.scheme?.lowercased() == "https" }
        if oneClickPost, let https { return .oneClick(https) }
        if let mailto = urls.first(where: { $0.scheme?.lowercased() == "mailto" }), let email = Self.parseMailto(mailto) {
            return email
        }
        if let web = https ?? urls.first(where: { $0.scheme?.lowercased() == "http" }) { return .webPage(web) }
        return nil
    }

    static func parseMailto(_ url: URL) -> UnsubscribeMethod? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let address = components.path.removingPercentEncoding ?? components.path
        guard address.contains("@") else { return nil }
        let query = Dictionary((components.queryItems ?? []).map { ($0.name.lowercased(), $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        return .email(to: address, subject: query["subject"].flatMap { $0.isEmpty ? nil : $0 } ?? "unsubscribe", body: query["body"] ?? "")
    }

    /// One line for the confirmation dialog, saying exactly what will happen.
    public var explanation: String {
        switch self {
        case .oneClick(let url): "A single request goes to \(url.host ?? "the list"). No page opens and no cookies are sent."
        case .email(let to, _, _): "An unsubscribe email is sent from your account to \(to)."
        case .webPage(let url): "This list only offers a web page. It opens in your browser, so \(url.host ?? "the list") will see your visit."
        }
    }
}

/// Performs RFC 8058 one-click unsubscribes: a POST with `List-Unsubscribe=One-Click` from an
/// ephemeral session (no cookies, no cache, no credential storage), recorded in the ledger.
public struct OneClickUnsubscriber: Sendable {
    let ledger: NetworkLedger?
    let configuration: URLSessionConfiguration

    public struct Failed: Error, CustomStringConvertible { public let description: String }

    /// `configuration` is injectable for tests; it is always made cookie-free.
    public init(ledger: NetworkLedger?, configuration: URLSessionConfiguration = .ephemeral) {
        self.ledger = ledger
        let config = configuration
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 20
        self.configuration = config
    }

    public func unsubscribe(_ url: URL, accountID: String?) async throws {
        guard url.scheme?.lowercased() == "https", let host = url.host else {
            throw Failed(description: "One-click unsubscribe needs an https address.")
        }
        // The address comes from the email: it must not make this Mac POST to itself or to a
        // device on the local network.
        guard Self.isPublicHost(host) else { throw Failed(description: "This unsubscribe address points at a private network.") }
        ledger?.record(.unsubscribe, host: host, port: url.port ?? 443, encrypted: true, accountID: accountID,
                       detail: "One-click unsubscribe (RFC 8058)")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("List-Unsubscribe=One-Click".utf8)
        let session = URLSession(configuration: configuration, delegate: SameHostRedirectsOnly(host: host), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw Failed(description: "The list answered with status \((response as? HTTPURLResponse)?.statusCode ?? 0).")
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

/// Follows a redirect only within the same host, so an unsubscribe cannot bounce the request
/// (and the ledger's promise) to a tracker somewhere else.
final class SameHostRedirectsOnly: NSObject, URLSessionTaskDelegate, Sendable {
    let host: String
    init(host: String) { self.host = host.lowercased() }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        // Same host, still https, same port: a redirect must not downgrade or change service.
        guard let url = request.url, url.host?.lowercased() == host, url.scheme?.lowercased() == "https",
              (url.port ?? 443) == (task.originalRequest?.url?.port ?? 443) else { return nil }
        return request
    }
}
