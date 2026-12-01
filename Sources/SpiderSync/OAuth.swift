import CryptoKit
import Foundation
import Network

/// OAuth 2.0 authorization code flow with PKCE for a public (secret-less) desktop client,
/// following Microsoft's identity platform docs (checked 2026-11-30):
/// system browser + http://localhost redirect (port ignored for matching), PKCE S256.
public struct OAuthProvider: Sendable, Equatable {
    public var name: String
    public var clientID: String
    public var authorizeURL: URL
    public var tokenURL: URL
    public var scopes: [String]
    /// Google gives desktop clients a "secret" that its own docs say is not confidential
    /// ("Desktop apps are public clients and cannot keep secrets"). Sent with token requests when
    /// set; PKCE is what protects the flow.
    public var clientSecret: String? = nil
    /// Extra query items for the sign-in page.
    public var authorizeExtras: [String: String] = [:]
    /// Microsoft wants the scopes repeated on token requests; Google lists no such parameter.
    public var scopeOnTokenRequests = true
    /// The redirect the provider accepts for a local receiver on `port`.
    public var loopbackRedirect: @Sendable (UInt16) -> String = { "http://localhost:\($0)/" }

    public static func == (a: OAuthProvider, b: OAuthProvider) -> Bool {
        a.name == b.name && a.clientID == b.clientID && a.authorizeURL == b.authorizeURL && a.tokenURL == b.tokenURL
            && a.scopes == b.scopes && a.clientSecret == b.clientSecret
    }

    /// Gmail and Google Workspace. Endpoints, loopback form, PKCE and the mail scope are from
    /// Google's "OAuth 2.0 for iOS & Desktop Apps" and "OAuth 2.0 Mechanism" (IMAP) pages, read
    /// 2026-12-01: redirect `http://127.0.0.1:port` with no path; `prompt=consent` so a refresh
    /// token is issued every time. While the Google Cloud project is in "Testing", refresh tokens
    /// expire after 7 days and only listed test users can sign in.
    public static func google(clientID: String, clientSecret: String?) -> OAuthProvider {
        OAuthProvider(
            name: "Google",
            clientID: clientID,
            authorizeURL: URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!,
            tokenURL: URL(string: "https://oauth2.googleapis.com/token")!,
            scopes: ["https://mail.google.com/"],
            clientSecret: clientSecret,
            authorizeExtras: ["access_type": "offline", "prompt": "consent"],
            scopeOnTokenRequests: false,
            loopbackRedirect: { "http://127.0.0.1:\($0)" }
        )
    }

    /// Microsoft personal (Outlook.com) and work/school (Microsoft 365) accounts: tenant `common`.
    public static func microsoft(clientID: String) -> OAuthProvider {
        OAuthProvider(
            name: "Microsoft",
            clientID: clientID,
            authorizeURL: URL(string: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize")!,
            tokenURL: URL(string: "https://login.microsoftonline.com/common/oauth2/v2.0/token")!,
            scopes: [
                "https://outlook.office.com/IMAP.AccessAsUser.All",
                "https://outlook.office.com/SMTP.Send",
                "offline_access",
            ]
        )
    }

    public func authorizationURL(redirectURI: String, state: String, codeChallenge: String, loginHint: String?) -> URL {
        var c = URLComponents(url: authorizeURL, resolvingAgainstBaseURL: false)!
        c.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_mode", value: "query"),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ] + (loginHint.map { [URLQueryItem(name: "login_hint", value: $0)] } ?? [])
          + authorizeExtras.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return c.url!
    }
}

/// RFC 7636 PKCE.
public struct PKCE: Sendable {
    public let verifier: String
    public var challenge: String { Self.challenge(for: verifier) }

    public init(verifier: String = PKCE.randomVerifier()) { self.verifier = verifier }

    /// 32 random bytes, base64url: 43 characters, within RFC 7636's 43-128.
    public static func randomVerifier() -> String { base64URL(Data((0..<32).map { _ in UInt8.random(in: 0...255) })) }

