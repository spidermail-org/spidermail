import AppKit
import SpiderStore
import UserNotifications

/// New-mail notifications. Which messages qualify is decided by `NewMailNotices` (unread,
/// Primary, recent, not from you). A notification shows the sender and subject, never the body.
/// macOS keeps delivered notifications in its own store, outside our encrypted database, which is
/// why the preview text is left out.
@MainActor
final class MailNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = MailNotifier()

    /// Called with a message row ID when a notification is clicked.
    var onOpen: ((Int64?) -> Void)?

    private var center: UNUserNotificationCenter { .current() }

    /// Posts notifications for `messages` (newest first). More than three at once become one
    /// summary, so a burst of mail does not stack a wall of banners. Permission is asked the first
    /// time there is something to show, not at launch.
    func notify(_ messages: [StoredMessage], accountLabel: String?) async {
        guard !messages.isEmpty, await authorized() else { return }
        if messages.count > 3 {
            let content = UNMutableNotificationContent()
            content.title = "\(messages.count) new messages"
            let senders = Array(NSOrderedSet(array: messages.map(Self.sender))) as? [String] ?? []
            content.body = "From " + ListFormatter.localizedString(byJoining: Array(senders.prefix(3)) + (senders.count > 3 ? ["others"] : []))
            if let accountLabel { content.subtitle = accountLabel }
            content.sound = .default
            content.threadIdentifier = accountLabel ?? "mail"
            try? await center.add(UNNotificationRequest(identifier: "summary-\(UUID().uuidString)", content: content, trigger: nil))
            return
        }
        for message in messages {
            guard let id = message.id else { continue }
            let content = UNMutableNotificationContent()
            content.title = Self.sender(message)
            content.body = message.subject.isEmpty ? "(no subject)" : message.subject
            if let accountLabel { content.subtitle = accountLabel }
            content.sound = .default
            content.threadIdentifier = message.threadID ?? "mail-\(id)"
            content.userInfo = ["messageRowID": id]
            try? await center.add(UNNotificationRequest(identifier: Self.identifier(id), content: content, trigger: nil))
        }
    }

    /// Removes notifications for messages that have been read.
    func clear(rowIDs: [Int64]) {
        center.removeDeliveredNotifications(withIdentifiers: rowIDs.map(Self.identifier))
    }

    static func identifier(_ rowID: Int64) -> String { "mail-\(rowID)" }
    static func sender(_ m: StoredMessage) -> String { m.fromName.isEmpty ? m.fromAddress : m.fromName }

    private func authorized() async -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional: return true
        case .notDetermined: return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        default: return false
        }
    }

    // MARK: UNUserNotificationCenterDelegate

    /// While the app is in front the list already shows the new mail: no banner.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        await MainActor.run { NSApp.isActive } ? [] : [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = (response.notification.request.content.userInfo["messageRowID"] as? NSNumber)?.int64Value
        await MainActor.run {
            NSApp.activate()
            MailNotifier.shared.onOpen?(id)
        }
    }
}
