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

    func codeMail(_ uid: Int64, subject: String = "Your Northwind verification code", seen: Bool = false,
                  category: MailCategory = .updates, age: TimeInterval = 30) -> StoredMessage {
        var m = message(uid, from: "no-reply@northwind.example", seen: seen, category: category, age: age)
        m.subject = subject
        return m
    }

    @Test func freshMailInAnyTabIsACodeCandidateAndHintedSubjectsComeFirst() {
        let found = NewMailNotices.possibleCodeMail(report([1, 2, 3, 4]), messages: [
            message(3, age: 5), message(4, age: 6), codeMail(1), codeMail(2, subject: "482913 is your Northwind code", category: .primary),
        ], now: now).map(\.uid)
        #expect(found.count == NewMailNotices.codeLimit)
        #expect(Set(found.prefix(2)) == [1, 2])   // the two whose subject says "code", before plain mail
    }

    /// Reported by the owner: the subject said nothing, the code was only in the text.
    @Test func aCodeIsFoundFromTheTextWhenTheSubjectGivesNoHint() {
        let text = "Hi,\n\nYour OTP is 678969. Please use this code to verify your account.\n\nThis OTP is valid for 5 minutes. Do not share it with anyone.\n\nRegards"
        #expect(NewMailNotices.code(subject: "Hello", text: text) == "678969")
        #expect(NewMailNotices.code(subject: "Lunch on Friday?", text: "Shall we say 1230 at the usual place?") == nil)
    }

    @Test func codeCandidatesMustBeFreshUnreadAndNew() {
        func pickCodes(_ r: AccountSyncer.FolderReport, _ ms: [StoredMessage]) -> [Int64] {
            NewMailNotices.possibleCodeMail(r, messages: ms, now: now).map(\.uid)
        }
        #expect(pickCodes(report([1]), [codeMail(1, age: 20 * 60)]).isEmpty)      // the code has expired by now
        #expect(pickCodes(report([1]), [codeMail(1, seen: true)]).isEmpty)        // already read elsewhere
        #expect(pickCodes(report([1], initial: true), [codeMail(1)]).isEmpty)     // first sync
        #expect(pickCodes(report([2]), [codeMail(1)]).isEmpty)                    // not added by this sync
        #expect(pickCodes(report([1, 2, 3, 4, 5]), (1...5).map { codeMail($0) }).count == NewMailNotices.codeLimit)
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
