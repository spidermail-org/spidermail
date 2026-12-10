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
    /// Called with a message row ID when "Copy Code" is pressed on a notification.
    var onCopyCode: ((Int64) -> Void)?

    /// Notifications for mail with a one-time code carry a "Copy Code" button. The code itself is
    /// never put in the notification (macOS stores those outside our encrypted database): the
    /// button names the message, and the app reads the code from its own store when pressed.
    nonisolated static let codeCategory = "sign-in-code"
    nonisolated static let copyCodeAction = "copy-code"

    /// Call once at launch, before any notification is posted or answered.
    func registerCategories() {
        // No `.foreground`: copying must not pull Spider Mail in front of the page asking for the code.
        let copy = UNNotificationAction(identifier: Self.copyCodeAction, title: "Copy Code", options: [])
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.codeCategory, actions: [copy], intentIdentifiers: [])])
    }

    private var center: UNUserNotificationCenter { .current() }

    /// Posts notifications for `messages` (newest first). More than three at once become one
    /// summary, so a burst of mail does not stack a wall of banners. Permission is asked the first
    /// time there is something to show, not at launch.
    /// `withCode`: row IDs of messages in which a one-time code was found. Those always get a
    /// notification of their own, with the Copy Code button, and never fold into a summary.
    func notify(_ all: [StoredMessage], withCode: Set<Int64> = [], accountLabel: String?) async {
        guard !all.isEmpty, await authorized() else { return }
        let coded = all.filter { $0.id.map(withCode.contains) ?? false }
        var messages = all.filter { !($0.id.map(withCode.contains) ?? false) }
        if messages.count > 3 {
            let content = UNMutableNotificationContent()
            content.title = "\(messages.count) new messages"
            let senders = Array(NSOrderedSet(array: messages.map(Self.sender))) as? [String] ?? []
            content.body = "From " + ListFormatter.localizedString(byJoining: Array(senders.prefix(3)) + (senders.count > 3 ? ["others"] : []))
            if let accountLabel { content.subtitle = accountLabel }
            content.sound = Self.sound()
            content.threadIdentifier = accountLabel ?? "mail"
            try? await center.add(UNNotificationRequest(identifier: "summary-\(UUID().uuidString)", content: content, trigger: nil))
            messages = []
        }
        for message in coded + messages {
            guard let id = message.id else { continue }
            let content = UNMutableNotificationContent()
            content.title = Self.sender(message)
            content.body = message.subject.isEmpty ? "(no subject)" : message.subject
            if let accountLabel { content.subtitle = accountLabel }
            content.sound = Self.sound()
            content.threadIdentifier = message.threadID ?? "mail-\(id)"
            content.userInfo = ["messageRowID": id]
            if withCode.contains(id) { content.categoryIdentifier = Self.codeCategory }
            try? await center.add(UNNotificationRequest(identifier: Self.identifier(id), content: content, trigger: nil))
        }
    }

    // MARK: Sound

    /// UserDefaults key: "default" (the macOS sound), "none", or a system sound's name ("Glass").
    static let soundKey = "notificationSound"

    /// The sounds macOS ships in /System/Library/Sounds, by name.
    static var systemSounds: [String] {
        let dir = URL(fileURLWithPath: "/System/Library/Sounds")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "aiff" }.map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }

    /// The sound for the next notification. A named sound must be in the app container's
    /// Library/Sounds (where macOS looks for notification sounds), so it is copied there first.
    static func sound() -> UNNotificationSound? {
        let choice = UserDefaults.standard.string(forKey: soundKey) ?? "default"
        switch choice {
        case "default": return .default
        case "none": return nil
        default:
            guard let file = installSound(choice) else { return .default }
            return UNNotificationSound(named: UNNotificationSoundName(file))
        }
    }

    /// Copies /System/Library/Sounds/<name>.aiff into the container's Library/Sounds once.
    /// Returns the file name, or nil when there is no such system sound.
    @discardableResult
    static func installSound(_ name: String) -> String? {
        guard systemSounds.contains(name),
              let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first else { return nil }
        let file = "\(name).aiff"
        let dir = library.appendingPathComponent("Sounds", isDirectory: true)
        let target = dir.appendingPathComponent(file)
        if !FileManager.default.fileExists(atPath: target.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: URL(fileURLWithPath: "/System/Library/Sounds/\(file)"), to: target)
        }
        return FileManager.default.fileExists(atPath: target.path) ? file : nil
    }

    /// Plays the choice once, when it is picked in Settings.
    static func preview(_ choice: String) {
        switch choice {
        case "none": return
        case "default": NSSound.beep()
        default: NSSound(named: NSSound.Name(choice))?.play()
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
        case .notDetermined: return (try? await center.requestAuthorization(options: Self.options)) ?? false
        default: return false
        }
    }

    /// `.badge` is part of the request: once an app has notification settings, macOS shows the
    /// Dock count only when its "Badge application icon" setting exists and is on.
    func status() async -> UNAuthorizationStatus { await center.notificationSettings().authorizationStatus }

    /// Asked from the welcome steps. macOS shows its prompt only the first time.
    func requestPermission() async -> Bool { (try? await center.requestAuthorization(options: Self.options)) ?? false }

    private static let options: UNAuthorizationOptions = [.alert, .sound, .badge]

    /// Permission given by an earlier build did not include the badge. Asking again when already
    /// allowed shows no prompt; it only adds the missing setting. Returns the state for the debug log.
    func allowBadgeIfPermitted() async -> String {
        var settings = await center.notificationSettings()
        #if DEBUG
        // Diagnosis: ask macOS anyway and print what it answers (it says why when it refuses).
        if ProcessInfo.processInfo.environment["SPIDER_DEV_NOTIFY_ASK"] == "1" {
            do { FileHandle.standardError.write(Data("[spider-mail] ask: granted \(try await center.requestAuthorization(options: Self.options))\n".utf8)) }
            catch { FileHandle.standardError.write(Data("[spider-mail] ask: error \(error)\n".utf8)) }
        }
        #endif
        if settings.authorizationStatus == .authorized, settings.badgeSetting == .notSupported {
            _ = try? await center.requestAuthorization(options: Self.options)
            settings = await center.notificationSettings()
        }
        return "notifications \(settings.authorizationStatus.rawValue), badge setting \(settings.badgeSetting.rawValue)"
    }

    // MARK: UNUserNotificationCenterDelegate

    /// While the app is in front the list already shows the new mail: no banner.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        await MainActor.run { NSApp.isActive } ? [] : [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = (response.notification.request.content.userInfo["messageRowID"] as? NSNumber)?.int64Value
        if response.actionIdentifier == Self.copyCodeAction {
            if let id { await MainActor.run { MailNotifier.shared.onCopyCode?(id) } }
            return
        }
        await MainActor.run {
            NSApp.activate()
            MailNotifier.shared.onOpen?(id)
        }
    }
}
