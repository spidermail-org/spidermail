import Foundation
import Testing
@testable import SpiderSync

@Suite struct CalendarInviteTests {
    static let ics = [
        "BEGIN:VCALENDAR", "PRODID:-//Google Inc//Google Calendar 70.9054//EN", "VERSION:2.0", "METHOD:REQUEST",
        "BEGIN:VTIMEZONE", "TZID:Europe/Berlin", "BEGIN:STANDARD", "DTSTART:19701025T030000", "END:STANDARD", "END:VTIMEZONE",
        "BEGIN:VEVENT",
        "DTSTART;TZID=Europe/Berlin:20261215T140000", "DTEND;TZID=Europe/Berlin:20261215T150000",
        "ORGANIZER;CN=\"Lindqvist, Elin\":mailto:elin@northwind.example",
        "UID:abc-123@google.com", "SEQUENCE:2",
        "ATTENDEE;CUTYPE=INDIVIDUAL;ROLE=REQ-PARTICIPANT;PARTSTAT=NEEDS-ACTION;CN=Me;X-NUM-GUESTS=0:mailto:me@spider.test",
        "ATTENDEE;CN=Maya Chen:MAILTO:maya@lease.example",
        "SUMMARY:Q4 review\\, part 2", "LOCATION:Room 4\\; 2nd floor",
        "DESCRIPTION:A very long description that is folded across lines because it is longer than seventy",
        " -five octets as the standard requires.",
        "BEGIN:VALARM", "ACTION:DISPLAY", "DESCRIPTION:Reminder", "TRIGGER:-PT10M", "END:VALARM",
        "END:VEVENT", "END:VCALENDAR", "",
    ].joined(separator: "\r\n")

    @Test func parsesAGoogleStyleInvite() throws {
        let invite = try #require(CalendarInvite.parse(Data(Self.ics.utf8)))
        #expect(invite.method == "REQUEST" && invite.isRequest)
        #expect(invite.uid == "abc-123@google.com" && invite.sequence == 2)
        #expect(invite.summary == "Q4 review, part 2")
        #expect(invite.location == "Room 4; 2nd floor")
        #expect(invite.organizer == MailAddress(name: "Lindqvist, Elin", address: "elin@northwind.example"))   // comma inside a quoted name
        #expect(invite.attendees.map(\.address) == ["me@spider.test", "maya@lease.example"])
        // 14:00 in Berlin on 15 Dec is 13:00 UTC, whatever this Mac's time zone is.
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        let start = try #require(invite.start)
        #expect(utc.dateComponents([.day, .hour, .minute], from: start) == DateComponents(day: 15, hour: 13, minute: 0))
        #expect(invite.end?.timeIntervalSince(start) == 3600)
        #expect(!invite.allDay)
    }

    @Test func utcAllDayAndCancel() throws {
        func event(_ lines: [String], method: String = "REQUEST") -> CalendarInvite? {
            CalendarInvite.parse(Data((["BEGIN:VCALENDAR", "METHOD:\(method)", "BEGIN:VEVENT", "UID:u1"] + lines + ["END:VEVENT", "END:VCALENDAR"]).joined(separator: "\n").utf8))
        }
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        let z = try #require(event(["DTSTART:20261215T130000Z", "SUMMARY:Call"]))
        let zStart = try #require(z.start)
        #expect(utc.component(.hour, from: zStart) == 13)
        let day = try #require(event(["DTSTART;VALUE=DATE:20261224", "SUMMARY:Holiday"]))
        let dayStart = try #require(day.start)
        #expect(day.allDay && Calendar.current.component(.day, from: dayStart) == 24)
        #expect(event(["SUMMARY:Off"], method: "CANCEL")?.isCancelled == true)
        #expect(CalendarInvite.parse(Data("BEGIN:VCALENDAR\nBEGIN:VEVENT\nSUMMARY:no uid\nEND:VEVENT\nEND:VCALENDAR".utf8)) == nil)
        #expect(CalendarInvite.parse(Data("not a calendar".utf8)) == nil)
    }

