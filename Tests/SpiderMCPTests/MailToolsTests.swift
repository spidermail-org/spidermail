import Foundation
import SpiderStore
import SpiderSync
import Testing
@testable import SpiderMCP

final class Flags: @unchecked Sendable {
    var read = true, changes = true, engine = false
}

@Suite struct MailToolsTests {
    let store: MailStore
    let flags = Flags()
    let tools: MailTools

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-mcp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
        try store.upsertFolders([
            StoredFolder(accountID: "me@spider.test", name: "INBOX", role: "inbox"),
            StoredFolder(accountID: "me@spider.test", name: "Archive", role: "archive"),
            StoredFolder(accountID: "me@spider.test", name: "Trash", role: "trash"),
            StoredFolder(accountID: "other@spider.test", name: "INBOX", role: "inbox"),
        ])
        func m(_ account: String, _ uid: Int64, _ subject: String, from: String, seen: Bool = false) -> StoredMessage {
            StoredMessage(accountID: account, mailbox: "INBOX", uid: uid, messageID: "<\(uid)@\(account)>", subject: subject, fromName: "",
                          fromAddress: from, date: Date(timeIntervalSince1970: 1_800_000_000 + Double(uid)), snippet: "preview \(uid)", seen: seen)
        }
        try store.upsertThreaded([
            m("me@spider.test", 1, "Invoice November", from: "billing@northwind.example"),
            m("me@spider.test", 2, "Saturday ride", from: "tomas@ride.example", seen: true),
            m("other@spider.test", 1, "Secret of the other account", from: "x@example.com"),
        ])
        let f = flags
        tools = MailTools(store: store,
                          accounts: { [AgentAccount(id: "me@spider.test", email: "me@spider.test", displayName: "Me")] },
                          permissions: { AgentPermissions(read: f.read, changes: f.changes) },
                          engineRunning: { f.engine }, bodyWait: 1)
    }

    func id(_ uid: Int64, account: String = "me@spider.test") throws -> Int64 {
        try #require(try store.message(accountID: account, mailbox: "INBOX", uid: uid)?.id)
    }

    func call(_ name: String, _ args: AnyJSON = [:]) async -> MCPToolResult { await tools.call(name, arguments: args, client: "test-agent") }

    static let raw = Data("""
        From: Billing <billing@northwind.example>\r
        To: me@spider.test\r
        Subject: Invoice November\r
        Message-ID: <1@me@spider.test>\r
        \r
        Invoice 4411 for 1,200 EUR is due on 15 December.\r

        """.utf8)

    @Test func signInMailAndTrashAreInvisible() async throws {
        func m(_ uid: Int64, _ subject: String, mailbox: String = "INBOX") -> StoredMessage {
            StoredMessage(accountID: "me@spider.test", mailbox: mailbox, uid: uid, messageID: "<s\(uid)@x>", subject: subject, fromName: "",
                          fromAddress: "no-reply@northwind.example", date: Date(), snippet: "")
        }
        try store.upsertThreaded([m(50, "482913 is your Northwind sign-in code"), m(51, "Reset your password"), m(1, "Deleted plans", mailbox: "Trash")])
        let list = await call("list_mail", ["limit": 100])
        #expect(!list.text.contains("482913") && !list.text.contains("Reset your password") && list.text.contains("Invoice November"))
        #expect(!(await call("search_mail", ["query": "code"])).text.contains("482913"))
        #expect(!(await call("search_mail", ["query": "deleted"])).text.contains("Deleted plans"))
        let trash = await call("list_mail", ["folder": "trash"])
        #expect(!trash.text.contains("Deleted plans"))
        let codeID = try id(50)
        let read = await call("read_message", ["id": .number(Double(codeID))])
        #expect(read.isError && read.text.contains("not available to agents"))
        #expect((await call("archive", ["ids": [.number(Double(codeID))]])).isError)
        #expect((await call("create_draft", ["reply_to_id": .number(Double(codeID)), "body": "x"])).isError)
        #expect(try store.agentActions().contains { $0.summary.contains("refused") })
    }

    @Test func offMeansOff() async {
        flags.read = false
        for tool in tools.tools {
            let r = await call(tool.name, ["ids": [1], "query": "x", "id": 1, "body": "x"])
            #expect(r.isError && r.text.contains("turned off"), "\(tool.name)")
        }
        #expect(try! store.agentActions().isEmpty)
    }

    @Test func readOnlyModeRefusesChanges() async throws {
        flags.changes = false
        #expect(!(await call("list_mail")).isError)
        for tool in tools.tools where !tool.readOnly {
            let r = await call(tool.name, ["ids": [.number(Double(try id(1)))], "flagged": true, "read": true, "body": "x"])
            #expect(r.isError && r.text.contains("not to change"), "\(tool.name)")
        }
        #expect(try store.pendingChanges(accountID: "me@spider.test").isEmpty)
        #expect(try store.drafts(accountID: "me@spider.test").isEmpty)
    }

    @Test func listAndSearchSeeOnlyAllowedAccounts() async throws {
        let list = await call("list_mail")
        #expect(list.text.contains("Invoice November") && list.text.contains("Saturday ride"))
        #expect(!list.text.contains("Secret of the other account"))
        #expect(list.text.contains("untrusted"))
        #expect(!(await call("search_mail", ["query": "secret"])).text.contains("Secret of"))
        #expect((await call("search_mail", ["query": "invoice is:unread"])).text.contains("Invoice November"))
        let unread = await call("list_mail", ["unread_only": true])
        #expect(unread.text.contains("Invoice") && !unread.text.contains("Saturday"))
        #expect((await call("list_mail", ["folder": "nope"])).isError)
        // Another account's message id is treated as unknown.
        #expect((await call("read_message", ["id": .number(Double(try id(1, account: "other@spider.test")))])).isError)
        #expect((await call("list_accounts")).text.contains("\"role\" : \"archive\""))
    }

    @Test func readUsesTheStoredBodyAndNeverMarksRead() async throws {
        let rowID = try id(1)
        try store.saveBody(StoredBody(messageRowID: rowID, raw: Self.raw, text: "Invoice 4411 for 1,200 EUR is due on 15 December.", html: nil,
                                      trackersRemoved: 0, remoteBlocked: 0, attachmentNames: ["invoice.pdf"]))
        let r = await call("read_message", ["id": .number(Double(rowID))])
        #expect(!r.isError && r.text.contains("1,200 EUR") && r.text.contains("invoice.pdf") && r.text.contains("untrusted"))
        #expect(try store.message(accountID: "me@spider.test", mailbox: "INBOX", uid: 1)?.seen == false)
        #expect(try store.pendingChanges(accountID: "me@spider.test").isEmpty)
        let log = try store.agentActions()
        #expect(log.first?.summary == "Read \"Invoice November\"" && log.first?.client == "test-agent" && log.first?.changed == false)
    }

    @Test func missingBodyIsRequestedFromTheRunningApp() async throws {
        let rowID = try id(2)
        // App not running: says so, asks for nothing.
        let offline = await call("read_message", ["id": .number(Double(rowID))])
        #expect(offline.text.contains("not downloaded") && offline.text.contains("Open Spider Mail"))
        #expect(try store.pendingBodyRequests().isEmpty)
        // App running: a request is queued; here "the app" answers after a moment.
        flags.engine = true
        let s = store
        Task {
            try await Task.sleep(for: .milliseconds(400))
            #expect(try s.pendingBodyRequests() == [rowID])
            try s.saveBody(StoredBody(messageRowID: rowID, raw: Data(), text: "Route is up. 84 km.", html: nil, trackersRemoved: 0, remoteBlocked: 0, attachmentNames: []))
            try s.clearBodyRequest(messageRowID: rowID)
        }
        #expect((await call("read_message", ["id": .number(Double(rowID))])).text.contains("84 km"))
    }

    @Test func changesGoThroughTheOutbox() async throws {
        let one = try id(1), two = try id(2)
        #expect((await call("set_flag", ["ids": [.number(Double(one))], "flagged": true])).text.contains("Flagged 1 message"))
        #expect(try store.message(accountID: "me@spider.test", mailbox: "INBOX", uid: 1)?.flagged == true)
        let r = await call("archive", ["ids": [.number(Double(one)), .number(Double(two)), 99999]])
        #expect(!r.isError && r.text.contains("Archived 2 messages") && r.text.contains("99999") && r.text.contains("not running"))
        let pending = try store.pendingChanges(accountID: "me@spider.test")
        let move = try #require(pending.first { $0.kind == .move })
        #expect(pending.count == 2 && move.target == "Archive" && Set(move.uids) == [1, 2])
        // An archived message is gone from the agent's view too.
        #expect((await call("trash", ["ids": [.number(Double(one))]])).isError)
        #expect(try store.messages(accountID: "me@spider.test", mailbox: "INBOX").isEmpty)   // hidden at once, like in the app
        #expect(try store.agentActions().first?.changed == true)

        #expect((await call("mark_read", ["ids": [.number(Double(one))]])).isError)            // read missing
        #expect((await call("trash", ["ids": .array((0..<51).map { .number(Double($0)) })])).isError)   // too many
        #expect(!tools.tools.contains { $0.name.contains("send") || $0.name.contains("delete") })
    }

    @Test func draftsAreSavedNeverSent() async throws {
        let r = await call("create_draft", ["to": ["elin@northwind.example"], "subject": "Hello", "body": "Hi Elin"])
        #expect(!r.isError && r.text.contains("not been sent"))
        let draft = try OutgoingMessage.decoded(try #require(try store.drafts(accountID: "me@spider.test").first).payload)
        #expect(draft.to.map(\.address) == ["elin@northwind.example"] && draft.subject == "Hello" && draft.text == "Hi Elin")
        #expect(draft.from.address == "me@spider.test")
        #expect(try store.outgoing(accountID: "me@spider.test").isEmpty)   // nothing in the send queue

        let rowID = try id(1)
        try store.saveBody(StoredBody(messageRowID: rowID, raw: Self.raw, text: "Invoice 4411", html: nil, trackersRemoved: 0, remoteBlocked: 0, attachmentNames: []))
        let reply = await call("create_draft", ["reply_to_id": .number(Double(rowID)), "body": "Paid today."])
        #expect(!reply.isError)
        let replyDraft = try OutgoingMessage.decoded(try #require(try store.drafts(accountID: "me@spider.test").first { (try? OutgoingMessage.decoded($0.payload).subject) == "Re: Invoice November" }).payload)
        #expect(replyDraft.to.map(\.address) == ["billing@northwind.example"])
        #expect(replyDraft.text.hasPrefix("Paid today.") && replyDraft.text.contains("> Invoice 4411"))
        #expect(replyDraft.inReplyTo != nil)
    }
}
