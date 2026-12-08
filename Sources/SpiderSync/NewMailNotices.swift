import Foundation
import SpiderStore

/// Which newly synced messages deserve a notification. Deliberately quiet: only unread mail in
/// Primary, from someone other than you, that is actually recent. Mail sorted into Updates or
/// Promos, mail you moved back into the inbox, and a first sync never notify.
public enum NewMailNotices {
    /// Messages older than this when they arrive are not "new" (e.g. moved back from Archive).
    public static let maxAge: TimeInterval = 3 * 24 * 3600

    /// `myAddresses`: the addresses of the account the mail arrived in (its own and its aliases),
    /// so a copy of what you sent from it stays quiet. Not your other accounts' addresses: a
    /// message from one of your accounts to another is incoming mail.
    public static func worthNotifying(_ report: AccountSyncer.FolderReport, messages: [StoredMessage],
                                      myAddresses: [String], now: Date = Date()) -> [StoredMessage] {
        guard !report.isInitial, !report.addedUIDs.isEmpty else { return [] }
        let added = Set(report.addedUIDs)
        let mine = Set(myAddresses.map { $0.lowercased() })
        return messages
            .filter { added.contains($0.uid) && $0.mailbox == report.folder }
            .filter { !$0.seen && $0.category == .primary }
            .filter { !mine.contains($0.fromAddress.lowercased()) }
            .filter { ($0.date.map { now.timeIntervalSince($0) <= maxAge }) ?? true }
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }
}
