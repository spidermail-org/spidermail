import Foundation
import SpiderNet
import SpiderPrivacy
import SpiderStore
import Testing

/// Its own stub: suites run in parallel and must not share static state.
final class LogoStubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var requests: [URLRequest] = []
    nonisolated(unsafe) static var body = Data()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: [:])!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite(.serialized) struct BrandLogoTests {
    static let pem = try! Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/vmc/duolingo.pem"))
    static let valid = Date(timeIntervalSince1970: 1_797_000_000)  // 2026-12-11, inside the fixture's validity

    let store: MailStore
    let ledger: NetworkLedger

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-logo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
        ledger = NetworkLedger(store: store)
        LogoStubProtocol.requests = []
        LogoStubProtocol.body = Self.pem
    }

    func fetcher(records: [String: [String]]) -> BrandLogoFetcher {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LogoStubProtocol.self]
        return BrandLogoFetcher(ledger: ledger, http: LedgeredHTTP(ledger: ledger, configuration: config),
                                resolve: { name in records[name] ?? [] })
    }

    @Test func aSubdomainFindsTheParentsLogoAndEveryStepIsInTheLedger() async throws {
        let f = fetcher(records: ["default._bimi.duolingo.com": ["v=BIMI1; l=https://cdn.example/l.svg; a=https://cdn.example/duo.pem"]])
        let svg = try #require(await f.logoSVG(for: "mail.duolingo.com", at: Self.valid))
        #expect(String(decoding: svg, as: UTF8.self).contains("<svg"))
        // Only the certificate is downloaded, never the l= file, with no cookie.
        #expect(LogoStubProtocol.requests.map { $0.url?.absoluteString } == ["https://cdn.example/duo.pem"])
        #expect(LogoStubProtocol.requests.first?.value(forHTTPHeaderField: "Cookie") == nil)
        let events = try store.networkEvents()
        #expect(events.allSatisfy { $0.kind == "logo" })
        #expect(Set(events.map(\.host)) == ["dns", "cdn.example"])
        #expect(events.filter { $0.host == "dns" }.count == 2)  // the subdomain, then its parent
    }

    @Test func noRecordMeansNoDownload() async throws {
        #expect(await fetcher(records: [:]).logoSVG(for: "quiet.example", at: Self.valid) == nil)
        #expect(LogoStubProtocol.requests.isEmpty)
    }

    @Test func aCertificateForAnotherDomainShowsNothing() async throws {
        // A look-alike domain pointing at someone else's certificate.
        let f = fetcher(records: ["default._bimi.duo1ingo.example": ["v=BIMI1; a=https://cdn.example/duo.pem"]])
        #expect(await f.logoSVG(for: "duo1ingo.example", at: Self.valid) == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SPIDER_LIVE_DNS"] != nil))
    func liveDNSAnswersWithARecord() async {
        let records = await DNSText.records(for: "default._bimi.duolingo.com")
        #expect(records.contains { MarkCertificate.certificateURL(inRecord: $0) != nil })
        #expect(await DNSText.records(for: "default._bimi.no-such-name-\(UUID().uuidString.prefix(8)).example").isEmpty)
    }
}
