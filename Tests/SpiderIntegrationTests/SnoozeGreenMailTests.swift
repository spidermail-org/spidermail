import Foundation
import SpiderStore
import SpiderNet
import SpiderSync
import Testing

/// Snooze round trip on GreenMail: Snoozed folder created, message moved, woken unread.
/// Skipped unless SPIDER_GREENMAIL=1.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPIDER_GREENMAIL"] == "1"), .timeLimit(.minutes(1)))
struct SnoozeGreenMailTests {
    let base: AccountSyncerGreenMailTests

    init() async throws {
        base = try await AccountSyncerGreenMailTests()
    }

    @Test func snoozeAndWake() async throws {
        let subject = "Snooze probe \(UUID().uuidString.prefix(8))"
        try await base.send(subject, html: "<p>later</p>")
        let store = try base.tempStore()
        let session = try await SwiftMailIMAPSession.connect(endpoint: base.endpoint, username: base.user, password: base.user)
        let syncer = AccountSyncer(accountID: base.user, store: store, session: session)
        try await syncer.syncFolderList()
        _ = try await syncer.syncFolder("INBOX")
        let message = try #require(try store.messages(accountID: base.user, mailbox: "INBOX", limit: 50).first { $0.subject == subject })

        let until = Date().addingTimeInterval(60)
        _ = try await syncer.snooze(mailbox: "INBOX", messages: [message], until: until, undoWindow: 0)
        #expect(try await syncer.flushOutbox().sent == 1)
        #expect(try await GreenMail.serverState(user: base.user, subject: subject, folder: "Snoozed").found)
        #expect(try await GreenMail.serverState(user: base.user, subject: subject, folder: "INBOX").found == false)

        #expect(try await syncer.wakeDueSnoozes(now: until.addingTimeInterval(1)) == 1)
        #expect(try await GreenMail.serverState(user: base.user, subject: subject, folder: "INBOX") == (found: true, seen: false))
        #expect(try await GreenMail.serverState(user: base.user, subject: subject, folder: "Snoozed").found == false)
        await session.disconnect()
    }
}
