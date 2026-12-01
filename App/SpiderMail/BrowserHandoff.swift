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
}
