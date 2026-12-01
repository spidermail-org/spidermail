import Foundation
import SpiderStore
import Testing
@testable import SpiderSync

/// Drafts saved on the server by another device: opened here, edited, and the server copy replaced.
@Suite struct ServerDraftEditTests {
    let store: MailStore
    let server = FakeIMAPSession()
    let me = MailAddress(name: "Me", address: "me@spider.test")

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-sdraft-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
    }

    static let phoneDraft = """
        From: Me <me@spider.test>\r
        To: Elin <elin@northwind.example>\r
        Cc: maya@lease.example\r
        Bcc: archive@spider.test\r
        Subject: Re: Invoice November\r
        In-Reply-To: <inv-11@northwind.example>\r
        References: <inv-10@northwind.example> <inv-11@northwind.example>\r
        Message-ID: <draft-from-phone@spider.test>\r
        MIME-Version: 1.0\r
        Content-Type: multipart/mixed; boundary="b"\r
        \r
        --b\r
        Content-Type: text/plain; charset=utf-8\r
        \r
        Started this on my phone. Paid on Friday.\r
        --b\r
        Content-Type: application/pdf; name="receipt.pdf"\r
        Content-Disposition: attachment; filename="receipt.pdf"\r
        Content-Transfer-Encoding: base64\r
        \r
        JVBERi0xLjQ=\r
        --b--\r

        """

    func setUp() async throws -> (AccountSyncer, UInt32) {
        try await server.createFolder("Drafts")
        let uid = await server.deliverRaw(Self.phoneDraft, subject: "Re: Invoice November", to: "Drafts")
        let s = AccountSyncer(accountID: "acct", store: store, session: server)
        try await s.syncFolderList()
        _ = try await s.syncFolder("Drafts")
        return (s, uid)
    }

    @Test func opensEverythingTheOtherDeviceWrote() async throws {
        let (s, uid) = try await setUp()
        let id = try await s.editServerDraft(mailbox: "Drafts", uid: Int64(uid), me: me)
        let draft = try #require(try await s.draft(id: id)).message
        #expect(draft.to.map(\.address) == ["elin@northwind.example"])
        #expect(draft.cc.map(\.address) == ["maya@lease.example"])
        #expect(draft.bcc.map(\.address) == ["archive@spider.test"])
        #expect(draft.subject == "Re: Invoice November")
        #expect(draft.text == "Started this on my phone. Paid on Friday.")
        #expect(draft.attachments.map(\.filename) == ["receipt.pdf"])
        #expect(draft.inReplyTo == "<inv-11@northwind.example>")
        #expect(draft.references == ["<inv-10@northwind.example>", "<inv-11@northwind.example>"])
        #expect(draft.from.address == "me@spider.test")
    }

    @Test func openingTwiceGivesTheSameDraft() async throws {
        let (s, uid) = try await setUp()
        let a = try await s.editServerDraft(mailbox: "Drafts", uid: Int64(uid), me: me)
        let b = try await s.editServerDraft(mailbox: "Drafts", uid: Int64(uid), me: me)
        #expect(a == b)
        #expect(try store.drafts(accountID: "acct").count == 1)
    }

    @Test func savingReplacesTheOtherDevicesCopy() async throws {
        let (s, uid) = try await setUp()
        let id = try await s.editServerDraft(mailbox: "Drafts", uid: Int64(uid), me: me)
        var draft = try #require(try await s.draft(id: id)).message
        draft.text += " Thanks!"
        _ = try await s.saveDraft(draft, id: id)
        #expect(try await s.mirrorDraft(id: id))
        try await s.flushOutbox(now: .distantFuture)
        #expect(await server.header(uid, in: "Drafts") == nil)        // the phone's copy is gone
        #expect(await server.subjects(in: "Drafts") == ["Re: Invoice November"])  // one copy: ours
    }

    @Test func discardingRemovesTheServerCopyToo() async throws {
        let (s, uid) = try await setUp()
        let id = try await s.editServerDraft(mailbox: "Drafts", uid: Int64(uid), me: me)
        try await s.discardDraft(id: id)
        try await s.flushOutbox(now: .distantFuture)
        #expect(await server.subjects(in: "Drafts").isEmpty)
    }
}

@Suite struct DraftChangesAccountTests {
    /// Changing From to another account: the old account's server copy is removed, and the new
    /// account owns, mirrors and can send the draft.
    @Test func draftMovesToTheOtherAccount() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-draftmove-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
        let serverA = FakeIMAPSession(), serverB = FakeIMAPSession()
        try await serverA.createFolder("Drafts")
        try await serverB.createFolder("Drafts")
        let a = AccountSyncer(accountID: "a", store: store, session: serverA)
        let b = AccountSyncer(accountID: "b", store: store, session: serverB)
        try await a.syncFolderList()
        try await b.syncFolderList()

        var message = OutgoingMessage(from: MailAddress(address: "a@spider.test"), to: [MailAddress(address: "elin@northwind.example")], subject: "Moving", text: "x")
        let id = try await a.saveDraft(message)
        #expect(try await a.mirrorDraft(id: id))
        #expect(await serverA.subjects(in: "Drafts") == ["Moving"])

        try await a.releaseDraft(id: id, to: "b")
        try await a.flushOutbox(now: .distantFuture)
        #expect(await serverA.subjects(in: "Drafts").isEmpty)                 // no stale copy left behind
        #expect(try store.drafts(accountID: "a").isEmpty)
        #expect(try store.drafts(accountID: "b").map(\.id) == [id])

        message.from = MailAddress(address: "b@spider.test")
        _ = try await b.saveDraft(message, id: id)
        #expect(try await b.mirrorDraft(id: id))
        #expect(await serverB.subjects(in: "Drafts") == ["Moving"])
        #expect(try await b.draft(id: id)?.message.from.address == "b@spider.test")
    }
}
