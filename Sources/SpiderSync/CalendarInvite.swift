import Foundation
import SwiftMail

/// A meeting invitation found in a message (an iCalendar part, RFC 5545), and the reply to it
/// (iTIP REPLY, RFC 5546). Only what the reader shows and a reply needs is parsed; the original
/// .ics can still be opened in Calendar.
public struct CalendarInvite: Equatable, Sendable {
    public enum Answer: String, Sendable, CaseIterable {
        case accepted = "ACCEPTED", tentative = "TENTATIVE", declined = "DECLINED"
        public var label: String { switch self { case .accepted: "Accept"; case .tentative: "Maybe"; case .declined: "Decline" } }
        public var past: String { switch self { case .accepted: "Accepted"; case .tentative: "Tentatively accepted"; case .declined: "Declined" } }
    }

    /// REQUEST for an invitation, CANCEL when the organizer called it off, REPLY for someone's answer.
    public var method: String
    public var uid: String
    public var sequence: Int
    public var summary: String
    public var location: String?
    public var start: Date?
    public var end: Date?
    public var allDay: Bool
    public var organizer: MailAddress?
    public var attendees: [MailAddress]
    /// The raw DTSTART line, echoed in a reply exactly as it came (time zone parameters included).
    var startLine: String?
    var organizerLine: String?
    var recurrenceLine: String?
    /// The .ics data, for "Add to Calendar".
    public var data: Data

    public var isRequest: Bool { method == "REQUEST" }
    public var isCancelled: Bool { method == "CANCEL" }

    /// The invitation in a raw message: a text/calendar part or an .ics attachment.
    public static func find(inRaw raw: Data) -> CalendarInvite? {
        guard let message = try? EMLParser.parse(raw) else { return nil }
        for part in message.parts {
            let type = part.contentType.lowercased()
            let isCalendar = type.hasPrefix("text/calendar") || type.hasPrefix("application/ics") || (part.filename ?? "").lowercased().hasSuffix(".ics")
            guard isCalendar, let data = part.decodedData() ?? part.data, let invite = parse(data) else { continue }
            return invite
        }
        return nil
    }

