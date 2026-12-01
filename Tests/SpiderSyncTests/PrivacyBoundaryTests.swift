import Foundation
import SpiderStore
import Testing
@testable import SpiderSync

@Suite struct UnsubscribeTests {
    @Test func prefersOneClickThenEmailThenWeb() {
        let both = "<mailto:leave@list.example?subject=bye>, <https://list.example/u/abc>"
        #expect(UnsubscribeMethod.best(listUnsubscribe: both, oneClickPost: true) == .oneClick(URL(string: "https://list.example/u/abc")!))
        #expect(UnsubscribeMethod.best(listUnsubscribe: both, oneClickPost: false) == .email(to: "leave@list.example", subject: "bye", body: ""))
        #expect(UnsubscribeMethod.best(listUnsubscribe: "<https://list.example/u/abc>", oneClickPost: false)
                == .webPage(URL(string: "https://list.example/u/abc")!))
        #expect(UnsubscribeMethod.best(listUnsubscribe: "<mailto:leave@list.example>", oneClickPost: true)
                == .email(to: "leave@list.example", subject: "unsubscribe", body: ""))
    }

    @Test func oneClickNeedsHTTPS() {
        #expect(UnsubscribeMethod.best(listUnsubscribe: "<http://list.example/u>", oneClickPost: true) == .webPage(URL(string: "http://list.example/u")!))
    }

    @Test func garbageGivesNothing() {
        #expect(UnsubscribeMethod.best(listUnsubscribe: nil, oneClickPost: true) == nil)
        #expect(UnsubscribeMethod.best(listUnsubscribe: "leave@list.example", oneClickPost: false) == nil)
    }
}

/// Captures requests instead of touching the network.
final class StubProtocol: URLProtocol, @unchecked Sendable {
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

@Suite(.serialized) struct OneClickTests {
    let store: MailStore

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-ledger-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
        StubProtocol.requests = []
        StubProtocol.status = 200
    }

    func unsubscriber() -> OneClickUnsubscriber {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return OneClickUnsubscriber(ledger: NetworkLedger(store: store), configuration: config)
    }

    @Test func postsOneClickBodyWithoutCookiesAndRecordsIt() async throws {
        try await unsubscriber().unsubscribe(URL(string: "https://list.example/u/abc")!, accountID: "acct")
        let request = try #require(StubProtocol.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.httpBody == Data("List-Unsubscribe=One-Click".utf8))
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)

        let events = try store.networkEvents()
        #expect(events.map(\.kind) == ["unsubscribe"])
        #expect(events.first?.host == "list.example")
        #expect(events.first?.encrypted == true)
    }

    @Test func errorStatusThrowsAndPlainHTTPIsRefused() async throws {
        StubProtocol.status = 500
        await #expect(throws: OneClickUnsubscriber.Failed.self) {
            try await unsubscriber().unsubscribe(URL(string: "https://list.example/u")!, accountID: nil)
        }
        await #expect(throws: OneClickUnsubscriber.Failed.self) {
            try await unsubscriber().unsubscribe(URL(string: "http://list.example/u")!, accountID: nil)
        }
        #expect(StubProtocol.requests.count == 1)  // the http one never left
    }

    @Test func destinationsSummary() throws {
        let ledger = NetworkLedger(store: store)
        ledger.record(.imap, endpoint: .init(host: "IMAP.example.com", port: 993, security: .implicitTLS), accountID: "a", detail: "x")
        ledger.record(.imapPush, endpoint: .init(host: "imap.example.com", port: 993, security: .implicitTLS), accountID: "a", detail: "y")
        ledger.record(.smtp, endpoint: .init(host: "127.0.0.1", port: 3025, security: .plainText), accountID: "a", detail: "z")
        let d = try store.networkDestinations()
        #expect(Set(d.map(\.host)) == ["imap.example.com", "127.0.0.1"])
        #expect(d.first { $0.host == "imap.example.com" }?.kinds == ["imap", "imapPush"])
        #expect(d.first { $0.host == "127.0.0.1" }?.allEncrypted == false)
    }
}

