import Foundation
import SpiderStore
import Testing
@testable import SpiderSync

@Suite struct SnoozePresetTests {
    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return c
    }
    func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    @Test func presetsFromAWednesdayMorning() {
        let now = date(2026, 12, 2, 10)  // Wednesday
        #expect(SnoozePreset.laterToday.date(from: now, calendar: calendar) == date(2026, 12, 2, 18))
        #expect(SnoozePreset.tomorrow.date(from: now, calendar: calendar) == date(2026, 12, 3, 8))
        #expect(SnoozePreset.thisWeekend.date(from: now, calendar: calendar) == date(2026, 12, 5, 9))
        #expect(SnoozePreset.nextWeek.date(from: now, calendar: calendar) == date(2026, 12, 7, 8))
    }

    @Test func laterTodayLateInTheDayIsThreeHoursOn() {
        let now = date(2026, 12, 2, 16, 30)
        #expect(SnoozePreset.laterToday.date(from: now, calendar: calendar) == date(2026, 12, 2, 19, 30))
    }

    @Test func onSaturdayThisWeekendMeansNextSaturday() {
        #expect(SnoozePreset.thisWeekend.date(from: date(2026, 12, 5, 10), calendar: calendar) == date(2026, 12, 12, 9))
    }
}

@Suite struct SnoozeTests {
    let store: MailStore
    let server = FakeIMAPSession()

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-snooze-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
    }

    func setUp() async throws -> (AccountSyncer, StoredMessage) {
        await server.deliver("Weekly report")
        await server.deliver("Keep me here")
        let s = AccountSyncer(accountID: "acct", store: store, session: server)
        try await s.syncFolderList()
        _ = try await s.syncFolder("INBOX")
        let m = try #require(try store.messages(accountID: "acct", mailbox: "INBOX").first { $0.subject == "Weekly report" })
        return (s, m)
    }

    @Test func snoozeMovesToSnoozedThenWakesUnreadInInbox() async throws {
        let (s, m) = try await setUp()
        let until = Date().addingTimeInterval(3600)
        _ = try await s.snooze(mailbox: "INBOX", messages: [m], until: until, undoWindow: 0)
        #expect(try store.messages(accountID: "acct", mailbox: "INBOX").map(\.subject) == ["Keep me here"])  // hidden at once
        try await s.flushOutbox()
        #expect(await server.subjects(in: "Snoozed") == ["Weekly report"])
        #expect(await server.subjects(in: "INBOX") == ["Keep me here"])

        #expect(try await s.wakeDueSnoozes(now: Date()) == 0)                 // not due yet
        #expect(try await s.wakeDueSnoozes(now: until.addingTimeInterval(1)) == 1)
        #expect(await server.subjects(in: "Snoozed").isEmpty)
        let back = try #require(try store.messages(accountID: "acct", mailbox: "INBOX").first { $0.subject == "Weekly report" })
        #expect(back.seen == false)
        #expect(try store.snoozes(accountID: "acct").isEmpty)
    }

    @Test func undoInsideTheWindowLeavesEverythingAsItWas() async throws {
        let (s, m) = try await setUp()
        let ticket = try await s.snooze(mailbox: "INBOX", messages: [m], until: Date().addingTimeInterval(3600), undoWindow: 60)
        #expect(try await s.undoSnooze(ticket, messageIDs: [m.messageID!]))
        try await s.flushOutbox(now: Date().addingTimeInterval(120))
        #expect(await server.subjects(in: "Snoozed").isEmpty)
        #expect(try store.snoozes(accountID: "acct").isEmpty)
        #expect(try store.messages(accountID: "acct", mailbox: "INBOX").count == 2)
    }

    @Test func movedOutOfSnoozedMeansNoWakeUp() async throws {
        let (s, m) = try await setUp()
        let until = Date().addingTimeInterval(60)
        _ = try await s.snooze(mailbox: "INBOX", messages: [m], until: until, undoWindow: 0)
        try await s.flushOutbox()
        // Another device files it away from Snoozed.
        try await server.createFolder("Archive")
        _ = try await server.select("Snoozed")
        let uid = try #require(await server.header(1, in: "Snoozed")?.uid)
        try await server.move(uids: [uid], to: "Archive")
        #expect(try await s.wakeDueSnoozes(now: until.addingTimeInterval(1)) == 0)
        #expect(try store.snoozes(accountID: "acct").isEmpty)
        #expect(await server.subjects(in: "Archive") == ["Weekly report"])
    }

    @Test func refusesMessagesWithoutAMessageID() async throws {
        let (s, original) = try await setUp()
        var m = original
        m.messageID = nil
        await #expect(throws: AccountSyncer.SnoozeError.noMessageID) {
            _ = try await s.snooze(mailbox: "INBOX", messages: [m], until: Date())
        }
    }
}
