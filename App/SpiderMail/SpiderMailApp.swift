import AppKit
import SpiderStore
import SpiderSync
import SwiftUI
import UserNotifications

/// Owns the model and starts it at launch, independent of which windows exist: state
/// restoration can bring back only a compose or Network Activity window, and sync must run anyway.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var connectivity: ConnectivityWatcher?
    private var engineLock: EngineLock?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppAppearance.applyStored()
        #if DEBUG
        SyncTrace.sink = { line in
            FileHandle.standardError.write(Data("[spider-mail] \(Date().formatted(.dateTime.hour().minute().second().secondFraction(.fractional(2)))) trace \(line)\n".utf8))
        }
        #endif
        // The terminal client may be syncing; two engines would send queued changes twice.
        guard let lock = EngineLock.acquire() else {
            let alert = NSAlert()
            alert.messageText = "Spider Mail is running in a terminal"
            alert.informativeText = "Quit the terminal client (press q) and open Spider Mail again. Only one of them can sync at a time."
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        engineLock = lock
        AttachmentFiles.removeAll()  // copies left by a crash or force quit
        // Set before launch finishes, so a click that launched the app is not lost.
        UNUserNotificationCenter.current().delegate = MailNotifier.shared
        MailNotifier.shared.onOpen = { [model] id in model.openFromNotification(rowID: id) }
        MailNotifier.shared.onCopyCode = { [model] id in Task { await model.copyCodeFromNotification(rowID: id) } }
        MailNotifier.shared.registerCategories()
        Task { await model.start() }
        connectivity = ConnectivityWatcher { [model] reason, delay in model.catchUp(reason: reason, after: delay) }
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["SPIDER_DEV_SNAPSHOT"] { snapshot(to: path) }
        #endif
    }

    /// mailto: links, when Spider Mail is the default mail app.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == "mailto" {
            Task {
                // At launch the accounts may still be connecting.
                for _ in 0..<50 where model.accounts.isEmpty || !model.accounts.contains(where: { model.isConnected($0.id) }) {
                    try? await Task.sleep(for: .milliseconds(200))
                }
                if let id = await model.composeFromMailto(url) { model.draftToOpen = id }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AttachmentFiles.removeAll()
    }

    #if DEBUG
    /// Development aid: renders the main window's view hierarchy to PNGs written to stderr as
    /// base64 lines ("[spider-mail] snapshot <name> <base64>"), since the sandbox container is not
    /// readable from outside. No screen capture permission involved. Web views, text fields and
    /// lazy/scrolling content render blank, hence the separate "rows" image.
    private static func emit(_ png: Data?, name: String) {
        guard let png else { return }
        FileHandle.standardError.write(Data("[spider-mail] snapshot \(name) \(png.base64EncodedString())\n".utf8))
    }

    private func snapshot(to path: String) {
        Task { @MainActor in
            let model = self.model
            if path == "chat" {
                // The chat pane's start page and a finished conversation, light and dark. Made-up mail.
                func mail(_ id: Int64, _ name: String, _ subject: String) -> StoredMessage {
                    StoredMessage(id: id, accountID: "preview", mailbox: "INBOX", uid: id, messageID: nil, subject: subject, fromName: name,
                                  fromAddress: name.lowercased().replacingOccurrences(of: " ", with: ".") + "@example.test",
                                  date: Date().addingTimeInterval(-86_400), snippet: "")
                }
                let hiro = mail(-1, "Hiro Kato", "Fonts for the identity"), anna = mail(-2, "Anna Roth", "Studio invoice #0142")
                var answer = AppModel.AskTurn(question: "What's waiting on me today?")
                answer.steps = [.init(label: "Checking what needs a reply", detail: "2 people"), .init(label: "Reading your unread mail", detail: "7 conversations")]
                answer.answer = "Two people are waiting on you. Hiro narrowed the identity fonts to two families and wants your pick, and Anna is paying invoice #0142 today once you resend it with the PO number."
                answer.sources = [hiro, anna]
                answer.sent = 9
                answer.onDevice = true
                var proposal = AppModel.AskTurn(question: "Flag both")
                proposal.sources = [hiro, anna]
                proposal.proposal = .init(action: .flag)
                var working = AppModel.AskTurn(question: "Who hasn't answered me?")
                working.working = "Reading your question…"
                model.previewAsk([answer, proposal, working])
                let home = ChatPane(preview: [hiro, anna]).frame(width: 640, height: 560).card()
                let chat = VStack(alignment: .leading, spacing: 22) { ForEach(model.askTurns) { ChatTurnView(turn: $0) } }
                    .padding(20).frame(width: 640).card()
                for scheme in [ColorScheme.light, .dark] {
                    for (name, view) in [("chat-home", AnyView(home)), ("chat", AnyView(chat))] {
                        let renderer = ImageRenderer(content: view.padding(10).background(Theme.windowGradient).environment(model).environment(\.colorScheme, scheme))
                        renderer.scale = 2
                        if let image = renderer.cgImage {
                            Self.emit(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), name: scheme == .dark ? name + "-dark" : name)
                        }
                    }
                }
                model.previewAsk([])
                FileHandle.standardError.write(Data("[spider-mail] snapshot written\n".utf8))
                return
            }
            if path == "compose" {
                // Only the compose window's design, light and dark.
                try? await Task.sleep(for: .seconds(4))
                let me = model.accounts.first?.address ?? MailAddress(address: "me@spider.test")
                let preview = OutgoingMessage(from: me, to: [MailAddress(name: "Elin Lindqvist", address: "elin@northwind.example")],
                                              subject: "Proofs for the Q4 print run", text: "",
                                              attachments: [OutgoingAttachment(filename: "proofs-v3.pdf", mimeType: "application/pdf", data: Data(count: 482_000))])
                for scheme in [ColorScheme.light, .dark] {
                    let view = ComposeView(draftID: -1, preview: preview, showBcc: true).environment(model)
                        .frame(width: 680, height: 600).environment(\.colorScheme, scheme)
                    let renderer = ImageRenderer(content: view)
                    renderer.scale = 2
                    if let image = renderer.cgImage {
                        Self.emit(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), name: scheme == .dark ? "compose-dark" : "compose")
                    }
                }
                FileHandle.standardError.write(Data("[spider-mail] snapshot written\n".utf8))
                return
            }
            try? await Task.sleep(for: .seconds(5))
            model.selectedFolder = .allInboxes
            try? await Task.sleep(for: .seconds(1))
            // Prefer a conversation (SPIDER_DEV_SNAPSHOT_SUBJECT picks one), else the first row with text.
            let wanted = ProcessInfo.processInfo.environment["SPIDER_DEV_SNAPSHOT_SUBJECT"]
            let pick = model.messages.first { m in wanted.map { m.subject.contains($0) } ?? false }
                ?? model.messages.first { $0.snippet.isEmpty == false } ?? model.messages.first
            if let id = pick?.id { model.selection = [id] }
            try? await Task.sleep(for: .seconds(3))
            let selectionBefore = model.selection
            model.searchText = "courier"  // a word that is only in a body, not a subject
            let bodyHits = model.messages.count
            model.searchText = ""
            model.selection = selectionBefore
            FileHandle.standardError.write(Data("[spider-mail] snapshot search: courier=\(bodyHits)\n".utf8))
            // Server search: counts only.
            model.searchText = "invoice"
            let localOnly = model.messages.count
            try? await Task.sleep(for: .seconds(12))
            FileHandle.standardError.write(Data("[spider-mail] snapshot server search: invoice local=\(localOnly) total=\(model.messages.count) onServer=\(model.foundOnServer.count) status=\(model.serverSearchStatus ?? "-")\n".utf8))
            model.searchText = ""
            model.selection = selectionBefore
            FileHandle.standardError.write(Data("[spider-mail] snapshot state: tabs=\(model.tabCounts.map { "\($0.key.rawValue)=\($0.value)" }.sorted()) toReply=\(model.unread[.toReply] ?? -1)\n".utf8))
            // Bubbles live in a lazy scroll view: render them directly as well.
            let bubbles = VStack(spacing: 14) {
                ForEach(model.conversation, id: \.id) { m in
                    Bubble(message: m, stored: m.id.flatMap { model.conversationBodies[$0] }, mine: model.isMine(m), showSender: false)
                }
            }
            .padding(16).frame(width: 760).card().padding(10).background(Theme.windowGradient).environment(model)
            for scheme in [ColorScheme.light, .dark] {
                let renderer = ImageRenderer(content: bubbles.environment(\.colorScheme, scheme))
                renderer.scale = 2
                if let image = renderer.cgImage {
                    Self.emit(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), name: scheme == .dark ? "conversation-dark" : "conversation")
                }
            }
            for scheme in [ColorScheme.light, .dark] {
                let renderer = ImageRenderer(content: RootView().environment(model).frame(width: 1320, height: 820)
                    .environment(\.colorScheme, scheme))
                renderer.scale = 2
                guard let image = renderer.cgImage else { continue }
                let name = scheme == .dark ? "window-dark" : "window"
                Self.emit(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), name: name)
            }
            // Lazy and scrolling content does not render in ImageRenderer: draw rows directly.
            let rows = HStack(alignment: .top, spacing: 10) {
                VStack(spacing: 4) {
                    SidebarRow(icon: .symbol("tray.2.fill", Theme.accent), title: "All inboxes", subtitle: "\(model.accounts.count) accounts",
                               count: model.unread[.allInboxes] ?? 0, countIsUnread: true, selected: true, prominent: true) {}
                    SidebarRow(icon: .symbol("flag.fill", Theme.flag), title: "Flagged", count: model.unread[.flagged] ?? 0, selected: false) {}
                    SidebarRow(icon: .symbol("arrowshape.turn.up.left.fill", Theme.accent), title: "To Reply",
                               count: model.unread[.toReply] ?? 0, selected: false) {}
                    ForEach(model.accounts) { a in
                        SidebarRow(icon: .account(a, model.accountColor(a.id)), title: model.accountLabel(a.id),
                                   subtitle: a.email, count: model.inboxUnread(a.id), countIsUnread: true, selected: false, disclosure: .closed) {}
                    }
                    SidebarRow(icon: .addAccount, title: "Add account", titleColor: Theme.accent, selected: false) {}
                }
                .padding(10).frame(width: 280).card(Theme.sidebarCard)
                VStack(spacing: 2) {
                    // Conversations with several messages first, so the count badge is visible.
                    let rows = model.messages.sorted { (model.conversationInfo[$0.id ?? 0]?.count ?? 1) > (model.conversationInfo[$1.id ?? 0]?.count ?? 1) }
                    ForEach(Array(rows.prefix(7).enumerated()), id: \.offset) { i, m in
                        MessageRow(message: m, conversation: m.id.flatMap { model.conversationInfo[$0] },
                                   selected: i == 0, ringColor: model.accountColor(m.accountID),
                                   tag: (model.accountLabel(m.accountID), model.accountColor(m.accountID)))
                    }
                }
                .padding(8).frame(width: 390).card()
            }
            .padding(10).background(Theme.windowGradient)
            for scheme in [ColorScheme.light, .dark] {
                let renderer = ImageRenderer(content: rows.environment(\.colorScheme, scheme))
                renderer.scale = 2
                guard let image = renderer.cgImage else { continue }
                Self.emit(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), name: scheme == .dark ? "rows-dark" : "rows")
            }
            FileHandle.standardError.write(Data("[spider-mail] snapshot written\n".utf8))
        }
    }
    #endif

    /// Clicking the Dock icon with no main window open brings the main window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { true }
}

