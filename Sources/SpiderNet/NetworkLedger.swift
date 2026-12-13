import Foundation
import SpiderStore
import SpiderSync

/// Records every outbound connection spider-mail makes, and every hand-off to the browser,
/// into the encrypted store, so the user can see exactly where the app connected.
///
/// Completeness is enforced, not assumed: `NetworkBoundaryTests` fails the build if any file
/// outside the short allowlist uses a networking API, and `dev/verify-ledger.sh` compares the
/// ledger with the sockets the OS saw the process open.
public final class NetworkLedger: Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case imap          // sign-in and sync
        case imapPush      // the IDLE connection
        case smtp          // sending
        case unsubscribe   // RFC 8058 one-click POST
        case oauth         // sign-in token exchange and refresh
        case remoteContent // images loaded after "Load Images"
        case browser       // a link handed to the default browser (the browser connects, not us)
        case ai            // text sent to an AI provider you chose (cloud or a local model server)
        case update        // "Check for Updates": the list of published versions from the app's own site
        case logo          // verified senders' logos (off unless turned on): a DNS question and a certificate download per sender domain
    }

    let store: MailStore?

    /// A ledger without a store only drops entries; used by tools that do not keep history.
    public init(store: MailStore?) { self.store = store }

    public func record(_ kind: Kind, host: String, port: Int?, encrypted: Bool, accountID: String?, detail: String) {
        try? store?.logNetworkEvent(NetworkEvent(accountID: accountID, kind: kind.rawValue, host: host.lowercased(),
                                                  port: port, encrypted: encrypted, detail: detail))
    }

    public func record(_ kind: Kind, endpoint: ServerEndpoint, accountID: String?, detail: String) {
        record(kind, host: endpoint.host, port: endpoint.port, encrypted: endpoint.security != .plainText,
               accountID: accountID, detail: detail)
    }
}
