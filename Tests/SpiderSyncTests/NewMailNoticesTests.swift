import Foundation
import SpiderStore
import Testing
@testable import SpiderSync

@Suite struct NewMailNoticesTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func message(_ uid: Int64, from: String = "elin@northwind.example", seen: Bool = false,
                 category: MailCategory = .primary, age: TimeInterval = 60, mailbox: String = "INBOX") -> StoredMessage {
        var m = StoredMessage(accountID: "a", mailbox: mailbox, uid: uid, messageID: "<\(uid)@x>", subject: "S\(uid)",
                              fromName: "", fromAddress: from, date: now.addingTimeInterval(-age), snippet: "", seen: seen)
        m.category = category
        return m
    }

    func report(_ uids: [Int64], initial: Bool = false) -> AccountSyncer.FolderReport {
        var r = AccountSyncer.FolderReport(folder: "INBOX")
        r.addedUIDs = uids
        r.added = uids.count
        r.isInitial = initial
        return r
    }

    func pick(_ r: AccountSyncer.FolderReport, _ ms: [StoredMessage]) -> [Int64] {
        NewMailNotices.worthNotifying(r, messages: ms, myAddresses: ["Me@Spider.test"], now: now).map(\.uid)
    }

    @Test func newUnreadPrimaryFromSomeoneElse() {
        #expect(pick(report([1, 2]), [message(1), message(2, age: 10)]) == [2, 1])  // newest first
    }

    @Test func mailFromAnotherOfMyAccountsNotifies() {
        // The app passes only the receiving account's addresses, so the other account is "someone else".
        #expect(pick(report([1]), [message(1, from: "me@other-account.example")]) == [1])
    }

    @Test func quietCases() {
        #expect(pick(report([1], initial: true), [message(1)]).isEmpty)                        // first sync / reset
        #expect(pick(report([1]), [message(1, seen: true)]).isEmpty)                           // read elsewhere already
        #expect(pick(report([1]), [message(1, category: .promos)]).isEmpty)
        #expect(pick(report([1]), [message(1, category: .updates)]).isEmpty)
        #expect(pick(report([1]), [message(1, from: "me@spider.test")]).isEmpty)               // my own, any case
        #expect(pick(report([1]), [message(1, age: 5 * 24 * 3600)]).isEmpty)                  // old mail moved back
        #expect(pick(report([1]), [message(2)]).isEmpty)                                       // not added by this sync
        #expect(pick(report([1]), [message(1, mailbox: "Archive")]).isEmpty)                   // another folder's UID 1
    }

    @Test func syncReportsAddedAndInitial() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-notices-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
        let server = FakeIMAPSession()
        await server.deliver("old")
        let s = AccountSyncer(accountID: "a", store: store, session: server)
        try await s.syncFolderList()
        let first = try await s.syncFolder("INBOX")
        #expect(first.isInitial && first.addedUIDs == [1])
        let uid = await server.deliver("new")
        let second = try await s.syncFolder("INBOX")
        #expect(!second.isInitial && second.addedUIDs == [Int64(uid)])
        await server.renumber()
        #expect(try await s.syncFolder("INBOX").isInitial)
    }
}