    @Test func replyEchoesTheEventAndNamesTheAnswer() throws {
        let invite = try #require(CalendarInvite.parse(Data(Self.ics.utf8)))
        let me = MailAddress(name: "Me", address: "me@spider.test")
        let ics = invite.replyICS(.accepted, me: me, now: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(ics.contains("METHOD:REPLY\r\n") && ics.contains("UID:abc-123@google.com\r\n") && ics.contains("SEQUENCE:2\r\n"))
        #expect(ics.contains("DTSTART;TZID=Europe/Berlin:20261215T140000\r\n"))                       // exactly as invited
        #expect(ics.contains("ATTENDEE;PARTSTAT=ACCEPTED;CN=\"Me\":mailto:me@spider.test\r\n"))
        #expect(ics.contains("DTSTAMP:20270115T080000Z\r\n"))
        #expect(ics.components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 75 })              // folded
        #expect(CalendarInvite.parse(Data(ics.utf8))?.method == "REPLY")                              // our own output parses

        let mail = try #require(invite.replyMessage(.declined, me: me))
        #expect(mail.to == [MailAddress(name: "Lindqvist, Elin", address: "elin@northwind.example")])
        #expect(mail.subject == "Declined: Q4 review, part 2")
        #expect(mail.attachments.first?.mimeType.contains("method=REPLY") == true)
        #expect(String(decoding: mail.attachments[0].data, as: UTF8.self).contains("PARTSTAT=DECLINED"))
    }

    @Test func foundInsideAMessage() throws {
        let raw = (["From: Elin <elin@northwind.example>", "To: me@spider.test", "Subject: Invitation: Q4 review", "MIME-Version: 1.0",
                    "Content-Type: multipart/mixed; boundary=\"b\"", "", "--b", "Content-Type: text/plain", "", "You are invited.", "--b",
                    "Content-Type: text/calendar; charset=utf-8; method=REQUEST", "Content-Transfer-Encoding: base64", "",
                    Data(Self.ics.utf8).base64EncodedString(options: .lineLength76Characters), "--b--", ""]).joined(separator: "\r\n")
        #expect(CalendarInvite.find(inRaw: Data(raw.utf8))?.summary == "Q4 review, part 2")
        #expect(CalendarInvite.find(inRaw: Data("Subject: plain\r\n\r\nNo invite here.\r\n".utf8)) == nil)
    }
}

@Suite struct AliasReplyTests {
    let main = MailAddress(name: "Me", address: "me@spider.test")
    let sales = MailAddress(name: "Sales", address: "sales@spider.test")

    func raw(to: String, cc: String = "") -> Data {
        Data("From: Elin <elin@northwind.example>\r\nTo: \(to)\r\n\(cc.isEmpty ? "" : "Cc: \(cc)\r\n")Subject: Quote\r\nMessage-ID: <q@northwind.example>\r\n\r\nCan you quote?\r\n".utf8)
    }

    @Test func replyGoesFromTheAddressItWasSentTo() throws {
        let viaAlias = try ComposeFactory.make(.reply, original: raw(to: "Sales@Spider.test"), identities: [main, sales])
        #expect(viaAlias.from == sales)
        #expect(try ComposeFactory.make(.reply, original: raw(to: "me@spider.test"), identities: [main, sales]).from == main)
        #expect(try ComposeFactory.make(.reply, original: raw(to: "someone@else.example"), identities: [main, sales]).from == main)   // e.g. Bcc or a list
    }

    @Test func replyAllDropsAllMyAddresses() throws {
        let m = try ComposeFactory.make(.replyAll, original: raw(to: "sales@spider.test, maya@lease.example", cc: "me@spider.test"), identities: [main, sales])
        #expect(m.from == sales)
        #expect(m.to.map(\.address) == ["elin@northwind.example", "maya@lease.example"])
        #expect(m.cc.isEmpty)
    }
}
