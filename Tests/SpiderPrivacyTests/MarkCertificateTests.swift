import Foundation
import Testing
@testable import SpiderPrivacy

/// The fixture is Duolingo's public mark certificate chain as served on 2026-12-11 (leaf valid
/// 2026-08-26 to 2027-09-26), so the checks run against a fixed date.
@Suite struct MarkCertificateTests {
    static let pem = try! Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/vmc/duolingo.pem"))
    static let valid = Date(timeIntervalSince1970: 1_797_000_000)  // 2026-12-11

    @Test func aRealCertificateGivesItsLogo() throws {
        let svg = try MarkCertificate.logoSVG(pem: Self.pem, domain: "duolingo.com", at: Self.valid)
        #expect(String(decoding: svg, as: UTF8.self).contains("<svg"))
        // Mail from a subdomain of the certified domain shows the same logo.
        #expect(try MarkCertificate.logoSVG(pem: Self.pem, domain: "mail.duolingo.com", at: Self.valid) == svg)
    }

    @Test func anotherDomainGetsNothing() {
        #expect(throws: MarkCertificate.Failure.wrongDomain) {
            try MarkCertificate.logoSVG(pem: Self.pem, domain: "duolingo.com.evil.example", at: Self.valid)
        }
        #expect(throws: MarkCertificate.Failure.wrongDomain) {
            try MarkCertificate.logoSVG(pem: Self.pem, domain: "notduolingo.com", at: Self.valid)
        }
    }

    @Test func anExpiredCertificateIsRefused() {
        #expect(throws: MarkCertificate.Failure.invalidChain) {
            try MarkCertificate.logoSVG(pem: Self.pem, domain: "duolingo.com", at: Date(timeIntervalSince1970: 1_900_000_000))
        }
    }

    @Test func aChainWithoutAPinnedRootIsRefused() throws {
        // Leaf and intermediate only: the root we pin is gone, so nothing anchors the chain.
        let blocks = String(decoding: Self.pem, as: UTF8.self).components(separatedBy: "-----END CERTIFICATE-----")
        let cut = Data((blocks.prefix(2).joined(separator: "-----END CERTIFICATE-----") + "-----END CERTIFICATE-----\n").utf8)
        #expect(throws: MarkCertificate.Failure.untrustedRoot) {
            try MarkCertificate.logoSVG(pem: cut, domain: "duolingo.com", at: Self.valid)
        }
        #expect(throws: MarkCertificate.Failure.unreadable) {
            try MarkCertificate.logoSVG(pem: Data("not a certificate".utf8), domain: "duolingo.com", at: Self.valid)
        }
    }

    @Test func recordsGiveOnlyHttpsCertificateAddresses() {
        #expect(MarkCertificate.certificateURL(inRecord: "v=BIMI1; l=https://a.example/l.svg; a=https://a.example/c.pem;")?.absoluteString
                == "https://a.example/c.pem")
        #expect(MarkCertificate.certificateURL(inRecord: "v=BIMI1;l=https://a.example/l.svg;a=") == nil)       // logo without a certificate
        #expect(MarkCertificate.certificateURL(inRecord: "v=BIMI1; a=http://a.example/c.pem") == nil)          // not https
        #expect(MarkCertificate.certificateURL(inRecord: "v=spf1 include:a.example; a=https://a.example/c.pem") == nil)
    }

    @Test func unsafeDrawingsAreRefused() {
        func svg(_ inner: String) -> Data { Data("<svg xmlns=\"http://www.w3.org/2000/svg\">\(inner)</svg>".utf8) }
        #expect(MarkCertificate.isSafeSVG(svg("<circle r=\"4\" fill=\"url(#g)\"/>")))
        for bad in ["<script>x()</script>", "<image href=\"https://t.example/p.png\"/>", "<circle onload=\"x()\"/>",
                    "<rect fill=\"url(https://t.example/a)\"/>", "<foreignObject/>", "<use xlink:href=\"https://t.example/a.svg#x\"/>",
                    "<path style=\"fill:url( 'https://t.example')\"/>", "<g HREF = 'https://t.example'/>"] {
            #expect(!MarkCertificate.isSafeSVG(svg(bad)), "\(bad)")
        }
        #expect(!MarkCertificate.isSafeSVG(Data("plain text".utf8)))
    }
}