/// One executable, two front ends: the window app, or `--tui` for the terminal client.
@main
enum Launcher {
    @MainActor static func main() {
        // The mode is the first argument only: "--cli search --tui" is a search for "--tui".
        switch CommandLine.arguments.dropFirst().first {
        case "--tui": TerminalApp.run()
        case "--mcp": MCPApp.run()
        case "--cli": MCPApp.runCLI(Array(CommandLine.arguments.dropFirst(2)))
        default: break
        }
        SpiderMailApp.main()
    }
}

struct SpiderMailApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private var model: AppModel { delegate.model }

    init() {
        _ = SpiderLogging.bootstrap  // warnings and errors only; library info logs include server hosts
    }

    var body: some Scene {
        WindowGroup("Spider Mail") {
            RootView()
                .environment(model)
                .frame(minWidth: 1080, minHeight: 620)
        }
        // mailto: links are handled by the app delegate; without this SwiftUI opens another
        // main window for every link.
        .handlesExternalEvents(matching: [])
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)  // drag the window by the gradient around the panes
        .defaultSize(width: 1320, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {}  // ⌘N is New Message (Message menu), not a second main window
            CommandGroup(after: .appInfo) {
                Button(model.checkingForUpdates ? "Checking for Updates…" : "Check for Updates…") { model.checkForUpdates() }
                    .disabled(!model.canCheckForUpdates)
                    .help(AppModel.siteHost == nil ? "This build has no website address to check" : "Asks the Spider Mail site once, now. The app never checks by itself.")
            }
            MessageCommands(model: model)
            NetworkActivityCommand()
        }

        Settings {
            SettingsView().environment(model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)

        Window("Network Activity", id: "network") {
            NetworkActivityView().environment(model)
        }

        Window("Ask AI", id: "ask") {
            AskAIView().environment(model)
        }
        .defaultSize(width: 560, height: 640)

        Window("Agent Activity", id: "agents") {
            AgentActivityView().environment(model)
        }

        WindowGroup("New Message", id: "compose", for: Int64.self) { $draftID in
            if let draftID {
                ComposeView(draftID: draftID).environment(model)
            }
        }
        .handlesExternalEvents(matching: [])
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        .defaultSize(width: 680, height: 600)
    }
}

