import Foundation
import SpiderStore

/// Snooze times, as in most mail apps. A day without a time means 8:00.
public enum SnoozePreset: String, CaseIterable, Sendable {
    case laterToday, tomorrow, thisWeekend, nextWeek

    public var title: String {
        switch self {
        case .laterToday: "Later today"
        case .tomorrow: "Tomorrow"
        case .thisWeekend: "This weekend"
        case .nextWeek: "Next week"
        }
    }

    /// Later today = 18:00 (or 3 hours from now when it is already past 15:00); tomorrow = 8:00;
    /// this weekend = Saturday 9:00 (next Saturday if it is already the weekend); next week =
    /// Monday 8:00.
    public func date(from now: Date = Date(), calendar: Calendar = .current) -> Date {
        let startOfToday = calendar.startOfDay(for: now)
        func at(_ day: Date, _ hour: Int) -> Date { calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)! }
        switch self {
        case .laterToday:
            let six = at(startOfToday, 18)
            return six.timeIntervalSince(now) >= 3 * 3600 ? six : now.addingTimeInterval(3 * 3600)
        case .tomorrow:
            return at(calendar.date(byAdding: .day, value: 1, to: startOfToday)!, 8)
        case .thisWeekend:
            let saturday = calendar.nextDate(after: startOfToday, matching: DateComponents(weekday: 7), matchingPolicy: .nextTime)!
            return at(saturday, 9)
        case .nextWeek:
            let monday = calendar.nextDate(after: startOfToday, matching: DateComponents(weekday: 2), matchingPolicy: .nextTime)!
            return at(monday, 8)
        }
    }
}

extension AccountSyncer {
    public static let snoozedFolderName = "Snoozed"

    public enum SnoozeError: Error, Equatable, CustomStringConvertible {
        case noMessageID
        case alreadySnoozedFolder

        public var description: String {
            switch self {
            case .noMessageID: "This message has no Message-ID, so it could not be found again to wake it."
            case .alreadySnoozedFolder: "Already in Snoozed."
            }
        }
    }

    /// Snoozes messages: records when each comes back, and queues a move to the Snoozed folder
    /// (created on the server if needed) with the usual undo window.
    public func snooze(mailbox: String, messages: [StoredMessage], until: Date,
                       undoWindow: TimeInterval = defaultUndoWindow) async throws -> UndoTicket {
        guard mailbox != Self.snoozedFolderName else { throw SnoozeError.alreadySnoozedFolder }
        let ids = messages.compactMap(\.messageID)
        guard ids.count == messages.count, !ids.isEmpty else { throw SnoozeError.noMessageID }
        try await ensureSnoozedFolder()
        try store.saveSnoozes(ids.map { SnoozeRecord(accountID: accountID, messageID: $0, originalMailbox: mailbox, until: until) })
        let change = PendingChange(accountID: accountID, mailbox: mailbox, kind: .move, uids: messages.map(\.uid),
                                   target: Self.snoozedFolderName, notBefore: Date().addingTimeInterval(undoWindow))
        let queued = try store.enqueue(change)
        return UndoTicket(changeID: queued.id!, kind: .move, accountID: accountID, mailbox: mailbox, uids: messages.map(\.uid))
    }

    /// Undo of a snooze: cancels the queued move and forgets the wake-up.
    public func undoSnooze(_ ticket: UndoTicket, messageIDs: [String]) throws -> Bool {
        guard try store.cancelPendingMove(id: ticket.changeID) else { return false }
        try store.removeSnoozes(accountID: accountID, messageIDs: messageIDs)
        return true
    }

    func ensureSnoozedFolder() async throws {
        guard try store.folder(accountID: accountID, name: Self.snoozedFolderName) == nil else { return }
        try await exclusive { try await session.createFolder(Self.snoozedFolderName) }
        try await syncFolderList()
    }

    /// Brings back every snooze that is due: marks the messages unread and moves them from
    /// Snoozed to where they were. Messages no longer in Snoozed (moved elsewhere by you or
    /// another device) just lose their wake-up. Returns how many came back.
    @discardableResult
    public func wakeDueSnoozes(now: Date = Date()) async throws -> Int {
        let due = try store.dueSnoozes(accountID: accountID, now: now)
        guard !due.isEmpty, try store.folder(accountID: accountID, name: Self.snoozedFolderName) != nil else {
            try store.removeSnoozes(accountID: accountID, messageIDs: due.map(\.messageID))
            return 0
        }
        _ = try await syncFolder(Self.snoozedFolderName)  // current UIDs in Snoozed
        let inSnoozed = try store.messages(accountID: accountID, mailbox: Self.snoozedFolderName, limit: 10_000)
        var woken = 0
        let folders = try store.folders(accountID: accountID)
        let inbox = folders.first { $0.role == FolderRole.inbox.rawValue }?.name ?? "INBOX"
        for (original, records) in Dictionary(grouping: due, by: \.originalMailbox) {
            // The folder it came from may have been deleted or renamed since: wake it in the inbox
            // rather than leave it in Snoozed forever.
            let destination = folders.contains { $0.name == original && $0.selectable } ? original : inbox
            let wanted = Set(records.map(\.messageID))
            let uids = inSnoozed.filter { $0.messageID.map(wanted.contains) ?? false }.map { UInt32($0.uid) }
            if !uids.isEmpty {
                try await exclusive {
                    _ = try await select(Self.snoozedFolderName)
                    try await session.setFlag(.seen, to: false, uids: uids)  // back as new
                    try await session.move(uids: uids, to: destination)
                }
                woken += uids.count
            }
            try store.removeSnoozes(accountID: accountID, messageIDs: Array(wanted))
        }
        _ = try await syncFolder(Self.snoozedFolderName)
        for destination in Set(due.map(\.originalMailbox) + [inbox]) { _ = try? await syncFolder(destination) }
        return woken
    }
}
