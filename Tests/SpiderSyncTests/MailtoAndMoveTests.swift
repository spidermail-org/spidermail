import Foundation
import SpiderStore
import Testing
@testable import SpiderSync

@Suite struct MailtoLinkTests {
    let me = MailAddress(name: "Me", address: "me@spider.test")

    @Test func parsesRecipientsSubjectAndBody() throws {
        let url = try #require(URL(string: "mailto:elin@northwind.example,maya@lease.example?subject=Hello%20there&cc=a@x.example&bcc=b@x.example&body=Line%20one%0D%0ALine%20two"))
        let m = try #require(MailtoLink.message(from: url, me: me, signature: "Nihal"))
        #expect(m.to.map(\.address) == ["elin@northwind.example", "maya@lease.example"])
        #expect(m.cc.map(\.address) == ["a@x.example"] && m.bcc.isEmpty)   // a link cannot add a hidden recipient
        #expect(m.subject == "Hello there")
        #expect(m.text == "Line one\nLine two\n\n-- \nNihal")
        #expect(m.from == me)
    }

    @Test func plainAndHostile() throws {
        #expect(MailtoLink.message(from: URL(string: "mailto:elin@northwind.example")!, me: me)?.to.count == 1)
        #expect(MailtoLink.message(from: URL(string: "https://example.com")!, me: me) == nil)
        // A link cannot set other headers or smuggle a second header line through the subject.
        let m = try #require(MailtoLink.message(from: URL(string: "mailto:x@y.example?subject=Hi%0D%0ABcc:%20evil@z.example&from=boss@corp.example&attach=/etc/passwd")!, me: me))
        #expect(!m.subject.contains("\n") && !m.subject.contains("\r"))
        #expect(m.bcc.isEmpty && m.from == me && m.attachments.isEmpty)
        #expect(MailtoLink.message(from: URL(string: "mailto:?to=late@x.example")!, me: me)?.to.map(\.address) == ["late@x.example"])
    }
}

@Suite struct MoveAndSendLaterTests {
    let store: MailStore
    let server = FakeIMAPSession()

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-move-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
    }

    @Test func moveToAnyFolderWithUndoWindow() async throws {
        for i in 1...3 { await server.deliver("Message \(i)") }
        try await server.createFolder("Projects")
        let s = AccountSyncer(accountID: "acct", store: store, session: server)
        try await s.syncFolderList()
        _ = try await s.syncFolder("INBOX")

        let ticket = try await s.perform(.move(to: "Projects"), mailbox: "INBOX", uids: [2], undoWindow: 30)
        #expect(try store.messages(accountID: "acct", mailbox: "INBOX").map(\.uid).sorted() == [1, 3])   // hidden at once
        #expect(try await s.flushOutbox().sent == 0)                                                       // still inside the window
        #expect(try await s.undo(ticket))
        #expect(try store.messages(accountID: "acct", mailbox: "INBOX").count == 3)

        _ = try await s.perform(.move(to: "Projects"), mailbox: "INBOX", uids: [2], undoWindow: 0)
        #expect(try await s.flushOutbox().sent == 1)
        #expect(await server.subjects(in: "Projects") == ["Message 2"])
        await #expect(throws: AccountSyncer.ActionError.noSuchFolder("Nope")) { _ = try await s.perform(.move(to: "Nope"), mailbox: "INBOX", uids: [1]) }
        await #expect(throws: AccountSyncer.ActionError.alreadyInFolder("INBOX")) { _ = try await s.perform(.move(to: "INBOX"), mailbox: "INBOX", uids: [1]) }
    }

    @Test func sendLaterWaitsThenSendsAndRemembersRecipients() async throws {
        let smtp = FakeSMTP()
        let s = AccountSyncer(accountID: "acct", store: store, session: server, smtp: smtp, saveSentCopy: false)
        let me = MailAddress(address: "me@spider.test")
        let message = OutgoingMessage(from: me, to: [MailAddress(name: "Elin", address: "elin@northwind.example")], subject: "Later", text: "x")
        let at = Date().addingTimeInterval(3600)
        let ticket = try await s.queueSend(message, fromDraft: nil, at: at)
        #expect(try await s.flushSends().sent == 0)                                  // not yet
        #expect(try store.outgoing(accountID: "acct").first?.notBefore.timeIntervalSince(at).magnitude ?? 99 < 2)
        #expect(try await s.flushSends(now: at.addingTimeInterval(1)).sent == 1)     // when the time comes
        #expect(await smtp.delivered.map(\.subject) == ["Later"])
        #expect(try store.addressSuggestions(matching: "eli").map(\.address) == ["elin@northwind.example"])
        // A scheduled message can be taken back before it goes.
        let second = try await s.queueSend(message, fromDraft: nil, at: at)
        #expect(try await s.undoSend(second) != nil)
        #expect(try await s.undoSend(ticket) == nil)   // already sent
        // A time in the past still gets the normal Undo Send delay.
        _ = try await s.queueSend(message, fromDraft: nil, at: Date().addingTimeInterval(-60))
        #expect(try await s.flushSends().sent == 0)
    }
}
