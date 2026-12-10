import SwiftUI
import UserNotifications

/// The mail provider picked on the accounts step. It only chooses the wording and which sign-in
/// rows the add-account sheet shows; servers still come from `ProviderPresets` by address.
enum MailProvider: String, CaseIterable, Identifiable {
    case gmail, outlook, icloud, yahoo, fastmail, other
    var id: String { rawValue }

    var name: String {
        switch self {
        case .gmail: "Gmail"
        case .outlook: "Outlook"
        case .icloud: "iCloud"
        case .yahoo: "Yahoo"
        case .fastmail: "Fastmail"
        case .other: "Other"
        }
    }
    /// Our own marks: a letter or a system symbol on a tint. No provider logos.
    var symbol: String? {
        switch self {
        case .icloud: "icloud.fill"
        case .other: "at"
        default: nil
        }
    }
    var tint: Color { Theme.accountColor(MailProvider.allCases.firstIndex(of: self) ?? 0) }
    var placeholder: String {
        switch self {
        case .gmail: "you@gmail.com"
        case .outlook: "you@outlook.com"
        case .icloud: "you@icloud.com"
        case .yahoo: "you@yahoo.com"
        case .fastmail: "you@fastmail.com"
        case .other: "you@example.com"
        }
    }
    var title: String { self == .other ? "Add an account" : "Add your \(name) account" }
    var passwordNote: String {
        switch self {
        case .gmail: "An app password from your Google Account works too. Google offers one only when 2-Step Verification is on. It is kept in your Keychain."
        case .outlook: "Microsoft accounts sign in with the button above. An app password works only where your organisation allows it."
        case .icloud: "iCloud needs an app-specific password, made on your Apple Account page. It is kept in your Keychain."
        case .yahoo: "Yahoo needs an app password, made in your Yahoo account security settings. It is kept in your Keychain."
        case .fastmail: "Fastmail needs an app password, made in its settings. It is kept in your Keychain."
        case .other: "Use the password your provider gives for mail apps. It is kept in your Keychain."
        }
    }
    var showsGoogle: Bool { self == .gmail || self == .other }
    var showsMicrosoft: Bool { self == .outlook || self == .other }
}

