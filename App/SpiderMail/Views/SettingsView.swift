import AppKit
import SpiderAI
import SpiderSync
import SwiftUI
import UserNotifications

/// Settings in the app's own look: the panes of the main window, one section at a time.
/// The list on the left names every section, so nothing has to be found by scrolling.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("singleKeyShortcuts") private var singleKeyShortcuts = true
    @AppStorage("settingsPane") private var pane = Pane.general
    @State private var imageSenders: [String] = []

    enum Pane: String, CaseIterable, Identifiable {
        case general, appearance, sending, privacy, ai, agents, terminal, shortcuts, license
        var id: String { rawValue }
        var title: String {
            switch self {
            case .general: "General"
            case .appearance: "Appearance"
            case .sending: "Sending"
            case .privacy: "Privacy"
            case .ai: "AI"
            case .agents: "Agents"
            case .terminal: "Terminal"
            case .shortcuts: "Keys and Search"
            case .license: "Licence"
            }
        }
        var subtitle: String {
            switch self {
            case .general: "Notifications, undo time, follow-ups, default mail app"
            case .appearance: "Theme, colours, list density and text size"
            case .sending: "Signatures and extra addresses to send from"
            case .privacy: "Senders whose images load, and your Google data"
            case .ai: "Off unless you choose a provider"
            case .agents: "What AI agents on this Mac may do with your mail"
            case .terminal: "The spider command"
            case .shortcuts: "Keyboard shortcuts and search filters"
            case .license: "Your trial or licence key"
            }
        }
        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .appearance: "paintpalette"
            case .sending: "paperplane"
            case .privacy: "hand.raised"
            case .ai: "sparkles"
            case .agents: "cpu"
            case .terminal: "terminal"
            case .shortcuts: "keyboard"
            case .license: "key"
            }
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            sidebar
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(pane.title).font(.system(size: 17, weight: .semibold))
                    Text(pane.subtitle).font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 6)
                Form { content }
                    .formStyle(.grouped)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .card()
        }
        .padding(10)
        .background(WindowBackground())
        .tint(Theme.accent)
        .ignoresSafeArea()
        .onAppear { imageSenders = model.imageSenders() }
        .frame(width: 780, height: 560)
        .background(ChromelessWindow())
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("SETTINGS").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.bottom, 6)
            ForEach(Pane.allCases) { item in
                Button { pane = item } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.symbol).font(.system(size: 14.5))
                            .foregroundStyle(pane == item ? Theme.accent : .secondary)
                            .frame(width: 22)
                        Text(item.title).font(.system(size: 13.5, weight: pane == item ? .semibold : .medium))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(pane == item ? Theme.selection : .clear, in: .rect(cornerRadius: 9))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(pane == item ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.top, 46).padding(.bottom, 12)
        .frame(width: 200)
        .frame(maxHeight: .infinity)
        .card(Theme.sidebarCard)
    }

    @ViewBuilder private var content: some View {
        switch pane {
        case .general:
            GeneralSettingsSection()
        case .appearance:
            AppearanceSettingsSection()
        case .sending:
            Section("Signatures") {
                if model.accounts.isEmpty {
                    Text("Add an account first.").foregroundStyle(.secondary)
                }
                ForEach(model.accounts) { account in
                    SignatureEditor(account: account)
                }
                Text("Added below where you type in new messages, replies and forwards, after a \"-- \" line. Stored in the encrypted mail database on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Send From (aliases)") {
                ForEach(model.accounts) { account in AliasEditor(account: account) }
                Text("Extra addresses an account can send from, separated by commas, for example: Sales <sales@example.com>. Your mail provider must already allow the account to send as them. Replies go from the address the message was sent to.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .privacy:
            Section("Images") {
                Toggle("Load images from verified senders", isOn: Binding(
                    get: { model.loadVerifiedImages }, set: { model.loadVerifiedImages = $0 }))
                Text("Off: every message opens with remote images blocked. On: images load on their own when your mail provider confirms the message is really from its sender; other mail stays blocked. Loading an image tells its server that you opened the message, and known tracking pixels are removed either way.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Show logos of verified senders", isOn: Binding(
                    get: { model.showBrandLogos }, set: { model.showBrandLogos = $0 }))
                Text("Off: every sender shows as initials. On: for mail your provider confirms is from its sender, Spider Mail asks once per sender domain whether it publishes a verified logo (one DNS question through this Mac, then one download of the sender's mark certificate, which holds the logo). That download tells the certificate's host that someone using Spider Mail gets mail from that sender, not which message or who you are. Each lookup is listed in Network Activity, and logos are kept on this Mac. Turning it off removes them.")
                    .font(.caption).foregroundStyle(.secondary)
                if imageSenders.isEmpty {
                    Text("No senders yet. In a message, open the Images menu and choose Always Load Images.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(imageSenders, id: \.self) { address in
                    HStack {
                        Text(address)
                        Spacer()
                        Button("Remove") {
                            model.stopImages(from: address)
                            imageSenders = model.imageSenders()
                        }
                        .buttonStyle(.link)
                    }
                }
                Text("Their images load automatically only when your mail provider confirms the message is really from them. Tracking pixels are removed either way.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if model.googleSignInAvailable || model.accounts.contains(where: { $0.auth == .google }) {
                Section("Google account data") { GoogleDataNotice() }
            }
        case .ai:
            AISettingsSection()
        case .agents:
            AgentSettingsSection()
        case .terminal:
            TerminalSettingsSection()
        case .license:
            LicenseSettingsSection()
        case .shortcuts:
            Section("Keyboard") {
                Toggle("Single-key shortcuts (Gmail style)", isOn: $singleKeyShortcuts)
                Text("In the message list: j/k next and previous, e archive, # trash, s flag, I/U read/unread, r reply, a reply all, f forward, c compose, / search, z undo.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Search") {
                Text("Combine words with filters: from:name, is:unread, is:read, is:flagged, has:attachment. For example: invoice from:northwind has:attachment")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// The Settings scene ignores `.windowStyle(.hiddenTitleBar)`, so the window is set up directly:
/// no title, content under the title bar, like the main window.
private struct ChromelessWindow: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) { (view as? Probe)?.apply() }

    final class Probe: NSView {
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            apply()
            // SwiftUI sets the Settings window up again after the view is attached and when it
            // comes forward, which brought the grey bar back: apply after it, every time.
            DispatchQueue.main.async { [weak self] in self?.apply() }
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didUpdateNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.apply() }
                })
            }
        }

        func apply() {
            guard let window else { return }
            if window.titleVisibility != .hidden { window.titleVisibility = .hidden }
            if !window.titlebarAppearsTransparent { window.titlebarAppearsTransparent = true }
            if !window.styleMask.contains(.fullSizeContentView) { window.styleMask.insert(.fullSizeContentView) }
            if window.titlebarSeparatorStyle != .none { window.titlebarSeparatorStyle = .none }
            if window.toolbar != nil { window.toolbar = nil }
            if !window.isMovableByWindowBackground { window.isMovableByWindowBackground = true }
        }
    }
}

/// One account's signature. Saved half a second after typing stops, and when the editor closes.
private struct SignatureEditor: View {
    @Environment(AppModel.self) private var model
    let account: AccountConfig
    @State private var text = ""
    @State private var loaded = false
    @State private var saveTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.accounts.count > 1 ? account.email : "Signature").font(.callout.weight(.medium))
            TextEditor(text: $text)
                .font(.system(size: 13))
                .frame(minHeight: 64, maxHeight: 120)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Theme.field, in: .rect(cornerRadius: 8))
                .accessibilityLabel("Signature for \(account.email)")
        }
        .onAppear {
            guard !loaded else { return }
            text = model.signature(for: account.id) ?? ""
            loaded = true
        }
        .onChange(of: text) { _, new in
            guard loaded else { return }
            saveTask?.cancel()
            saveTask = Task {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                model.setSignature(new, for: account.id)
            }
        }
        .onDisappear {
            saveTask?.cancel()
            if loaded { model.setSignature(text, for: account.id) }
        }
    }
}

