import Foundation
import SpiderStore
import Testing
@testable import SpiderSync

/// Scriptable SMTP server: each send consumes the next scripted outcome (nil = success).
actor FakeSMTP: SMTPTransport {
    var script: [SendFailure?] = []
    private(set) var delivered: [OutgoingMessage] = []
    private(set) var attempts = 0
    var delay: Duration?

    func setScript(_ s: [SendFailure?]) { script = s }
    func setDelay(_ d: Duration?) { delay = d }

    func send(_ message: OutgoingMessage) async throws {
        attempts += 1
        if let delay { try await Task.sleep(for: delay) }
        if !script.isEmpty, let failure = script.removeFirst() { throw failure }
        delivered.append(message)
    }
}

@Suite struct SendTests {
    let dir: URL
    let key = Data.randomStoreKey()
    let store: MailStore
    let imap = FakeIMAPSession()
    let smtp = FakeSMTP()
    let me = MailAddress(name: "Alice", address: "alice@spider.test")

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-send-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: key)
    }

    func syncer(saveSentCopy: Bool = true) async throws -> AccountSyncer {
        try await imap.createFolder("Sent")
        let s = AccountSyncer(accountID: "acct", store: store, session: imap, smtp: smtp, saveSentCopy: saveSentCopy)
        try await s.syncFolderList()
        return s
    }

    func message(_ subject: String = "Hello") -> OutgoingMessage {
        OutgoingMessage(from: me, to: [MailAddress(name: "Elin", address: "elin@northwind.example")], subject: subject, text: "Hi Elin")
    }

    let later = Date().addingTimeInterval(3600)

    @Test func waitsForUndoWindowThenSendsAndSavesSentCopy() async throws {
        let s = try await syncer()
        let draftID = try await s.saveDraft(message())
        _ = try await s.queueSend(message(), fromDraft: draftID, delay: 60)
        #expect(try store.drafts(accountID: "acct").isEmpty)  // the draft moved into the queue

        #expect(try await s.flushSends().sent == 0)
        #expect(await smtp.attempts == 0)

        let r = try await s.flushSends(now: later)
        #expect(r.sent == 1)
        #expect(await smtp.delivered.map(\.subject) == ["Hello"])
        #expect(await imap.sentCopies.map(\.folder) == ["Sent"])
        #expect(await imap.sentCopies.first?.message.messageID == smtp.delivered.first?.messageID)
        #expect(try store.outgoing(accountID: "acct").isEmpty)
    }

    @Test func gmailStyleAccountsSkipTheSentCopy() async throws {
        let s = try await syncer(saveSentCopy: false)
        _ = try await s.queueSend(message(), fromDraft: nil, delay: 0)
        try await s.flushSends()
        #expect(await smtp.delivered.count == 1)
        #expect(await imap.sentCopies.isEmpty)
    }

    @Test func undoSendReturnsADraftAndNothingIsSent() async throws {
        let s = try await syncer()
        let ticket = try await s.queueSend(message("Oops"), fromDraft: nil, delay: 60)
        let draftID = try #require(try await s.undoSend(ticket))
        #expect(try await s.draft(id: draftID)?.message.subject == "Oops")
        try await s.flushSends(now: later)
        #expect(await smtp.attempts == 0)
    }

    @Test func undoSendIsRefusedOnceSendingStarted() async throws {
        let s = try await syncer()
        await smtp.setDelay(.milliseconds(200))
        let ticket = try await s.queueSend(message(), fromDraft: nil, delay: 0)
        async let flush = s.flushSends()
        try await Task.sleep(for: .milliseconds(50))
        #expect(try await s.undoSend(ticket) == nil)
        #expect(try await flush.sent == 1)
    }

    @Test func retryableFailuresBackOffThenGiveUpAsDraft() async throws {
        let s = try await syncer()
        await smtp.setScript(Array(repeating: .retryable("421 try later"), count: 10))
        _ = try await s.queueSend(message("Flaky"), fromDraft: nil, delay: 0)

        var now = Date()
        for attempt in 1...AccountSyncer.maxSendAttempts {
            let r = try await s.flushSends(now: now)
            if attempt < AccountSyncer.maxSendAttempts {
                #expect(r.retrying == 1)
                // The app is told what is being retried, why and when, so it never goes quiet.
                #expect(r.retries.map(\.subject) == ["Flaky"])
                #expect(r.retries.first?.reason == "421 try later")
                #expect(r.retries.first?.nextAttempt == now.addingTimeInterval(30 * pow(2, Double(attempt - 1))))
                #expect(try await s.flushSends(now: now).sent == 0)  // not due again yet: backoff
            } else {
                #expect(r.returnedToDrafts.first?.note.contains("after 5 attempts") == true)
            }
            now = now.addingTimeInterval(3600)
        }
        #expect(await smtp.attempts == AccountSyncer.maxSendAttempts)
        #expect(try store.drafts(accountID: "acct").count == 1)
    }

    @Test func ambiguousFailureIsNeverResent() async throws {
        let s = try await syncer()
        await smtp.setScript([.unsafeToRetry("connection lost after DATA")])
        _ = try await s.queueSend(message("Maybe sent"), fromDraft: nil, delay: 0)
        let r = try await s.flushSends()
        #expect(r.returnedToDrafts.first?.note.contains("may have been sent") == true)
        try await s.flushSends(now: later)
        #expect(await smtp.attempts == 1)
    }

    @Test func permanentFailureReturnsToDrafts() async throws {
        let s = try await syncer()
        await smtp.setScript([.permanent("550 no such user")])
        _ = try await s.queueSend(message(), fromDraft: nil, delay: 0)
        let r = try await s.flushSends()
        #expect(r.returnedToDrafts.first?.note.contains("refused") == true)
    }

    @Test func concurrentFlushesSendOnce() async throws {
        let s = try await syncer()
        await smtp.setDelay(.milliseconds(30))
        _ = try await s.queueSend(message(), fromDraft: nil, delay: 0)
        async let a = s.flushSends()
        async let b = s.flushSends()
        let total = try await a.sent + b.sent
        #expect(total == 1)
        #expect(await smtp.attempts == 1)
    }

    @Test func messageLeftMidSendByACrashBecomesADraftNotAResend() async throws {
        let s = try await syncer()
        _ = try await s.queueSend(message("Interrupted"), fromDraft: nil, delay: 0)
        _ = try store.claimDueOutgoing(accountID: "acct")  // simulate: claimed, then the app died

        let reopened = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: key)
        let s2 = AccountSyncer(accountID: "acct", store: reopened, session: imap, smtp: smtp)
        let recovered = try await s2.recoverInterruptedSends()
        #expect(recovered.first?.subject == "Interrupted")
        #expect(recovered.first?.note.contains("may have been sent") == true)
        try await s2.flushSends(now: later)
        #expect(await smtp.attempts == 0)
        _ = s
    }

    @Test func refusesWithoutRecipients() async throws {
        let s = try await syncer()
        await #expect(throws: AccountSyncer.SendError.noRecipients) {
            try await s.queueSend(OutgoingMessage(from: me, subject: "x"), fromDraft: nil)
        }
    }
}