/// First launch: what the app is, what it promises, notifications, the first account, a few keys.
/// Shown over the main window until an account is added and the last step is passed.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var step = Step.welcome
    @State private var notifications: UNAuthorizationStatus = .notDetermined
    @State private var forward = true

    enum Step: Int, CaseIterable { case welcome, promise, notifications, accounts, ready }

    var body: some View {
        ZStack {
            WindowBackground().ignoresSafeArea()
            VStack(spacing: 0) {
                Spacer(minLength: 40)
                Group {
                    switch step {
                    case .welcome: welcome
                    case .promise: promise
                    case .notifications: notificationsStep
                    case .accounts: accountsStep
                    case .ready: ready
                    }
                }
                .frame(maxWidth: 560)
                .id(step)
                .transition(.asymmetric(
                    insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                    removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
                Spacer(minLength: 24)
                controls
                dots.padding(.top, 18).padding(.bottom, 34)
            }
            .padding(.horizontal, 40)
        }
        .task { notifications = await MailNotifier.shared.status() }
        // Back from System Settings: read the permission again, and add the Dock count to it.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                _ = await MailNotifier.shared.allowBadgeIfPermitted()
                notifications = await MailNotifier.shared.status()
            }
        }
        .onChange(of: model.accounts.count) { old, new in
            if step == .accounts, new > old, old == 0 { go(.ready) }
        }
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
            heading("Welcome to Spider Mail", "A Mac mail app whose privacy you can check for yourself. It is open source, and it shows you every connection it makes.")
        }
    }

    private var promise: some View {
        VStack(spacing: 22) {
            heading("What it does with your mail", "Four things that stay true, and where to check them.")
            VStack(spacing: 0) {
                promiseRow("server.rack", "Talks to your mail provider",
                           "Nothing else is contacted unless you click something that needs it, such as a link or Load Images, or switch it on in Settings.")
                Rectangle().fill(Theme.cardBorder).frame(height: 1).padding(.leading, 52)
                promiseRow("lock", "Keeps mail encrypted on this Mac",
                           "There is no Spider Mail account and no server of ours. The key is in your Keychain.")
                Rectangle().fill(Theme.cardBorder).frame(height: 1).padding(.leading, 52)
                promiseRow("eye.slash", "Removes trackers",
                           "Tracking pixels are taken out of messages, and remote images stay off unless you load them or turn them on in Settings.")
                Rectangle().fill(Theme.cardBorder).frame(height: 1).padding(.leading, 52)
                promiseRow("list.bullet.rectangle", "Shows its connections",
                           "Window › Network Activity lists every connection the app caused, with the reason.")
            }
            .padding(.vertical, 4)
            .card()
        }
    }

    private var notificationsStep: some View {
        VStack(spacing: 22) {
            NotificationDemo()
            heading("Know when someone writes", "Only mail from people, never newsletters or receipts. A notification shows the sender and subject, not the message text.")
            switch notifications {
            case .denied:
                hint("gearshape", "Notifications are off for Spider Mail. Open System Settings, turn on Allow notifications, then come back.")
            case .authorized, .provisional:
                hint("checkmark.circle", "Notifications are on. The Dock icon also shows how many conversations from people are unread.")
            default:
                hint("gearshape", "You can change this any time in System Settings.")
            }
        }
    }

    private var accountsStep: some View {
        VStack(spacing: 22) {
            heading("Add your mail account", "Pick your provider. You can add more accounts later from the sidebar.")
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(132), spacing: 12), count: 3), spacing: 12) {
                ForEach(MailProvider.allCases) { provider in
                    Button {
                        model.addAccountProvider = provider
                        model.showAddAccount = true
                    } label: { ProviderTile(provider: provider) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add a \(provider.name) account")
                }
            }
            if !model.accounts.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(model.accounts) { account in
                        Label(account.email, systemImage: "checkmark.circle.fill")
                            .font(.system(size: 13)).foregroundStyle(Theme.accent)
                    }
                }
            }
        }
    }

    private var ready: some View {
        VStack(spacing: 22) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(Theme.accent)
            heading("You are set", "Your mail is downloading now. A few keys worth knowing:")
            VStack(spacing: 0) {
                keyRow("⌘N", "Write a new message")
                Rectangle().fill(Theme.cardBorder).frame(height: 1)
                keyRow("/", "Search, with filters such as from: and is:unread")
                Rectangle().fill(Theme.cardBorder).frame(height: 1)
                keyRow("J  K", "Move down and up the list")
                Rectangle().fill(Theme.cardBorder).frame(height: 1)
                keyRow("E  #", "Archive, move to Trash")
                Rectangle().fill(Theme.cardBorder).frame(height: 1)
                keyRow("⌘,", "Settings: appearance, signatures, AI (off until you turn it on)")
            }
            .padding(.vertical, 4)
            .frame(maxWidth: 460)
            .card()
        }
    }

    // MARK: Controls

    @ViewBuilder private var controls: some View {
        HStack(spacing: 12) {
            if step != .welcome {
                RoundIconButton(systemImage: "chevron.left", help: "Back", tipAbove: true) { go(Step(rawValue: step.rawValue - 1) ?? .welcome) }
            }
            switch step {
            case .welcome, .promise:
                primary("Continue") { next() }
            case .notifications:
                if notifications == .notDetermined {
                    Button("Not Now") { next() }
                        .buttonStyle(.plain).font(.system(size: 13.5, weight: .medium)).foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                    primary("Allow Notifications") {
                        Task {
                            _ = await MailNotifier.shared.requestPermission()
                            notifications = await MailNotifier.shared.status()
                            next()
                        }
                    }
                } else if notifications == .denied {
                    Button("Not Now") { next() }
                        .buttonStyle(.plain).font(.system(size: 13.5, weight: .medium)).foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                    primary("Open System Settings") { BrowserHandoff.openNotificationSettings() }
                } else {
                    primary("Continue") { next() }
                }
            case .accounts:
                primary("Continue", enabled: !model.accounts.isEmpty) { next() }
            case .ready:
                primary("Open Inbox") { model.finishOnboarding() }
            }
        }
        .frame(height: 40)
    }

    private var dots: some View {
        HStack(spacing: 7) {
            ForEach(Step.allCases, id: \.self) { item in
                Circle().fill(item == step ? Theme.accent : Theme.cardBorder).frame(width: 6, height: 6)
            }
        }
        .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
    }

    private func next() { go(Step(rawValue: step.rawValue + 1) ?? .ready) }

    private func go(_ to: Step) {
        forward = to.rawValue > step.rawValue
        withAnimation(.snappy(duration: 0.28)) { step = to }
    }

    // MARK: Pieces

    private func heading(_ title: String, _ text: String) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.system(size: 26, weight: .bold))
            Text(text).font(.system(size: 14.5)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func hint(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol).font(.system(size: 12.5)).foregroundStyle(.secondary)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }

    private func promiseRow(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(Theme.accent)
                .frame(width: 30, height: 30).background(Theme.selection, in: .rect(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5, weight: .semibold))
                Text(text).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
    }

    private func keyRow(_ keys: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            Text(keys).font(.system(size: 12, weight: .semibold, design: .monospaced))
                .frame(width: 54, height: 24).background(Theme.field, in: .rect(cornerRadius: 6))
            Text(text).font(.system(size: 13))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func primary(_ title: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 26).frame(height: 40)
                .background(enabled ? Theme.accent : Theme.accent.opacity(0.35), in: .capsule)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .keyboardShortcut(.defaultAction)
    }
}

