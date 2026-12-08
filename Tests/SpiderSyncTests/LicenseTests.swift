import CryptoKit
import Foundation
import Testing
@testable import SpiderSync

@Suite struct LicenseTests {
    let signer = Curve25519.Signing.PrivateKey()
    var publicHex: String { signer.publicKey.rawRepresentation.map { String(format: "%02x", $0) }.joined() }

    func b64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    func key(_ json: String, signedBy key: Curve25519.Signing.PrivateKey? = nil) throws -> String {
        let payload = Data(json.utf8)
        let signature = try (key ?? signer).signature(for: payload)
        return License.prefix + b64url(payload) + "." + b64url(signature)
    }

    @Test func aSignedKeyIsAccepted() throws {
        let k = try key(#"{"v":1,"txn":"txn_01abc","at":"2026-12-08"}"#)
        #expect(License.verify(k, publicKeyHex: publicHex) == License.Info(v: 1, txn: "txn_01abc", at: "2026-12-08"))
    }

    @Test func pastedWithSpacesAndLineBreaksStillWorks() throws {
        let k = try key(#"{"v":1,"txn":"txn_01abc","at":"2026-12-08"}"#)
        let broken = "  " + k.prefix(20) + "\n " + k.dropFirst(20) + " \n"
        #expect(License.verify(broken, publicKeyHex: publicHex) != nil)
    }

    @Test func aKeySignedBySomeoneElseIsRefused() throws {
        let k = try key(#"{"v":1,"txn":"txn_01abc","at":"2026-12-08"}"#, signedBy: Curve25519.Signing.PrivateKey())
        #expect(License.verify(k, publicKeyHex: publicHex) == nil)
    }

    @Test func aChangedPayloadIsRefused() throws {
        let k = try key(#"{"v":1,"txn":"txn_01abc","at":"2026-12-08"}"#)
        let signature = k.split(separator: ".")[1]
        let forged = License.prefix + b64url(Data(#"{"v":1,"txn":"txn_other","at":"2026-12-08"}"#.utf8)) + "." + signature
        #expect(License.verify(forged, publicKeyHex: publicHex) == nil)
    }

    @Test func junkAndOtherVersionsAreRefused() throws {
        #expect(License.verify("", publicKeyHex: publicHex) == nil)
        #expect(License.verify("SM1-abc", publicKeyHex: publicHex) == nil)
        #expect(License.verify("SM1-.", publicKeyHex: publicHex) == nil)
        #expect(License.verify(try key(#"{"v":2,"txn":"txn_01abc","at":"2026-12-08"}"#), publicKeyHex: publicHex) == nil)
        #expect(License.verify(try key(#"{"v":1,"txn":"","at":"2026-12-08"}"#), publicKeyHex: publicHex) == nil)
        #expect(License.verify(try key(#"{"v":1,"txn":"txn_01abc","at":"2026-12-08"}"#), publicKeyHex: "zz") == nil)
    }

    @Test func aBuildWithoutAPublicKeyNeedsNoLicence() {
        #expect(License.state(key: nil, firstLaunch: .distantPast, publicKeyHex: nil) == .notRequired)
        #expect(License.state(key: nil, firstLaunch: .distantPast, publicKeyHex: "") == .notRequired)
    }

    @Test func theTrialCountsDownAndEnds() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func state(afterDays d: Double) -> License.State {
            License.state(key: nil, firstLaunch: start, now: start.addingTimeInterval(d * 86_400), publicKeyHex: publicHex)
        }
        #expect(state(afterDays: 0) == .trial(daysLeft: 7))
        #expect(state(afterDays: 0.5) == .trial(daysLeft: 7))
        #expect(state(afterDays: 6.5) == .trial(daysLeft: 1))
        #expect(state(afterDays: 7) == .expired)
        #expect(state(afterDays: 30) == .expired)
        // First launch "in the future": the clock was moved. The trial starts now, it is not extended.
        #expect(state(afterDays: -3) == .trial(daysLeft: 7))
    }

    @Test func aValidKeyWinsOverAnEndedTrial() throws {
        let k = try key(#"{"v":1,"txn":"txn_01abc","at":"2026-12-08"}"#)
        #expect(License.state(key: k, firstLaunch: .distantPast, publicKeyHex: publicHex)
                == .licensed(License.Info(v: 1, txn: "txn_01abc", at: "2026-12-08")))
        #expect(License.state(key: "SM1-nonsense.nonsense", firstLaunch: .distantPast, publicKeyHex: publicHex) == .expired)
    }

    /// A key made the website's way (web/lib/license.ts, Node's Ed25519) must verify here.
    /// Runs only when both variables are set: SPIDER_LICENSE_CHECK_KEY and SPIDER_LICENSE_CHECK_PUBLIC.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SPIDER_LICENSE_CHECK_KEY"] != nil))
    func aKeyFromTheWebsiteVerifies() {
        let env = ProcessInfo.processInfo.environment
        let info = License.verify(env["SPIDER_LICENSE_CHECK_KEY"] ?? "", publicKeyHex: env["SPIDER_LICENSE_CHECK_PUBLIC"] ?? "")
        #expect(info?.v == 1)
        #expect(info?.txn.hasPrefix("txn_") == true)
    }
}
