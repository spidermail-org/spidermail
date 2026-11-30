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
    }
}