/// Three made-up notifications arriving one after another, the newest on top, as they do on screen.
/// Sender and subject only: that is all a real one shows.
private struct NotificationDemo: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: [Sample] = []

    struct Sample: Identifiable, Equatable {
        let id: Int
        let name: String, address: String, subject: String, age: String
    }
    private static let samples = [
        Sample(id: 0, name: "Priya Nair", address: "priya@example.com", subject: "Photos from the weekend", age: "12 min ago"),
        Sample(id: 1, name: "Jonas Weber", address: "jonas@example.com", subject: "Contract draft, second pass", age: "4 min ago"),
        Sample(id: 2, name: "Maya Chen", address: "maya@example.com", subject: "Lunch on Friday?", age: "now"),
    ]
    private static let rowHeight: CGFloat = 62

    var body: some View {
        VStack(spacing: 8) {
            ForEach(shown.reversed()) { sample in
                HStack(spacing: 12) {
                    Avatar(name: sample.name, address: sample.address, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(sample.name).font(.system(size: 13.5, weight: .semibold))
                            Spacer()
                            Text(sample.age).font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        Text(sample.subject).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .padding(.horizontal, 14).frame(height: Self.rowHeight)
                .card()
                .transition(.asymmetric(
                    insertion: .move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.94, anchor: .top)),
                    removal: .opacity))
            }
        }
        .frame(maxWidth: 400)
        .frame(height: Self.rowHeight * 3 + 16, alignment: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Example notifications: sender and subject only")
        .task {
            if reduceMotion { shown = Self.samples; return }
            shown = []
            for sample in Self.samples {
                try? await Task.sleep(for: .milliseconds(sample.id == 0 ? 450 : 900))
                if Task.isCancelled { return }
                withAnimation(.spring(response: 0.5, dampingFraction: 0.78)) { shown.append(sample) }
            }
        }
    }
}

private struct ProviderTile: View {
    let provider: MailProvider
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 9) {
            Group {
                if let symbol = provider.symbol {
                    Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                } else {
                    Text(String(provider.name.prefix(1))).font(.system(size: 18, weight: .bold, design: .rounded))
                }
            }
            .foregroundStyle(.white)
            .frame(width: 38, height: 38)
            .background(provider.tint, in: .rect(cornerRadius: 10))
            Text(provider.name).font(.system(size: 13, weight: .medium))
        }
        .frame(width: 132, height: 92)
        .background(hovering ? Theme.hover : Theme.card, in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.cardBorder, lineWidth: 1))
        .contentShape(.rect)
        .onHover { hovering = $0 }
    }
}
