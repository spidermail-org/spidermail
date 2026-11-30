import Foundation
import Testing
@testable import SpiderPrivacy

@Suite struct SenderVerificationTests {
    func raw(_ headers: [String], from: String = "news@papier.example") -> Data {
        Data((headers + ["From: Papier <\(from)>", "Subject: Winter issue", "", "Body", "Authentication-Results: x; dmarc=pass"])
            .joined(separator: "\r\n").utf8)
    }

    @Test func gmailStyleDmarcPass() {
        let m = raw(["Authentication-Results: mx.google.com;\r\n       dkim=pass header.i=@papier.example header.s=s1;\r\n       spf=pass smtp.mailfrom=bounce@mail.papier.example;\r\n       dmarc=pass (p=NONE sp=NONE dis=NONE) header.from=papier.example"])
        #expect(SenderVerification.isAuthenticated(rawMessage: m, fromAddress: "news@papier.example"))
    }

    @Test func dmarcForAnotherDomainDoesNotCount() {
        let m = raw(["Authentication-Results: mx.google.com; dmarc=pass header.from=evil.example"])
        #expect(!SenderVerification.isAuthenticated(rawMessage: m, fromAddress: "news@papier.example"))
    }

    @Test func failuresAndMissingHeaders() {
        #expect(!SenderVerification.isAuthenticated(rawMessage: raw(["Authentication-Results: mx.google.com; dmarc=fail header.from=papier.example"]), fromAddress: "news@papier.example"))
        #expect(!SenderVerification.isAuthenticated(rawMessage: raw([]), fromAddress: "news@papier.example"))  // only in the body
        #expect(!SenderVerification.isAuthenticated(rawMessage: raw(["Received: from x"]), fromAddress: ""))
    }

    @Test func onlyTheTopmostResultCounts() {
        // The provider's verdict is on top; a forged "pass" further down proves nothing.
        let m = raw(["Authentication-Results: mx.google.com; dmarc=fail header.from=papier.example",
                     "Authentication-Results: forged.example; dmarc=pass header.from=papier.example"])
        #expect(!SenderVerification.isAuthenticated(rawMessage: m, fromAddress: "news@papier.example"))
    }

    @Test func alignedDkimWithoutDmarc() {
        #expect(SenderVerification.isAuthenticated(rawMessage: raw(["Authentication-Results: mx.example; dkim=pass header.d=mail.papier.example"]), fromAddress: "news@papier.example"))
        #expect(!SenderVerification.isAuthenticated(rawMessage: raw(["Authentication-Results: mx.example; dkim=pass header.d=bulkmailer.example"]), fromAddress: "news@papier.example"))
        #expect(!SenderVerification.isAuthenticated(rawMessage: raw(["Authentication-Results: mx.example; dkim=pass header.d=example"]), fromAddress: "news@papier.example"))
    }
}
