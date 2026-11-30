import AppKit
import Network

/// Tells the model when connections are likely dead: the Mac woke from sleep, or the network
/// came back or changed (Wi-Fi to Ethernet, a new network). NWPathMonitor only observes the
/// system's network state; it opens no connection, so there is nothing for the ledger.
@MainActor
final class ConnectivityWatcher {
    private let onChange: @MainActor (_ reason: String, _ delay: Duration) -> Void
    private var wakeObserver: NSObjectProtocol?
    private let monitor = NWPathMonitor()
    private var lastPath: (satisfied: Bool, interfaces: [String])?
    #if DEBUG
    private var signalSource: DispatchSourceSignal?
    #endif

    init(onChange: @escaping @MainActor (_ reason: String, _ delay: Duration) -> Void) {
        self.onChange = onChange
        // After wake the network needs a few seconds to come back.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { onChange("wake", .seconds(5)) } }

        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            let interfaces = path.availableInterfaces.map(\.name).sorted()
            Task { @MainActor in self?.pathChanged(satisfied: satisfied, interfaces: interfaces) }
        }
        monitor.start(queue: DispatchQueue(label: "spider.connectivity"))

        #if DEBUG
        // `kill -USR1 <pid>` simulates a wake, to test catch-up without sleeping the Mac.
        signal(SIGUSR1, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { onChange("debug signal", .milliseconds(200)) } }
        source.resume()
        signalSource = source
        #endif
    }

    /// The first report is the current state, not a change. Later ones matter only when the
    /// network came back or the interfaces in use changed; other path updates (cost flags) do not.
    private func pathChanged(satisfied: Bool, interfaces: [String]) {
        defer { lastPath = (satisfied, interfaces) }
        guard let last = lastPath, satisfied else { return }
        if !last.satisfied || last.interfaces != interfaces {
            onChange(last.satisfied ? "network changed" : "network back", .seconds(2))
        }
    }
}
