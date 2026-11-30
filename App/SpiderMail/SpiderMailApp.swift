import SpiderSync
import SwiftUI

@main
struct SpiderMailApp: App {
    @State private var model = AppModel()

    init() {
        _ = SpiderLogging.bootstrap  // warnings and errors only; library info logs include server hosts
    }

    var body: some Scene {
        WindowGroup("Spider Mail") {
            RootView()
                .environment(model)
                .task { await model.start() }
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
