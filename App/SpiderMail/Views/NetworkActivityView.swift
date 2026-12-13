import SpiderStore
import SwiftUI

/// The network ledger: every place spider-mail connected to, and every link handed to the
/// browser, from the encrypted store. Refreshes every few seconds while open.
struct NetworkActivityView: View {
    @Environment(AppModel.self) private var model
    @State private var destinations: [NetworkDestination] = []
    @State private var events: [NetworkEvent] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Where spider-mail connected").font(.title3).fontWeight(.semibold)
                Text("Your mail servers, plus anything you chose: images you loaded, lists you left, links you opened. Nothing goes to us; there is no spider-mail server. Kept for 30 days, encrypted on this Mac.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding()
            Table(destinations) {
                TableColumn("Destination", value: \.host)
                TableColumn("Why") { d in Text(d.kinds.map(Self.label).joined(separator: ", ")) }
                TableColumn("Times") { d in Text("\(d.count)") }.width(50)
                TableColumn("Encrypted") { d in
                    Label(d.allEncrypted ? "Yes" : "Not always", systemImage: d.allEncrypted ? "lock.fill" : "lock.open")
                        .foregroundStyle(d.allEncrypted ? Color.secondary : Color.orange)
                }.width(110)
                TableColumn("Last") { d in Text(d.lastSeen.formatted(date: .abbreviated, time: .shortened)) }.width(150)
            }
            .frame(minHeight: 160)
            Divider()
            Text("Recent").font(.headline).padding([.horizontal, .top])
            Table(events) {
                TableColumn("When") { e in Text(e.at.formatted(date: .omitted, time: .standard)) }.width(90)
                TableColumn("Kind") { e in Text(Self.label(e.kind)) }.width(140)
                TableColumn("Destination") { e in Text(e.port.map { "\(e.host):\($0)" } ?? e.host) }
                TableColumn("Detail", value: \.detail)
            }
        }
        .frame(minWidth: 720, minHeight: 480)
        .task {
            while !Task.isCancelled {
                destinations = model.networkDestinations()
                events = model.networkEvents()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    static func label(_ kind: String) -> String {
        switch kind {
        case "imap": "Mail sync (IMAP)"
        case "imapPush": "New-mail push (IDLE)"
        case "smtp": "Sending (SMTP)"
        case "unsubscribe": "One-click unsubscribe"
        case "remoteContent": "Images you loaded"
        case "browser": "Opened in your browser"
        case "ai": "AI you chose (text you asked about)"
        case "oauth": "Sign-in (Microsoft or Google)"
        case "update": "Update check (you asked)"
        case "logo": "Sender logos (you turned on)"
        default: kind
        }
    }
}

extension NetworkDestination: @retroactive Identifiable {
    public var id: String { host }
}
extension NetworkEvent: @retroactive Identifiable {}
