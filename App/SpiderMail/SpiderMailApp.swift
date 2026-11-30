import AppKit
import SpiderSync
import SwiftUI

/// Owns the model and starts it at launch, independent of which windows exist: state
/// restoration can bring back only a compose or Network Activity window, and sync must run anyway.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await model.start() }
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["SPIDER_DEV_SNAPSHOT"] { snapshot(to: path) }
        #endif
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
            try? await Task.sleep(for: .seconds(5))
            model.selectedFolder = .allInboxes
            try? await Task.sleep(for: .seconds(1))
            if let first = model.messages.first(where: { $0.snippet.isEmpty == false })?.id ?? model.messages.first?.id {
                model.selection = [first]
            }
            try? await Task.sleep(for: .seconds(2))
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
                    ForEach(model.accounts) { a in
                        SidebarRow(icon: .account(a, Theme.accountColor(model.accountIndex(a.id))), title: model.accountLabel(a.id),
                                   subtitle: a.email, count: model.inboxUnread(a.id), countIsUnread: true, selected: false, disclosure: .closed) {}
                    }
                    SidebarRow(icon: .addAccount, title: "Add account", titleColor: Theme.accent, selected: false) {}
                }
                .padding(10).frame(width: 280).card(Theme.sidebarCard)
                VStack(spacing: 2) {
                    ForEach(Array(model.messages.prefix(7).enumerated()), id: \.offset) { i, m in
                        MessageRow(message: m, selected: i == 0, ringColor: Theme.accountColor(model.accountIndex(m.accountID)),
                                   tag: (model.accountLabel(m.accountID), Theme.accountColor(model.accountIndex(m.accountID))))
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

@main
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
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)  // drag the window by the gradient around the panes
        .defaultSize(width: 1320, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {}  // ⌘N is New Message (Message menu), not a second main window
            MessageCommands(model: model)
            NetworkActivityCommand()
        }

        Settings {
            SettingsView()
        }

        Window("Network Activity", id: "network") {
            NetworkActivityView().environment(model)
        }

        WindowGroup("New Message", id: "compose", for: Int64.self) { $draftID in
            if let draftID {
                ComposeView(draftID: draftID).environment(model)
            }
        }
        .defaultSize(width: 640, height: 560)
    }
}

struct NetworkActivityCommand: Commands {
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(after: .windowArrangement) {
            Button("Network Activity") { openWindow(id: "network") }
                .keyboardShortcut("n", modifiers: [.option, .command])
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
            Divider()
            Button("Archive") { model.archive() }.keyboardShortcut("a", modifiers: [.control, .command]).disabled(none)
            Button(model.inTrashOrJunk ? "Delete Permanently…" : "Move to Trash") { model.trash() }
                .keyboardShortcut(.delete, modifiers: .command).disabled(none)
            Button("Flag / Unflag") { model.toggleFlag() }.keyboardShortcut("l", modifiers: [.shift, .command]).disabled(none)
            Button("Mark as Read / Unread") { model.toggleRead() }.keyboardShortcut("u", modifiers: [.shift, .command]).disabled(none)
            Divider()
            Button("Load Images") { model.loadRemoteContent() }.disabled((model.body?.remoteBlocked ?? 0) == 0)
        }
    }
}