struct NetworkActivityCommand: Commands {
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(after: .windowArrangement) {
            Button("Network Activity") { openWindow(id: "network") }
                .keyboardShortcut("n", modifiers: [.option, .command])
            Button("Agent Activity") { openWindow(id: "agents") }
            Button("Ask AI") { openWindow(id: "ask") }
                .keyboardShortcut("a", modifiers: [.option, .command])
        }
    }
}

/// The Message menu: every action on the selected messages, with its shortcut. Menu key
/// equivalents work from anywhere in the window, so none of them is a bare key (a bare Delete
/// here would fire while deleting text in the search field); bare keys live on the list.
struct MessageCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    func compose(_ kind: ComposeFactory.Kind?) {
        Task { if let id = await model.startCompose(kind) { openWindow(id: "compose", value: id) } }
    }

    var body: some Commands {
        CommandMenu("Message") {
            let none = model.selectedMessages.isEmpty
            let one = model.selectedMessage == nil
            Button("New Message") { compose(nil) }.keyboardShortcut("n").disabled(model.accounts.isEmpty)
            Divider()
            Button("Reply") { compose(.reply) }.keyboardShortcut("r").disabled(one)
            Button("Reply All") { compose(.replyAll) }.keyboardShortcut("r", modifiers: [.shift, .command]).disabled(one)
            Button("Forward") { compose(.forward) }.keyboardShortcut("f", modifiers: [.shift, .command]).disabled(one)
            Button("Edit Draft") {
                Task { if let id = await model.editSelectedDraft() { openWindow(id: "compose", value: id) } }
            }
            .keyboardShortcut("e", modifiers: [.option, .command]).disabled(!model.selectedIsServerDraft)
            Divider()
            Button("Archive") { model.archive() }.keyboardShortcut("a", modifiers: [.control, .command]).disabled(none)
            Button(model.inTrashOrJunk ? "Delete Permanently…" : "Move to Trash") {
                // ⌘⌫ in a text field (search, reply, a compose window) deletes to the start of the line.
                if let typing = AppModel.typingTextView { typing.deleteToBeginningOfLine(nil) } else { model.trash() }
            }
            .keyboardShortcut(.delete, modifiers: .command).disabled(none)
            Menu("Move to") { MoveTargets().environment(model) }.disabled(none)
            Button("Flag / Unflag") { model.toggleFlag() }.keyboardShortcut("l", modifiers: [.shift, .command]).disabled(none)
            Button("Mark as Read / Unread") { model.toggleRead() }.keyboardShortcut("u", modifiers: [.shift, .command]).disabled(none)
            Divider()
            Button("Mark All as Read") { model.markAllRead() }.keyboardShortcut("k", modifiers: [.option, .command])
            Button("Empty \(model.selectedFolder?.name ?? "Trash")…") { model.confirmEmptyFolder = true }.disabled(!model.canEmptyFolder)
            Divider()
            Button("Load Images") { model.loadRemoteContent() }.disabled((model.body?.remoteBlocked ?? 0) == 0)
        }
    }
}
