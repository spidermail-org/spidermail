import Foundation
import Testing
@testable import SpiderNet
@testable import SpiderSync

@Suite(.serialized) struct OAuthTests {
    let provider = OAuthProvider.microsoft(clientID: "test-client-id")

    init() {
        OAuthStubProtocol.requests = []
        OAuthStubProtocol.status = 200
        OAuthStubProtocol.responseBody = Data()
    }

    func client() -> OAuthClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OAuthStubProtocol.self]
        return OAuthClient(provider: provider, ledger: nil, configuration: config)
    }

    @Test func pkceMatchesRFC7636Example() {
        #expect(PKCE.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let v = PKCE().verifier
        #expect(v.count == 43)
        #expect(!v.contains("=") && !v.contains("+") && !v.contains("/"))
    }

    @Test func authorizationURLCarriesPKCEAndScopes() throws {
        let url = provider.authorizationURL(redirectURI: "http://localhost:51234/", state: "s1", codeChallenge: "ch", loginHint: "a@outlook.com")
        let items = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(url.host == "login.microsoftonline.com")
        #expect(url.path == "/common/oauth2/v2.0/authorize")
        #expect(items["code_challenge_method"] == "S256")
        #expect(items["code_challenge"] == "ch")
        #expect(items["redirect_uri"] == "http://localhost:51234/")
        #expect(items["scope"] == "https://outlook.office.com/IMAP.AccessAsUser.All https://outlook.office.com/SMTP.Send offline_access")
        #expect(items["login_hint"] == "a@outlook.com")
        #expect(items["client_secret"] == nil)
    }

    @Test func redirectParsing() {
        #expect(LoopbackReceiver.parse(request: "GET /?code=abc&state=s1 HTTP/1.1\r\nHost: localhost\r\n\r\n", expectedState: "s1") == .success("abc"))
        // Only a request carrying this sign-in's state can end it, with a code or with an error.
        // Anything else (another local page poking the port) is ignored and sign-in keeps waiting.
        let ignored = Result<String, OAuthError>.failure(OAuthError("not a sign-in redirect"))
        #expect(LoopbackReceiver.parse(request: "GET /?code=abc&state=evil HTTP/1.1\r\n", expectedState: "s1") == ignored)
        #expect(LoopbackReceiver.parse(request: "GET /?error=access_denied&error_description=User%20cancelled HTTP/1.1\r\n", expectedState: "s1") == ignored)
        #expect(LoopbackReceiver.parse(request: "GET /?error=access_denied&error_description=User%20cancelled&state=s1 HTTP/1.1\r\n", expectedState: "s1")
                == .failure(OAuthError("User cancelled")))
        #expect(LoopbackReceiver.htmlEscaped("<script>alert(1)</script> & \"x\"") == "&lt;script&gt;alert(1)&lt;/script&gt; &amp; &quot;x&quot;")
        #expect(LoopbackReceiver.parse(request: "GET /favicon.ico HTTP/1.1\r\n", expectedState: "s1") == .failure(OAuthError("not a sign-in redirect")))
    }

    @Test func loopbackReceiverEndToEnd() async throws {
        let receiver = try LoopbackReceiver(expectedState: "s1")
        #expect(receiver.port > 0)
        #expect(receiver.redirectURI == "http://localhost:\(receiver.port)/")
        async let code = receiver.waitForCode(timeout: .seconds(10))
        try await Task.sleep(for: .milliseconds(100))
        // A stray favicon request must not end the wait; the real redirect must.
        _ = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(receiver.port)/favicon.ico")!)
        let (page, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(receiver.port)/?code=the-code&state=s1")!)
        #expect(try await code == "the-code")
        #expect(String(decoding: page, as: UTF8.self).contains("Signed in"))
    }

    /// A request with the wrong state (another local page probing the port) must neither yield
    /// a code nor end the sign-in: the real redirect that follows still completes it.
    @Test func loopbackReceiverIgnoresWrongState() async throws {
        let receiver = try LoopbackReceiver(expectedState: "s1")
        async let code = receiver.waitForCode(timeout: .seconds(10))
        try await Task.sleep(for: .milliseconds(100))
        let base = "http://127.0.0.1:\(receiver.port)/"
        _ = try? await URLSession.shared.data(from: URL(string: base + "?code=forged&state=forged")!)
        _ = try? await URLSession.shared.data(from: URL(string: base + "?error=access_denied&state=forged")!)
        _ = try? await URLSession.shared.data(from: URL(string: base + "?code=real&state=s1")!)
        let received = try await code
        #expect(received == "real")
    }

    @Test func loopbackReceiverTimesOutWithoutARedirect() async throws {
        let receiver = try LoopbackReceiver(expectedState: "s1")
        do {
            _ = try await receiver.waitForCode(timeout: .milliseconds(200))
            Issue.record("no redirect must not yield a code")
        } catch {
            #expect(error is OAuthError)
        }
    }

    @Test func exchangeSendsVerifierWithoutSecret() async throws {
        OAuthStubProtocol.responseBody = Data(#"{"access_token":"at1","refresh_token":"rt1","expires_in":3600}"#.utf8)
        let now = Date()
        let tokens = try await client().exchange(code: "c", verifier: "v", redirectURI: "http://localhost:1/", now: now)
        #expect(tokens == OAuthTokens(accessToken: "at1", refreshToken: "rt1", expiresAt: now.addingTimeInterval(3600)))
        let body = String(decoding: OAuthStubProtocol.requests.first?.httpBody ?? Data(), as: UTF8.self)
        #expect(body.contains("code_verifier=v"))
        #expect(body.contains("grant_type=authorization_code"))
        #expect(!body.contains("client_secret"))
    }

    @Test func errorResponseIsExplained() async throws {
        OAuthStubProtocol.status = 400
        OAuthStubProtocol.responseBody = Data(#"{"error":"invalid_grant","error_description":"AADSTS70008: expired"}"#.utf8)
        await #expect(throws: OAuthError("Microsoft sign-in failed: AADSTS70008: expired")) {
            _ = try await client().refresh("old")
        }
    }

    @Test func providerRefreshesOnceNearExpiryAndStoresRotatedToken() async throws {
        OAuthStubProtocol.responseBody = Data(#"{"access_token":"at2","refresh_token":"rt2","expires_in":3600}"#.utf8)
        let saved = SavedTokens()
        let now = Date()
        let provider = AccessTokenProvider(
            tokens: OAuthTokens(accessToken: "at1", refreshToken: "rt1", expiresAt: now.addingTimeInterval(3600)),
            client: client(), onRefresh: { saved.set($0) })

        #expect(try await provider.accessToken(now: now) == "at1")              // still valid: no request
        #expect(OAuthStubProtocol.requests.isEmpty)

        let soon = now.addingTimeInterval(3600 - 60)                              // inside the 5-minute margin
        async let a = provider.accessToken(now: soon)
        async let b = provider.accessToken(now: soon)
        #expect(try await [a, b] == ["at2", "at2"])
        #expect(OAuthStubProtocol.requests.count == 1)                                 // one refresh for both callers
        #expect(saved.get()?.refreshToken == "rt2")
    }

    @Test func refreshKeepsOldRefreshTokenWhenNotRotated() async throws {
        OAuthStubProtocol.responseBody = Data(#"{"access_token":"at2","expires_in":"3600"}"#.utf8)
        let tokens = try await client().refresh("rt1")
        #expect(tokens.refreshToken == "rt1")
    }
}

final class SavedTokens: @unchecked Sendable {
    private let lock = NSLock()
    private var value: OAuthTokens?
    func set(_ t: OAuthTokens) { lock.withLock { value = t } }
    func get() -> OAuthTokens? { lock.withLock { value } }
}

/// Same as StubProtocol, with its own state: suites run in parallel, and sharing one stub
/// let the OAuth and unsubscribe suites clear each other's recorded requests mid-run.
final class OAuthStubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var requests: [URLRequest] = []
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var responseBody = Data()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var r = request
        if r.httpBody == nil, let stream = r.httpBodyStream {  // URLSession moves the body into a stream
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable { let n = stream.read(&buffer, maxLength: 1024); if n <= 0 { break }; data.append(buffer, count: n) }
            stream.close()
            r.httpBody = data
        }
        Self.requests.append(r)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: [:])!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.responseBody)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite struct GoogleOAuthTests {
    let provider = OAuthProvider.google(clientID: "id-1.apps.googleusercontent.com", clientSecret: "not-a-real-secret")

    @Test func signInPageRequest() throws {
        let redirect = provider.loopbackRedirect(51234)
        #expect(redirect == "http://127.0.0.1:51234")   // Google's loopback form: the address, no path
        let url = provider.authorizationURL(redirectURI: redirect, state: "s1", codeChallenge: "ch", loginHint: "a@gmail.com")
        let items = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(url.host == "accounts.google.com" && url.path == "/o/oauth2/v2/auth")
        #expect(items["scope"] == "https://mail.google.com/" && items["code_challenge_method"] == "S256")
        #expect(items["access_type"] == "offline" && items["prompt"] == "consent" && items["state"] == "s1")
        #expect(items["client_secret"] == nil)   // never in a URL the browser sees
    }

    @Test func tokenRequestsCarryTheClientButNoScope() {
        let form = OAuthClient(provider: provider, ledger: nil).withClient(["grant_type": "refresh_token", "refresh_token": "r"])
        #expect(form["client_id"] == "id-1.apps.googleusercontent.com" && form["client_secret"] == "not-a-real-secret")
        #expect(form["scope"] == nil)
        let microsoft = OAuthClient(provider: .microsoft(clientID: "m"), ledger: nil).withClient([:])
        #expect(microsoft["scope"]?.contains("IMAP.AccessAsUser.All") == true && microsoft["client_secret"] == nil)
    }
}
