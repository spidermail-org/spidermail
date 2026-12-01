import Foundation
import SpiderPrivacy
import SpiderStore
import SpiderNet
import SpiderSync

// Syncs one folder of a real (or test) account into a throwaway encrypted store and reports
// what happened. Nothing is kept: the store lives in a temp directory deleted at exit, and
// credentials are read only from the environment.
//
// Real account (app password), e.g. Gmail:
//   SPIDER_IMAP_HOST=imap.gmail.com SPIDER_IMAP_USER=you@gmail.com swift run spider-spike [search terms]
//   (asks for the app password with typing hidden; SPIDER_IMAP_PASS also works for scripts)
//
// Local GreenMail:
//   SPIDER_IMAP_HOST=127.0.0.1 SPIDER_IMAP_PORT=3143 SPIDER_IMAP_SECURITY=plain \
//   SPIDER_IMAP_USER=alice@spider.test SPIDER_IMAP_PASS=alice swift run spider-spike invoice
//
// Optional: SPIDER_FOLDER (default INBOX), SPIDER_WINDOW (newest N headers, default 50),
//           SPIDER_BODIES (download N newest bodies, default 5), SPIDER_IMAP_SECURITY=tls|starttls|plain.

_ = SpiderLogging.bootstrap
let env = ProcessInfo.processInfo.environment
func required(_ key: String) -> String {
    guard let value = env[key], !value.isEmpty else {
        FileHandle.standardError.write(Data("Missing \(key). See the header of Sources/SpiderSpike/main.swift.\n".utf8))
        exit(2)
    }
    return value
}

let security: TransportSecurity = switch env["SPIDER_IMAP_SECURITY"]?.lowercased() {
case "plain": .plainText
case "starttls": .startTLS
default: .implicitTLS
}
let endpoint = ServerEndpoint(
    host: required("SPIDER_IMAP_HOST"),
    port: Int(env["SPIDER_IMAP_PORT"] ?? "") ?? (security == .implicitTLS ? 993 : 143),
    security: security
)
let user = required("SPIDER_IMAP_USER")
let folderName = env["SPIDER_FOLDER"] ?? "INBOX"
let window = Int(env["SPIDER_WINDOW"] ?? "") ?? 50
let bodyCount = Int(env["SPIDER_BODIES"] ?? "") ?? 5
let query = CommandLine.arguments.dropFirst().joined(separator: " ")

let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-spike-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: dir) }
let dbPath = dir.appendingPathComponent("mail.sqlite").path
let store = try MailStore(path: dbPath, key: .randomStoreKey())
let ledger = NetworkLedger(store: store)

let clock = ContinuousClock()
var t = clock.now
@MainActor func lap() -> Duration { let now = clock.now; defer { t = now }; return now - t }

print("Connecting to \(endpoint.host):\(endpoint.port) (\(endpoint.security.rawValue))...")
/// The password from SPIDER_IMAP_PASS, or typed at a hidden prompt (keeps it out of shell
/// history and out of any transcript the command line is copied into).
func password() -> String {
    if let value = env["SPIDER_IMAP_PASS"], !value.isEmpty { return value }
    guard isatty(STDIN_FILENO) != 0, let typed = getpass("App password for \(user) (hidden): ") else {
        FileHandle.standardError.write(Data("No password: set SPIDER_IMAP_PASS or run in a terminal to be asked.\n".utf8))
        exit(2)
    }
    return String(cString: typed)
}

let session: SwiftMailIMAPSession
do {
    session = try await SwiftMailIMAPSession.connect(endpoint: endpoint, username: user, password: password(),
                                                     ledger: ledger, accountID: user)
} catch {
    let text = "\(error)"
    let hint = text.contains("AUTHENTICATIONFAILED") || text.lowercased().contains("invalid credentials") || text.lowercased().contains("invalid login")
        ? "The server rejected the address or app password. Check both (for Gmail: a 16-character app password, 2-Step Verification on)."
        : "Could not connect or sign in."
    FileHandle.standardError.write(Data("\(hint)\nDetails: \(text)\n".utf8))
    exit(1)
}
print("  connected and logged in in \(lap())")

let syncer = AccountSyncer(accountID: user, store: store, session: session, initialWindow: window)
let folders = try await syncer.syncFolderList()
print("Folders (\(folders.count)) in \(lap()):")
for f in folders { print("  \(f.role.map { "[\($0)] " } ?? "")\(f.name)\(f.selectable ? "" : " (not selectable)")") }

let first = try await syncer.syncFolder(folderName)
let folder = try store.folder(accountID: user, name: folderName)
print("\nFirst sync of \(folderName) in \(lap()): \(first.added) headers (server has \(folder?.messageCount ?? 0)), UIDVALIDITY \(folder?.uidValidity ?? 0), UIDNEXT \(folder?.uidNext ?? 0), MODSEQ \(folder?.highestModSeq.map(String.init) ?? "n/a")")

let list = try store.messages(accountID: user, mailbox: folderName, limit: 10)
for m in list {
    let marks = (m.seen ? " " : "*") + (m.flagged ? "!" : " ")
    let date = m.date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "no date"
    print("  \(marks) \(date)  \(m.fromName.isEmpty ? m.fromAddress : m.fromName): \(m.subject)\(m.listUnsubscribe != nil ? "  [list]" : "")")
}

print("\nDownloading \(min(bodyCount, list.count)) bodies (BODY.PEEK, must not mark read):")
let unreadBefore = Set(list.filter { !$0.seen }.map(\.uid))
var totalTrackers = 0
for m in list.prefix(bodyCount) {
    let body = try await syncer.body(mailbox: folderName, uid: m.uid)
    totalTrackers += Int(body.trackersRemoved)
    print("  uid \(m.uid): \(body.raw.count / 1024) KiB, html \(body.html != nil ? "yes" : "no"), trackers removed \(body.trackersRemoved), remote blocked \(body.remoteBlocked), attachments \(body.attachmentNames.isEmpty ? "-" : body.attachmentNames.replacingOccurrences(of: "\n", with: ", "))")
}
print("  done in \(lap()); \(totalTrackers) tracker(s) removed in total")

let second = try await syncer.syncFolder(folderName)
let unreadAfter = Set(try store.messages(accountID: user, mailbox: folderName, limit: 10).filter { !$0.seen }.map(\.uid))
let wronglyMarked = unreadBefore.subtracting(unreadAfter)
print("\nSecond (incremental) sync in \(lap()): +\(second.added) new, \(second.flagChanges) flag changes, \(second.deleted) deleted")
print("Unread state preserved after downloading bodies: \(wronglyMarked.isEmpty ? "yes" : "NO, became read: \(wronglyMarked.sorted())")")

await session.disconnect()

let header = try FileHandle(forReadingFrom: URL(fileURLWithPath: dbPath)).read(upToCount: 16) ?? Data()
print("Store: \(try store.count()) messages, file \(header.starts(with: Data("SQLite format 3".utf8)) ? "PLAINTEXT (encryption failed!)" : "encrypted"), deleted at exit")

// Machine-readable ledger lines for dev/verify-ledger.sh, which compares them with the
// sockets the OS saw this process open.
for event in try store.networkEvents().reversed() {
    print("LEDGER \(event.host):\(event.port.map(String.init) ?? "-") \(event.kind)")
}

if !query.isEmpty {
    let hits = try store.search(query)
    print("\nSearch \"\(query)\": \(hits.count) hit(s)")
    for h in hits.prefix(10) { print("  \(h.fromAddress): \(h.subject)") }
}
