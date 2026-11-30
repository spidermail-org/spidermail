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
    }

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
                .frame(minWidth: 900, minHeight: 560)
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {}  // ⌘N is New Message (toolbar), not a second main window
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
