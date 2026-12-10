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

    /// A one-time code is useless after a few minutes; older sign-in mail is not announced.
    public static let codeMaxAge: TimeInterval = 15 * 60
    /// At most this many per sync: each one costs a body download before its notification.
    public static let codeLimit = 3

    /// New mail that may carry a one-time code, in any tab: providers file such mail under
    /// Updates, where it would never notify, yet it is the mail you are waiting for right now.
    /// Every fresh unread arrival is a candidate, because the subject often gives no hint
    /// ("Hi", with "Your OTP is 678969" inside); mail whose subject does say so comes first.
    /// The caller reads each body and announces a code only where one is really found
    /// (`isCodeMail`).
    public static func possibleCodeMail(_ report: AccountSyncer.FolderReport, messages: [StoredMessage],
                                        now: Date = Date()) -> [StoredMessage] {
        guard !report.isInitial, !report.addedUIDs.isEmpty else { return [] }
        let added = Set(report.addedUIDs)
        func hinted(_ m: StoredMessage) -> Bool { SignInMail.isSensitive(subject: m.subject, snippet: m.snippet) }
        return Array(messages
            .filter { added.contains($0.uid) && $0.mailbox == report.folder && !$0.seen }
            .filter { ($0.date.map { abs(now.timeIntervalSince($0)) <= codeMaxAge }) ?? false }
            .sorted { a, b in
                hinted(a) != hinted(b) ? hinted(a) : (a.date ?? .distantPast) > (b.date ?? .distantPast)
            }
            .prefix(codeLimit))
    }

    /// The one-time code in a message, once its text is known: the message must read as sign-in
    /// mail and hold exactly one plausible code.
    public static func code(subject: String, text: String) -> String? {
        guard SignInMail.isSensitive(subject: subject, body: text) else { return nil }
        return SignInMail.code(subject: subject, text: text)
    }
}