    public static func parse(_ data: Data) -> CalendarInvite? {
        let text = String(decoding: data, as: UTF8.self)
        // Unfold: a line starting with a space or tab continues the one before (RFC 5545 3.1).
        var lines: [String] = []
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if let first = raw.first, first == " " || first == "\t", !lines.isEmpty { lines[lines.count - 1] += raw.dropFirst() } else { lines.append(raw) }
        }
        var method = "REQUEST"
        var inEvent = false, depth = 0
        var fields: [String: (params: String, value: String, line: String)] = [:]
        var attendees: [MailAddress] = []
        for line in lines {
            guard let colon = Self.valueSeparator(in: line) else { continue }
            let head = String(line[..<colon]), value = String(line[line.index(after: colon)...])
            let name = head.split(separator: ";", maxSplits: 1).first.map { $0.uppercased() } ?? ""
            let params = head.contains(";") ? String(head[head.index(after: head.firstIndex(of: ";")!)...]) : ""
            if name == "BEGIN" {
                if value.uppercased() == "VEVENT", !inEvent { inEvent = true; depth = 0 } else if inEvent { depth += 1 }
                continue
            }
            if name == "END" {
                if inEvent, depth > 0 { depth -= 1 } else if value.uppercased() == "VEVENT" { break }
                continue
            }
            if !inEvent { if name == "METHOD" { method = value.uppercased().trimmingCharacters(in: .whitespaces) }; continue }
            guard depth == 0 else { continue }  // inside VALARM etc.
            if name == "ATTENDEE" {
                if let a = address(value: value, params: params) { attendees.append(a) }
            } else if fields[name] == nil {
                fields[name] = (params, value, line)
            }
        }
        guard let uid = fields["UID"]?.value, !uid.isEmpty else { return nil }
        let start = fields["DTSTART"].flatMap { date($0.value, params: $0.params) }
        let end = fields["DTEND"].flatMap { date($0.value, params: $0.params) }
        return CalendarInvite(
            method: method, uid: uid, sequence: Int(fields["SEQUENCE"]?.value ?? "") ?? 0,
            summary: unescape(fields["SUMMARY"]?.value ?? "(no title)"),
            location: fields["LOCATION"].map { unescape($0.value) }.flatMap { $0.isEmpty ? nil : $0 },
            start: start?.date, end: end?.date, allDay: start?.allDay ?? false,
            organizer: fields["ORGANIZER"].flatMap { address(value: $0.value, params: $0.params) },
            attendees: attendees, startLine: fields["DTSTART"]?.line, organizerLine: fields["ORGANIZER"]?.line,
            recurrenceLine: fields["RECURRENCE-ID"]?.line, data: data)
    }

    /// The colon that ends the property name and parameters (colons inside quoted parameters do not count).
    static func valueSeparator(in line: String) -> String.Index? {
        var quoted = false
        for i in line.indices {
            if line[i] == "\"" { quoted.toggle() } else if line[i] == ":", !quoted { return i }
        }
        return nil
    }

    static func address(value: String, params: String) -> MailAddress? {
        let lower = value.lowercased()
        guard lower.hasPrefix("mailto:") else { return nil }
        let address = String(value.dropFirst(7)).trimmingCharacters(in: .whitespaces)
        guard address.contains("@") else { return nil }
        var name: String?
        for param in splitParams(params) where param.uppercased().hasPrefix("CN=") {
            name = String(param.dropFirst(3)).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        return MailAddress(name: name?.isEmpty == true ? nil : name, address: address)
    }

    static func splitParams(_ params: String) -> [String] {
        var out: [String] = [], current = "", quoted = false
        for ch in params {
            if ch == "\"" { quoted.toggle(); current.append(ch) } else if ch == ";", !quoted { out.append(current); current = "" } else { current.append(ch) }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// 20261215T140000Z (UTC), 20261215T140000 with TZID=Europe/Berlin (or floating: local time),
    /// or 20261215 (all day).
    static func date(_ value: String, params: String) -> (date: Date, allDay: Bool)? {
        let v = value.trimmingCharacters(in: .whitespaces)
        var calendar = Calendar(identifier: .gregorian)
        var zone = TimeZone.current
        for param in splitParams(params) where param.uppercased().hasPrefix("TZID=") {
            let id = String(param.dropFirst(5)).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            if let known = TimeZone(identifier: id) { zone = known }
        }
        let digits = v.filter(\.isNumber)
        func part(_ from: Int, _ length: Int) -> Int? {
            guard digits.count >= from + length else { return nil }
            let s = digits.index(digits.startIndex, offsetBy: from)
            return Int(digits[s..<digits.index(s, offsetBy: length)])
        }
        guard let year = part(0, 4), let month = part(4, 2), let day = part(6, 2) else { return nil }
        if !v.uppercased().contains("T") {
            calendar.timeZone = .current
            return calendar.date(from: DateComponents(year: year, month: month, day: day)).map { ($0, true) }
        }
        if v.uppercased().hasSuffix("Z") { zone = TimeZone(identifier: "UTC")! }
        calendar.timeZone = zone
        guard let hour = part(8, 2), let minute = part(10, 2) else { return nil }
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: part(12, 2) ?? 0)).map { ($0, false) }
    }

    static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\,", with: ",").replacingOccurrences(of: "\\;", with: ";").replacingOccurrences(of: "\\\\", with: "\\")
    }

    // MARK: Reply

    /// The iCalendar REPLY for `me` answering this invitation.
    public func replyICS(_ answer: Answer, me: MailAddress, now: Date = Date()) -> String {
        let stamp = now.formatted(Date.VerbatimFormatStyle(
            format: "\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)T\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)Z",
            timeZone: TimeZone(identifier: "UTC")!, calendar: Calendar(identifier: .gregorian)))
        func escape(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ";", with: "\\;").replacingOccurrences(of: ",", with: "\\,")
                .replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\r", with: "")
        }
        let cn = me.name.map { ";CN=\"\($0.replacingOccurrences(of: "\"", with: ""))\"" } ?? ""
        var lines = ["BEGIN:VCALENDAR", "PRODID:-//Spider Mail//EN", "VERSION:2.0", "METHOD:REPLY", "BEGIN:VEVENT",
                     "UID:\(uid)", "SEQUENCE:\(sequence)", "DTSTAMP:\(stamp)"]
        if let startLine { lines.append(startLine) }
        if let recurrenceLine { lines.append(recurrenceLine) }
        if let organizerLine { lines.append(organizerLine) }
        lines.append("ATTENDEE;PARTSTAT=\(answer.rawValue)\(cn):mailto:\(me.address)")
        lines.append("SUMMARY:\(escape(summary))")
        lines += ["END:VEVENT", "END:VCALENDAR"]
        // Lines copied from the invitation (UID, DTSTART, ORGANIZER...) must stay one line each: a
        // stray line break in them would add properties of the sender's choosing to our reply.
        return lines.map { line in
            var scalars = String.UnicodeScalarView()
            scalars.append(contentsOf: line.unicodeScalars.filter { $0.value >= 0x20 || $0 == "\t" })
            return Self.fold(String(scalars))
        }.joined(separator: "\r\n") + "\r\n"
    }

    /// Lines longer than 75 bytes are folded with CRLF + space (RFC 5545 3.1).
    static func fold(_ line: String) -> String {
        var out = "", count = 0
        for ch in line {
            let size = String(ch).utf8.count
            if count + size > 73 { out += "\r\n "; count = 1 }
            out.append(ch); count += size
        }
        return out
    }

    /// The email that carries the reply to the organizer. nil when there is no organizer to tell.
    public func replyMessage(_ answer: Answer, me: MailAddress) -> OutgoingMessage? {
        guard let organizer else { return nil }
        let ics = replyICS(answer, me: me)
        return OutgoingMessage(
            from: me, to: [organizer], subject: "\(answer.past): \(summary)",
            text: "\(me.name ?? me.address) has \(answer.past.lowercased()) the invitation \"\(summary)\".",
            attachments: [OutgoingAttachment(filename: "reply.ics", mimeType: "text/calendar; method=REPLY; charset=utf-8", data: Data(ics.utf8))])
    }
}