/// Fails the build when networking or analytics code appears outside the files that record
/// to the network ledger. This is what keeps the ledger complete as the code grows.
@Suite struct NetworkBoundaryTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// API -> the only files allowed to use it (each records to the ledger).
    static let allowlist: [String: Set<String>] = [
        // AnthropicProvider.swift: AI calls to the provider the user chose; each is recorded (kind "ai").
        // UpdateCheck.swift: one GET of the site's release list, only when the user asks (kind "update").
        "URLSession": ["Sources/SpiderSync/Unsubscribe.swift", "Sources/SpiderSync/OAuth.swift", "Sources/SpiderAI/AnthropicProvider.swift",
                       "Sources/SpiderSync/UpdateCheck.swift"],
        "IMAPServer(": ["Sources/SpiderSync/SwiftMailIMAPSession.swift"],
        "SMTPServer(": ["Sources/SpiderSync/SwiftMailSMTPTransport.swift"],
        "WKWebView(": ["App/SpiderMail/Views/MessageWebView.swift"],
        // AttachmentFiles.swift: opens local files it wrote itself (checked), never a URL.
        "NSWorkspace.shared.open": ["App/SpiderMail/BrowserHandoff.swift", "App/SpiderMail/AttachmentFiles.swift"],
        // OAuth.swift: the sign-in redirect receiver, bound to 127.0.0.1 only (inbound, local).
        "NWConnection": ["Sources/SpiderSync/OAuth.swift"], "NWListener": ["Sources/SpiderSync/OAuth.swift"], "NWBrowser": [], "CFSocket": [], "CFStream": [],
        "NSURLConnection": [], "ClientBootstrap": [], "getaddrinfo": [], "contentsOf: URL(string": [],
        "URLRequest": ["Sources/SpiderSync/Unsubscribe.swift", "Sources/SpiderSync/OAuth.swift", "Sources/SpiderAI/AnthropicProvider.swift",
                       "Sources/SpiderSync/UpdateCheck.swift"],
        "WKWebView": ["App/SpiderMail/Views/MessageWebView.swift"],
        // ConnectivityWatcher.swift: watches whether a network exists; it connects to nothing.
        "NWPathMonitor": ["App/SpiderMail/ConnectivityWatcher.swift"],
        "import Network": ["Sources/SpiderSync/OAuth.swift", "App/SpiderMail/ConnectivityWatcher.swift"],
        // RootView.swift: Quick Look of an attachment copy; AppModel refuses web and program files first.
        "quickLookPreview": ["App/SpiderMail/Views/RootView.swift"], "QLPreview": [],
        // Only the adapters and the offline MIME readers may see SwiftMail.
        "import SwiftMail": ["Sources/SpiderSync/SwiftMailIMAPSession.swift", "Sources/SpiderSync/SwiftMailSMTPTransport.swift",
                             "Sources/SpiderSync/InlineImages.swift", "Sources/SpiderSync/CalendarInvite.swift",
                             "Sources/SpiderSync/AccountSyncer.swift", "Sources/SpiderSync/ComposeFactory.swift",
                             "Sources/SpiderSync/Attachments.swift"],
        // Ways to reach the network (or start something that does) that nothing uses today.
        "NSSharingService": [], "openURL": [], "Link(destination": [], "AsyncImage": [], "ASWebAuthenticationSession": [],
        "SFSafari": [], "Process(": [], "NSTask": [], "socket(": [], "NetService": [], "import CloudKit": [], "import NIO": [],
        "NSWorkspace.shared.openApplication": [], "URLCache.shared": [], "HTTPCookieStorage.shared": [], "AVPlayer": [],
        "MKMapView": [], "NSAppleScript": [], "NSUserScriptTask": [], "NSXPCConnection": [], "CFNetwork": [], "nw_connection": [],
    ]

    static let bannedModules = ["Firebase", "Sentry", "Mixpanel", "Amplitude", "Segment", "TelemetryDeck", "Bugsnag",
                                "Crashlytics", "AppCenter", "Countly", "Matomo", "PostHog", "Datadog", "NewRelic"]

    static func sourceFiles() throws -> [(path: String, text: String)] {
        var files: [(String, String)] = []
        for dir in ["Sources", "App/SpiderMail"] {
            let base = root.appendingPathComponent(dir)
            guard let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walker where url.pathExtension == "swift" {
                let relative = String(url.path.dropFirst(root.path.count + 1))
                files.append((relative, try String(contentsOf: url, encoding: .utf8)))
            }
        }
        return files
    }

    @Test func networkingOnlyInLedgerRecordingFiles() throws {
        let files = try Self.sourceFiles()
        #expect(files.count > 20, "source scan found too few files; is the root path right?")
        var violations: [String] = []
        for (path, text) in files {
            let code = text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            for (api, allowed) in Self.allowlist where code.contains(api) && !allowed.contains(path) {
                violations.append("\(path) uses \(api)")
            }
        }
        #expect(violations.isEmpty, "Networking outside the ledger boundary:\n\(violations.joined(separator: "\n"))")
    }

    @Test func noAnalyticsOrCrashReporting() throws {
        var violations: [String] = []
        for (path, text) in try Self.sourceFiles() {
            for module in Self.bannedModules where text.contains("import \(module)") { violations.append("\(path) imports \(module)") }
        }
        let resolved = try String(contentsOf: Self.root.appendingPathComponent("Package.resolved"), encoding: .utf8).lowercased()
        for module in Self.bannedModules where resolved.contains("\"\(module.lowercased())") { violations.append("Package.resolved has \(module)") }
        #expect(violations.isEmpty, "\(violations)")
    }
}
