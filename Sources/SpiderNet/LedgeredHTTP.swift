import Foundation

/// The one way Spider Mail makes an HTTP request.
///
/// Every request made here is written to the network ledger first, in the same call that sends
/// it, so no caller can connect and forget to record. Sessions are ephemeral: no cookies, no
/// cache, no stored credentials. Redirects are refused unless the caller allows same-host ones,
/// because a redirect would carry the request to a server the ledger entry does not name.
/// Plain http is accepted only for this Mac itself (a local model server).
///
/// Nothing outside the `SpiderNet` module may create a URLSession: `NetworkBoundaryTests` fails
/// the build if one appears anywhere else.
public struct LedgeredHTTP: Sendable {
    public enum Redirects: Sendable {
        case refuse
        /// Same host, still https, same port.
        case sameHost
    }

    public struct Refused: Error, Equatable, CustomStringConvertible { public let description: String }

    let ledger: NetworkLedger?
    let configuration: URLSessionConfiguration

    /// `configuration` exists for tests (a stub protocol); it is always made cookie-free.
    public init(ledger: NetworkLedger?, configuration: URLSessionConfiguration = .ephemeral, timeout: TimeInterval = 30) {
        self.ledger = ledger
        let config = configuration
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = timeout
        self.configuration = config
    }

    public static func isThisMac(_ host: String) -> Bool { ["127.0.0.1", "localhost", "::1"].contains(host.lowercased()) }

    /// Records the connection, then sends the request. `kind` and `detail` are what the user reads
    /// in Network Activity; never put message text, keys or tokens in `detail`.
    public func send(_ request: URLRequest, kind: NetworkLedger.Kind, accountID: String? = nil, detail: String,
                     redirects: Redirects = .refuse) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, let host = url.host, !host.isEmpty, let scheme = url.scheme?.lowercased() else {
            throw Refused(description: "Not a web address.")
        }
        guard scheme == "https" || (scheme == "http" && Self.isThisMac(host)) else {
            throw Refused(description: "Only https connections are made (http is allowed for this Mac alone).")
        }
        let encrypted = scheme == "https"
        ledger?.record(kind, host: host, port: url.port ?? (encrypted ? 443 : 80), encrypted: encrypted, accountID: accountID, detail: detail)
        let session = URLSession(configuration: configuration, delegate: RedirectPolicy(host: host, redirects: redirects), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Refused(description: "The server did not answer with HTTP.") }
        return (data, http)
    }
}

/// Decides redirects for one request. A refused redirect surfaces as its 3xx status.
final class RedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    let host: String
    let redirects: LedgeredHTTP.Redirects
    init(host: String, redirects: LedgeredHTTP.Redirects) { self.host = host.lowercased(); self.redirects = redirects }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard case .sameHost = redirects else { return nil }
        // Same host, still https, same port: a redirect must not downgrade or change service.
        guard let url = request.url, url.host?.lowercased() == host, url.scheme?.lowercased() == "https",
              (url.port ?? 443) == (task.originalRequest?.url?.port ?? 443) else { return nil }
        return request
    }
}
