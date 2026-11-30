import SwiftUI

@main
struct SpiderMailApp: App {
    @State private var model = AppModel()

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
