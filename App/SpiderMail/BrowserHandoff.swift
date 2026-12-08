import AppKit
import SpiderNet
import SpiderSync

/// The only place the app hands a URL to the default browser. Recorded in the ledger, because
/// the site will see the visit even though the connection is the browser's, not ours.
@MainActor
enum BrowserHandoff {
    static var ledger: NetworkLedger?
    static var accountID: String?

    static func open(_ url: URL, reason: String) {
        if let host = url.host {
            ledger?.record(.browser, host: host, port: url.port, encrypted: url.scheme?.lowercased() == "https",
                           accountID: accountID, detail: reason)
        }
        NSWorkspace.shared.open(url)
    }

    /// Opens this app's page in System Settings > Notifications. Not a web address: it goes to
    /// System Settings on this Mac and causes no connection, so there is nothing for the ledger.
    static func openNotificationSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") else { return }
        NSWorkspace.shared.open(url)
    }
}