    public static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

public struct OAuthTokens: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date

    public init(accessToken: String, refreshToken: String?, expiresAt: Date) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }
}

public struct OAuthError: Error, Equatable, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// Code exchange and refresh. Ephemeral, cookie-free session; every request is in the ledger.
public struct OAuthClient: Sendable {
    let provider: OAuthProvider
    let ledger: NetworkLedger?
    let configuration: URLSessionConfiguration

    public init(provider: OAuthProvider, ledger: NetworkLedger?, configuration: URLSessionConfiguration = .ephemeral) {
        self.provider = provider
        self.ledger = ledger
        let config = configuration
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 30
        self.configuration = config
    }

    public func exchange(code: String, verifier: String, redirectURI: String, now: Date = Date()) async throws -> OAuthTokens {
        try await tokenRequest(withClient([
            "grant_type": "authorization_code", "code": code, "redirect_uri": redirectURI, "code_verifier": verifier,
        ]), detail: "\(provider.name) sign-in: exchange code for tokens", now: now)
    }

    /// The response may carry a new refresh token; callers must store the returned value.
    public func refresh(_ refreshToken: String, now: Date = Date()) async throws -> OAuthTokens {
        var tokens = try await tokenRequest(withClient([
            "grant_type": "refresh_token", "refresh_token": refreshToken,
        ]), detail: "\(provider.name) sign-in: refresh access token", now: now)
        if tokens.refreshToken == nil { tokens.refreshToken = refreshToken }
        return tokens
    }

    /// Adds what identifies the client: its ID, the scopes where the provider wants them, the secret if it has one.
    func withClient(_ form: [String: String]) -> [String: String] {
        var form = form
        form["client_id"] = provider.clientID
        if provider.scopeOnTokenRequests { form["scope"] = provider.scopes.joined(separator: " ") }
        if let secret = provider.clientSecret, !secret.isEmpty { form["client_secret"] = secret }
        return form
    }

    func tokenRequest(_ form: [String: String], detail: String, now: Date) async throws -> OAuthTokens {
        ledger?.record(.oauth, host: provider.tokenURL.host ?? "", port: 443, encrypted: true, accountID: nil, detail: detail)
        var request = URLRequest(url: provider.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.formEncode(form).utf8)
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (response as? HTTPURLResponse)?.statusCode == 200, let access = json["access_token"] as? String else {
            let reason = (json["error_description"] as? String) ?? (json["error"] as? String) ?? "status \((response as? HTTPURLResponse)?.statusCode ?? 0)"
            throw OAuthError("\(provider.name) sign-in failed: \(reason)")
        }
        let expiresIn = (json["expires_in"] as? Double) ?? Double(json["expires_in"] as? String ?? "") ?? 3600
        return OAuthTokens(accessToken: access, refreshToken: json["refresh_token"] as? String,
                           expiresAt: now.addingTimeInterval(expiresIn))
    }

    static func formEncode(_ form: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return form.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
    }
}

/// Receives the browser's redirect on http://localhost:<random port>. Listens on 127.0.0.1
/// only (never on the network), accepts one request, checks `state`, then closes.
public final class LoopbackReceiver: @unchecked Sendable {
    public private(set) var port: UInt16 = 0
    public var redirectURI: String { "http://localhost:\(port)/" }
    private let listener: NWListener
    private let queue = DispatchQueue(label: "spider.oauth.loopback")
    private var continuation: CheckedContinuation<String, Error>?
    private var finished = false
    private let expectedState: String