@Suite struct ComposeFactoryTests {
    let me = MailAddress(name: "Alice", address: "alice@spider.test")

    func raw(_ headers: [String], body: String = "Line one\nLine two") -> Data {
        Data((headers + ["MIME-Version: 1.0", "Content-Type: text/plain; charset=utf-8", "", body]).joined(separator: "\r\n").utf8)
    }

    let original = [
        "From: Elin Lindqvist <elin@northwind.example>",
        "To: Alice <ALICE@spider.test>, Tomas <tomas@ride.example>",
        "Cc: Anna <anna@studio.example>, elin@northwind.example",
        "Subject: Q4 print run",
        "Date: Mon, 30 Nov 2026 11:22:01 +0000",
        "Message-ID: <abc@northwind.example>",
        "References: <root@northwind.example>",
    ]

    @Test func replyGoesToSenderWithThreadingAndQuote() throws {
        let m = try ComposeFactory.make(.reply, original: raw(original), me: me)
        #expect(m.to.map(\.address) == ["elin@northwind.example"])
        #expect(m.cc.isEmpty)
        #expect(m.subject == "Re: Q4 print run")
        #expect(m.inReplyTo == "<abc@northwind.example>")
        #expect(m.references == ["<root@northwind.example>", "<abc@northwind.example>"])
        #expect(m.text.contains("Elin Lindqvist wrote:\n> Line one\n> Line two"))
    }

