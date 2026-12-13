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

    @Test func originReadsMailedBySignedByAndTheChecker() {
        let m = raw(["Authentication-Results: mx.google.com;\r\n       dkim=pass header.i=@papier.example header.s=s1;\r\n       spf=pass (google.com: domain of bounce@mail.papier.example designates 1.2.3.4 as permitted sender) smtp.mailfrom=bounce@mail.papier.example;\r\n       dmarc=pass header.from=papier.example"])
        #expect(SenderVerification.origin(rawMessage: m)
                == .init(mailedBy: "mail.papier.example", signedBy: "papier.example", checkedBy: "mx.google.com"))
    }

    @Test func originShowsNothingForFailuresOrPlantedText() {
        // Failed checks name no domain; words inside a comment are not results.
        let failed = raw(["Authentication-Results: mx.example.net; spf=fail smtp.mailfrom=evil.example; dkim=fail header.d=evil.example"])
        #expect(SenderVerification.origin(rawMessage: failed) == .init(mailedBy: nil, signedBy: nil, checkedBy: "mx.example.net"))
        let planted = raw(["Authentication-Results: mx.example.net; spf=none (dkim=pass header.d=bank.example) smtp.mailfrom=x.example"])
        #expect(SenderVerification.origin(rawMessage: planted).signedBy == nil)
        #expect(SenderVerification.origin(rawMessage: raw([])) == .init())  // the one in the body is not a header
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

/// Headers a sender can shape must not read as a pass.
@Suite struct SenderVerificationForgeryTests {
    func verified(_ header: String, from: String = "news@bank.example") -> Bool {
        let raw = "Authentication-Results: \(header)\r\nFrom: \(from)\r\nSubject: x\r\n\r\nbody"
        return SenderVerification.isAuthenticated(rawMessage: Data(raw.utf8), fromAddress: from)
    }

    @Test func realProviderHeadersStillPass() {
        #expect(verified("mx.google.com; dkim=pass header.i=@bank.example header.s=s1 header.b=abc; spf=pass (google.com: domain of x@bank.example designates 1.2.3.4 as permitted sender) smtp.mailfrom=x@bank.example; dmarc=pass (p=REJECT sp=REJECT dis=NONE) header.from=bank.example"))
        #expect(verified("spf=pass (sender IP is 1.2.3.4) smtp.mailfrom=bank.example; dkim=pass (signature was verified) header.d=bank.example;dmarc=pass action=none header.from=bank.example;compauth=pass reason=100".replacingOccurrences(of: "spf=pass", with: "mx.outlook.example; spf=pass", options: .anchored)))
        #expect(verified("mx.example; dkim = pass header.d = mail.bank.example"))
    }

    @Test func plantedWordsDoNotPass() {
        // The envelope sender is the attacker's to choose, and providers echo it.
        #expect(!verified(#"mx.example; spf=pass smtp.mailfrom="x dmarc=pass header.from=bank.example"@evil.example; dmarc=fail header.from=bank.example"#))
        #expect(!verified("mx.example; spf=pass (dmarc=pass header.from=bank.example) smtp.mailfrom=evil.example"))
        #expect(!verified("mx.example; spf=pass smtp.mailfrom=dmarc=pass@evil.example; dkim=fail header.d=bank.example"))
        #expect(!verified("mx.example; x-dmarc=pass header.from=bank.example"))
        #expect(!verified("mx.example; spf=pass smtp.mailfrom=xdmarc=pass.header.from=bank.example"))
        // A pass for another domain proves nothing about this From.
        #expect(!verified("mx.example; dmarc=pass header.from=evil.example"))
        #expect(!verified("mx.example; dmarc=pass"))
        // DMARC failed: a DKIM pass must not rescue it.
        #expect(!verified("mx.example; dkim=pass header.d=bank.example; dmarc=fail header.from=bank.example"))
        #expect(!verified("mx.example; dkim=pass (unclosed header.d=bank.example"))
    }

    @Test func imagesLoadOnTheirOwnOnlyForAuthenticatedMail() {
        typealias P = ImagePolicy
        #expect(P.decide(senderAllowed: false, loadVerified: false, authenticated: true) == .blocked)     // the default
        #expect(P.decide(senderAllowed: false, loadVerified: true, authenticated: true) == .loadVerified)
        #expect(P.decide(senderAllowed: false, loadVerified: true, authenticated: false) == .blocked)     // forged or unsigned
        #expect(P.decide(senderAllowed: true, loadVerified: false, authenticated: true) == .loadForSender)
        #expect(P.decide(senderAllowed: true, loadVerified: true, authenticated: true) == .loadForSender)
        #expect(P.decide(senderAllowed: true, loadVerified: true, authenticated: false) == .senderNotVerified)
    }
}