/// Settings > AI. Off by default. Says exactly what is sent where for each choice.
private struct AISettingsSection: View {
    @Environment(AppModel.self) private var model
    @State private var key = ""
    @State private var hasKey = false
    @State private var keyStatus: String?

    var body: some View {
        @Bindable var model = model
        Section {
            Picker("Provider", selection: $model.aiConfig.kind) {
                ForEach(AIProviderKind.allCases) { Text($0.label).tag($0) }
            }
            let kind = model.aiConfig.kind
            if kind == .appleOnDevice, let why = AppleOnDeviceProvider.unavailableReason {
                Label(why, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
            if kind.needsKey {
                HStack {
                    SecureField(hasKey ? "API key saved (enter a new one to replace)" : "API key", text: $key)
                    Button("Save") {
                        Task {
                            do {
                                try await AIConfig.setKey(key, for: kind)
                                hasKey = !key.trimmingCharacters(in: .whitespaces).isEmpty
                                keyStatus = hasKey ? "Saved in your Keychain" : "Removed"
                                key = ""
                            } catch { keyStatus = "Could not save: \(error.localizedDescription)" }
                        }
                    }
                    .disabled(key.isEmpty && !hasKey)
                }
                if let keyStatus { Text(keyStatus).font(.caption).foregroundStyle(.secondary) }
            }
            if kind == .anthropic || kind.needsModel {
                TextField("Model", text: $model.aiConfig.model, prompt: Text(kind.defaultModel.isEmpty ? "Model name (required)" : kind.defaultModel))
            }
            if [.localServer, .openAI, .openRouter].contains(kind) {
                TextField("Server", text: $model.aiConfig.baseURL, prompt: Text(kind.defaultBaseURL))
            }
            Text(explanation(kind)).font(.caption).foregroundStyle(.secondary)
        }
        .task(id: model.aiConfig.kind) {
            keyStatus = nil
            key = ""
            hasKey = kind(model.aiConfig.kind).needsKey ? ((try? await AIConfig.key(for: model.aiConfig.kind)) ?? nil) != nil : false
        }
    }

    private func kind(_ k: AIProviderKind) -> AIProviderKind { k }

    private func explanation(_ kind: AIProviderKind) -> String {
        let what = "the sender, date, subject and text of the message(s) you asked about (never attachments)"
        switch kind {
        case .off:
            return "AI features are off. Nothing is sent anywhere."
        case .appleOnDevice:
            return "Summaries, replies, rewrites and translations run on this Mac with Apple's on-device model. Nothing leaves the Mac."
        case .localServer:
            return "When you click an AI action, \(what) goes to the model server running on this Mac. Each request is recorded in Network Activity."
        case .anthropic, .openAI, .openRouter:
            return "When you click an AI action, \(what) is sent to \(kind.host) and handled under its terms. Each request is recorded in Network Activity. Nothing is sent in the background."
        }
    }
}

/// Settings > Terminal: how to get the `spider` command.
private struct TerminalSettingsSection: View {
    @State private var copied = false

    var launcher: String { Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/spider").path }
    var command: String { "ln -sf \"\(launcher)\" /usr/local/bin/spider" }

    var body: some View {
        Section {
            Text("Read and answer mail in a terminal window with the spider command. Run this once in Terminal:")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text(command).font(.system(.caption, design: .monospaced)).textSelection(.enabled).lineLimit(2)
                Spacer()
                Button(copied ? "Copied" : "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                    copied = true
                }
            }
            Text("Then type spider for the full-screen client (quit this window first: only one of them can sync at a time; press ? for keys). Commands such as spider list, spider search invoice --json and spider help work while the app is open and can be used in scripts.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Settings > Agents: the MCP server. Off by default.
private struct AgentSettingsSection: View {
    @Environment(\.openWindow) private var openWindow
    @AppStorage(AgentSettings.readKey) private var allowRead = false
    @AppStorage(AgentSettings.changesKey) private var allowChanges = false
    @AppStorage(AgentSettings.scriptsKey) private var allowScripts = false
    @State private var copied = false
    @State private var hidden = AgentSettings.hiddenAccounts
    @Environment(AppModel.self) private var model

    var command: String { "claude mcp add spider-mail -- \"\(Bundle.main.executablePath ?? "")\" --mcp" }

    var body: some View {
        Section {
            Toggle("Let AI agents on this Mac read my mail", isOn: $allowRead)
            Toggle("Also let them archive, trash, flag, mark read and write drafts", isOn: $allowChanges)
                .disabled(!allowRead)
            if model.accounts.count > 1 {
                ForEach(model.accounts) { account in
                    Toggle("Agents can see \(account.email)", isOn: Binding(
                        get: { !hidden.contains(account.id) },
                        set: { AgentSettings.setHidden(!$0, account: account.id); hidden = AgentSettings.hiddenAccounts }))
                        .disabled(!allowRead)
                }
            }
            Text("Agents such as Claude Code connect through Spider Mail's built-in MCP server. They can never send mail or delete permanently: drafts wait for you, and changes go through the same queue as your own, so you can move things back. What an agent reads is passed to that agent's AI provider under its terms.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text(command).font(.system(.caption, design: .monospaced)).textSelection(.enabled).lineLimit(2)
                Spacer()
                Button(copied ? "Copied" : "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                    copied = true
                }
            }
            HStack {
                Text("Run that once in Terminal to connect Claude Code. Other MCP clients: use the same program with --mcp.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Agent Activity…") { openWindow(id: "agents") }
            }
            Toggle("Let scripts use the spider command", isOn: $allowScripts)
            Text("The spider command in your own terminal always works. This also allows it where no terminal is attached (scripts, scheduled jobs, and any agent that can run commands). It shows all mail: the agent settings above do not apply to it.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Settings > Appearance: theme, accent colour, window background, list density, text sizes and
/// a colour per account. Everything here changes the windows as soon as it is clicked.
private struct AppearanceSettingsSection: View {
    @Environment(AppModel.self) private var model
    @AppStorage(AppAppearance.key) private var appearance = AppAppearance.system
    @Bindable private var theme = ThemeSettings.shared

    var body: some View {
        Section {
            Picker("Theme", selection: $appearance) {
                ForEach(AppAppearance.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: appearance) { _, new in new.apply() }
            LabeledContent {
                AccentPicker(selection: $theme.accent)
            } label: {
                Text("Accent colour")
                Text("Buttons, selection and unread marks.")
            }
            LabeledContent {
                Picker("Window background", selection: $theme.background) {
                    ForEach(WindowBackgroundStyle.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            } label: {
                Text("Window background")
                Text("Glass lets your desktop show through.")
            }
        }
        Section("Message list") {
            LabeledContent {
                Picker("Density", selection: $theme.density) {
                    ForEach(ListDensity.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            } label: {
                Text("Density")
                Text("Compact shows sender and subject only, so more conversations fit.")
            }
            Picker("Text size", selection: $theme.listTextSize) {
                ForEach(TextSize.allCases) { Text($0.label).tag($0) }
            }
        }
        Section("Messages") {
            Picker("Text size", selection: $theme.messageTextSize) {
                ForEach(TextSize.allCases) { Text($0.label).tag($0) }
            }
            Text("Applies to the message you are reading, designed mail included. It does not change what you send.")
                .font(.caption).foregroundStyle(.secondary)
        }
        if !model.accounts.isEmpty {
            Section("Account colours") {
                ForEach(model.accounts) { account in
                    LabeledContent(model.accountLabel(account.id)) {
                        AccountColorPicker(selected: (theme.accountColors[account.id] ?? model.accountIndex(account.id)) % Theme.accountColors.count) {
                            theme.accountColors[account.id] = $0
                        }
                    }
                }
                Text("The ring around a sender's picture and the dot beside an account's name, wherever accounts are mixed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Settings > General: notifications, undo time, follow-up days, default mail app.
private struct GeneralSettingsSection: View {
    @AppStorage(AppModel.undoWindowKey) private var undoSeconds = 10.0
    @AppStorage(AppModel.followUpDaysKey) private var followUpDays = 3
    @State private var defaultStatus: String?
    @State private var notifications: UNAuthorizationStatus = .notDetermined
    @AppStorage(MailNotifier.soundKey) private var notificationSound = "default"

    var body: some View {
        Section {
            HStack {
                Text("Notifications")
                Spacer()
                switch notifications {
                case .notDetermined:
                    Button("Allow Notifications") {
                        Task {
                            _ = await MailNotifier.shared.requestPermission()
                            notifications = await MailNotifier.shared.status()
                        }
                    }
                case .denied:
                    Text("Off").foregroundStyle(.secondary)
                    Button("Open System Settings") { BrowserHandoff.openNotificationSettings() }
                default:
                    Text("On").foregroundStyle(.secondary)
                    Button("Open System Settings") { BrowserHandoff.openNotificationSettings() }
                }
            }
            Picker("Sound", selection: $notificationSound) {
                Text("macOS Default").tag("default")
                Text("None").tag("none")
                Divider()
                ForEach(MailNotifier.systemSounds, id: \.self) { Text($0).tag($0) }
            }
            .onChange(of: notificationSound) { _, new in
                if new != "default", new != "none" { MailNotifier.installSound(new) }
                MailNotifier.preview(new)
            }
            Text(notifications == .denied
                 ? "macOS has notifications turned off for Spider Mail. Turn on Allow notifications in System Settings; the Dock count needs it too."
                 : "Only for unread mail from people, never newsletters or receipts, plus mail with a sign-in code that just arrived: its notification has a Copy Code button. A notification shows the sender and subject, never the message text or the code. The Dock icon counts unread conversations from people.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .task { notifications = await MailNotifier.shared.status() }
        // The answer is given in System Settings, outside the app: read it again on return.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                _ = await MailNotifier.shared.allowBadgeIfPermitted()
                notifications = await MailNotifier.shared.status()
            }
        }
        Section {
            Picker("Undo archive, delete and move for", selection: $undoSeconds) {
                ForEach([5.0, 10, 30, 60], id: \.self) { Text("\(Int($0)) seconds").tag($0) }
            }
            Text("The change reaches your mail server only after this time, so your other devices see it that much later.")
                .font(.caption).foregroundStyle(.secondary)
            Picker("Show under Waiting when unanswered for", selection: $followUpDays) {
                ForEach([2, 3, 5, 7], id: \.self) { Text("\($0) days").tag($0) }
            }
            HStack {
                Text("Open email links (mailto:) in Spider Mail")
                Spacer()
                Button("Make Default Mail App") {
                    NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "mailto") { error in
                        DispatchQueue.main.async { defaultStatus = error.map { "Could not set it: \($0.localizedDescription)" } ?? "Done" }
                    }
                }
            }
            if let defaultStatus { Text(defaultStatus).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

/// One account's extra sending addresses.
private struct AliasEditor: View {
    @Environment(AppModel.self) private var model
    let account: AccountConfig
    @State private var text = ""

    var body: some View {
        TextField(account.email, text: $text, prompt: Text("No aliases"))
            .onAppear { text = MailAddress.formatList(account.aliases ?? []) }
            .onSubmit { model.setAliases(text, for: account.id) }
            .onDisappear { model.setAliases(text, for: account.id) }
            .accessibilityLabel("Aliases for \(account.email)")
    }
}