    public init(expectedState: String) throws {
        self.expectedState = expectedState
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        parameters.acceptLocalOnly = true
        listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        // Written once on the listener queue before `ready` is signalled, read after the wait.
        nonisolated(unsafe) var failure: Error?
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: ready.signal()
            case .failed(let error): failure = error; ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 5)
        guard failure == nil, let port = listener.port?.rawValue else {
            listener.cancel()
            throw OAuthError("Could not open the local sign-in receiver: \(failure.map { "\($0)" } ?? "timeout")")
        }
        self.port = port
    }

    /// Waits for the redirect and returns the authorization code.
    public func waitForCode(timeout: Duration = .seconds(300)) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { try await withCheckedThrowingContinuation { c in self.queue.async { self.continuation = c } } }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw OAuthError("Sign-in timed out.")
            }
            defer { group.cancelAll(); self.stop() }
            return try await group.next()!
        }
    }

    public func stop() {
        queue.async {
            self.listener.cancel()
            if !self.finished { self.finished = true; self.continuation?.resume(throwing: CancellationError()) }
        }
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self else { return }
            let result = Self.parse(request: data.flatMap { String(data: $0, encoding: .utf8) } ?? "", expectedState: self.expectedState)
            let page = switch result {
            case .success: "Signed in. You can close this tab and return to Spider Mail."
            case .failure(let error): "Sign-in did not complete: \(Self.htmlEscaped(error.description)). You can close this tab."
            }
            let body = Data("<!doctype html><meta charset=utf-8><title>Spider Mail</title><p style=\"font:16px -apple-system,sans-serif;margin:40px\">\(page)</p>".utf8)
            let head = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
            // Only the first well-formed redirect counts; anything else gets the page but not the code.
            guard !self.finished else { return }
            if case .success(let code) = result {
                self.finished = true
                self.continuation?.resume(returning: code)
            } else if case .failure(let error) = result, error.description != "not a sign-in redirect" {
                self.finished = true
                self.continuation?.resume(throwing: error)
            }
        }
    }

    /// Parses "GET /?code=...&state=... HTTP/1.1".
    static func parse(request: String, expectedState: String) -> Result<String, OAuthError> {
        let line = request.split(separator: "\r\n").first ?? ""
        let parts = line.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET", let url = URLComponents(string: "http://localhost" + parts[1]) else {
            return .failure(OAuthError("not a sign-in redirect"))
        }
        let items = Dictionary((url.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        guard items["code"] != nil || items["error"] != nil else { return .failure(OAuthError("not a sign-in redirect")) }
        // State first: only the sign-in we started may end it, with a code or with an error.
        // Anything else on this port (another local page probing it) is ignored.
        guard items["state"] == expectedState else { return .failure(OAuthError("not a sign-in redirect")) }
        if let error = items["error"] {
            return .failure(OAuthError(items["error_description"] ?? error))
        }
        guard let code = items["code"] else { return .failure(OAuthError("not a sign-in redirect")) }
        return .success(code)
    }

    static func htmlEscaped(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// Hands out a valid access token, refreshing it shortly before it expires. New tokens
/// (refresh tokens rotate) are passed to `onRefresh` so the app can store them in the Keychain.
public actor AccessTokenProvider {
    private var tokens: OAuthTokens
    private let client: OAuthClient
    private let onRefresh: @Sendable (OAuthTokens) -> Void
    private var refreshing: Task<OAuthTokens, Error>?

    public init(tokens: OAuthTokens, client: OAuthClient, onRefresh: @escaping @Sendable (OAuthTokens) -> Void) {
        self.tokens = tokens
        self.client = client
        self.onRefresh = onRefresh
    }

    public func accessToken(now: Date = Date()) async throws -> String {
        if tokens.expiresAt.timeIntervalSince(now) > 300 { return tokens.accessToken }
        if let refreshing { return try await refreshing.value.accessToken }  // one refresh at a time
        guard let refreshToken = tokens.refreshToken else {
            throw OAuthError("Signed out: please sign in to your account again.")
        }
        let task = Task { try await client.refresh(refreshToken, now: now) }
        refreshing = task
        defer { refreshing = nil }
        let fresh = try await task.value
        tokens = fresh
        onRefresh(fresh)
        return fresh.accessToken
    }
}

/// How an account signs in to IMAP and SMTP.
public enum MailCredential: Sendable {
    case password(String)
    /// XOAUTH2 with a token from the provider (refreshed as needed).
    case oauth(AccessTokenProvider)
}