    @Test func replyAllExcludesMeCaseInsensitivelyAndDedupes() throws {
        let m = try ComposeFactory.make(.replyAll, original: raw(original), me: me)
        #expect(m.to.map(\.address) == ["elin@northwind.example", "tomas@ride.example"])
        #expect(m.cc.map(\.address) == ["anna@studio.example"])
    }

    @Test func replyToHeaderWins() throws {
        let m = try ComposeFactory.make(.reply, original: raw(original + ["Reply-To: Billing <billing@northwind.example>"]), me: me)
        #expect(m.to.map(\.address) == ["billing@northwind.example"])
    }

    @Test func replyingToMyOwnMessageGoesToItsRecipients() throws {
        let mine = ["From: Alice <alice@spider.test>", "To: Tomas <tomas@ride.example>", "Subject: Ride", "Message-ID: <me@spider.test>"]
        let m = try ComposeFactory.make(.reply, original: raw(mine), me: me)
        #expect(m.to.map(\.address) == ["tomas@ride.example"])
    }

    @Test func replyToANoteToSelfGoesToMe() throws {
        let note = ["From: Alice <alice@spider.test>", "To: alice@spider.test", "Subject: Note", "Message-ID: <n@spider.test>"]
        for kind in [ComposeFactory.Kind.reply, .replyAll] {
            let m = try ComposeFactory.make(kind, original: raw(note), me: me)
            #expect(m.to.map(\.address) == ["alice@spider.test"])
        }
    }

    @Test func subjectPrefixesAreNotDoubled() {
        #expect(ComposeFactory.prefixed("Re:", "Re: Hello") == "Re: Hello")
        #expect(ComposeFactory.prefixed("Re:", "RE: Hello") == "RE: Hello")
        #expect(ComposeFactory.prefixed("Re:", "Aw: Hallo") == "Aw: Hallo")
        #expect(ComposeFactory.prefixed("Fwd:", "Fw: x") == "Fw: x")
        #expect(ComposeFactory.prefixed("Fwd:", "Hello") == "Fwd: Hello")
    }

    @Test func forwardKeepsAttachmentsAndHeaderBlock() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/mime/06-rfc2231-utf8-filename.eml")
        let m = try ComposeFactory.make(.forward, original: try Data(contentsOf: fixture), me: me)
        #expect(m.subject == "Fwd: CV attached")
        #expect(m.to.isEmpty)
        #expect(m.attachments.map(\.filename) == ["résumé.pdf"])
        #expect(m.text.contains("---------- Forwarded message ----------\nFrom: Elin Lindqvist <elin@northwind.example>"))
        #expect(m.text.contains("See attached."))
    }

    @Test func addressListParsing() {
        let list = MailAddress.parseList(#"Elin Lindqvist <elin@x.example>, tomas@y.example; "Anna R" <anna@z.example>, not-an-address"#)
        #expect(list.map(\.address) == ["elin@x.example", "tomas@y.example", "anna@z.example"])
        #expect(list.map(\.name) == ["Elin Lindqvist", nil, "Anna R"])
    }
}
