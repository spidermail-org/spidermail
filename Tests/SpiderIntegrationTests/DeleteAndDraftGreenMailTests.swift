import Foundation
import SpiderStore
import SpiderNet
import SpiderSync
import SwiftMail
import Testing

/// Permanent delete and server drafts on GreenMail. Skipped unless SPIDER_GREENMAIL=1.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPIDER_GREENMAIL"] == "1"), .timeLimit(.minutes(1)))
struct DeleteAndDraftGreenMailTests {
    let base: AccountSyncerGreenMailTests

    init() async throws {
        base = try await AccountSyncerGreenMailTests()
    }

    func connect() async throws -> (AccountSyncer, MailStore, SwiftMailIMAPSession) {
        let admin = IMAPServer(host: "127.0.0.1", port: 3143, transportSecurity: .plainText)
        try await admin.connect()
        try await admin.login(username: base.user, password: base.user)
        for name in ["Drafts", "Trash"] { try? await admin.createMailbox(name) }
        try await admin.disconnect()
        let store = try base.tempStore()
        let session = try await SwiftMailIMAPSession.connect(endpoint: base.endpoint, username: base.user, password: base.user)
        let syncer = AccountSyncer(accountID: base.user, store: store, session: session, initialWindow: 200)
        try await syncer.syncFolderList()
        return (syncer, store, session)
    }

    @Test func trashThenDeletePermanently() async throws {
        let (syncer, store, session) = try await connect()
        let subject = "Delete probe \(UUID().uuidString.prefix(8))"
        try await base.send(subject, html: "<p>bye</p>")
        _ = try await syncer.syncFolder("INBOX")
        let m = try #require(try store.messages(accountID: base.user, mailbox: "INBOX", limit: 300).first { $0.subject == subject })

        try await syncer.perform(.trash, mailbox: "INBOX", uids: [m.uid], undoWindow: 0)
        try await syncer.flushOutbox()
        _ = try await syncer.syncFolder("Trash")
        let inTrash = try #require(try store.messages(accountID: base.user, mailbox: "Trash", limit: 300).first { $0.subject == subject })

        try await syncer.perform(.deletePermanently, mailbox: "Trash", uids: [inTrash.uid])
        #expect(try await syncer.flushOutbox().sent == 1)
        #expect(try await GreenMail.serverState(user: base.user, subject: subject, folder: "Trash").found == false)
        await session.disconnect()
    }

    @Test func draftMirroredReplacedThenRemovedOnDiscard() async throws {
        let (syncer, _, session) = try await connect()
        let tag = UUID().uuidString.prefix(8)
        let me = MailAddress(address: base.user)
        let id = try await syncer.saveDraft(OutgoingMessage(from: me, to: [me], subject: "Draft \(tag) v1", text: "one"))
        #expect(try await syncer.mirrorDraft(id: id))
        #expect(try await GreenMail.serverState(user: base.user, subject: "Draft \(tag) v1", folder: "Drafts").found)

        try await syncer.saveDraft(OutgoingMessage(from: me, to: [me], subject: "Draft \(tag) v2", text: "two"), id: id)
        try await syncer.mirrorDraft(id: id)
        try await syncer.flushOutbox()
        #expect(try await GreenMail.serverState(user: base.user, subject: "Draft \(tag) v1", folder: "Drafts").found == false)
        #expect(try await GreenMail.serverState(user: base.user, subject: "Draft \(tag) v2", folder: "Drafts").found)

        try await syncer.discardDraft(id: id)
        try await syncer.flushOutbox()
        #expect(try await GreenMail.serverState(user: base.user, subject: "Draft \(tag) v2", folder: "Drafts").found == false)
        await session.disconnect()
    }

    /// A draft another client saved (APPENDed with Bcc and a file) is opened here, edited and
    /// saved: the server ends with exactly one copy, ours, and nothing was sent.
    @Test func draftFromAnotherDeviceIsEditedAndReplaced() async throws {
        let (syncer, store, session) = try await connect()
        let subject = "Phone draft \(UUID().uuidString.prefix(8))"
        let other = IMAPServer(host: "127.0.0.1", port: 3143, transportSecurity: .plainText)
        try await other.connect()
        try await other.login(username: base.user, password: base.user)
        _ = try await other.append(email: Email(
            sender: EmailAddress(address: base.user), recipients: [EmailAddress(name: "Elin", address: "elin@northwind.example")],
            bccRecipients: [EmailAddress(address: "archive@spider.test")], subject: subject, textBody: "Started on the phone.",
            attachments: [SwiftMail.Attachment(filename: "receipt.pdf", mimeType: "application/pdf", data: Data("%PDF-1.4".utf8))]
        ), to: "Drafts", flags: [.draft, .seen])
        try await other.disconnect()

        _ = try await syncer.syncFolder("Drafts")
        let onServer = try #require(try store.messages(accountID: base.user, mailbox: "Drafts", limit: 50).first { $0.subject == subject })
        let id = try await syncer.editServerDraft(mailbox: "Drafts", uid: onServer.uid, me: MailAddress(address: base.user))
        var draft = try #require(try await syncer.draft(id: id)).message
        #expect(draft.to.map(\.address) == ["elin@northwind.example"])
        #expect(draft.bcc.map(\.address) == ["archive@spider.test"])
        #expect(draft.text.contains("Started on the phone."))
        #expect(draft.attachments.map(\.filename) == ["receipt.pdf"])

        draft.text += "\nFinished on the Mac."
        _ = try await syncer.saveDraft(draft, id: id)
        #expect(try await syncer.mirrorDraft(id: id))
        try await syncer.flushOutbox(now: .distantFuture)
        _ = try await syncer.syncFolder("Drafts")
        let copies = try store.messages(accountID: base.user, mailbox: "Drafts", limit: 50).filter { $0.subject == subject }
        #expect(copies.count == 1)
        #expect(copies.first?.uid != onServer.uid)       // the phone's copy was replaced, not kept
        #expect(try await GreenMail.serverState(user: base.user, subject: subject, folder: "INBOX").found == false)  // nothing sent
        await session.disconnect()
    }
}
