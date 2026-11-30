import Foundation
import SpiderIMAP
import SpiderPrivacy
import SpiderStore

// M0 end-to-end spike: IMAP -> encrypted store -> full-text search.
//
//   SPIDER_IMAP_HOST=localhost SPIDER_IMAP_PORT=3143 SPIDER_IMAP_TLS=0 \
//   SPIDER_IMAP_USER=alice@spider.test SPIDER_IMAP_PASS=alice \
//   swift run spider-spike [search terms]
//
// Credentials only come from the environment; nothing is written except the encrypted
// store in a temporary directory, which is deleted at the end.

let env = ProcessInfo.processInfo.environment
func required(_ key: String) -> String {
    guard let value = env[key], !value.isEmpty else {
        FileHandle.standardError.write(Data("Missing \(key)\n".utf8))
        exit(2)
    }
    return value
}

let account = IMAPAccount(
    host: required("SPIDER_IMAP_HOST"),
    port: UInt16(env["SPIDER_IMAP_PORT"] ?? "993") ?? 993,
    useTLS: env["SPIDER_IMAP_TLS"] != "0",
    username: required("SPIDER_IMAP_USER"),
    password: required("SPIDER_IMAP_PASS")
)
let query = CommandLine.arguments.dropFirst().joined(separator: " ")

let clock = ContinuousClock()
let start = clock.now
let snapshot = try await IMAPSpikeClient(account: account).snapshot(newest: 50)
let fetched = clock.now - start

print("Capabilities: \(snapshot.capabilities.joined(separator: " "))")
print("Mailboxes (\(snapshot.mailboxes.count)): \(snapshot.mailboxes.joined(separator: ", "))")
print("Fetched \(snapshot.envelopes.count) envelopes in \(fetched)")
for e in snapshot.envelopes.prefix(10) {
    print("  [\(e.uid)] \(e.date.map { $0.formatted(.iso8601) } ?? "NO DATE") \(e.fromName.isEmpty ? e.fromAddress : e.fromName): \(e.subject)")
}

let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-spike-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: dir) }
let dbPath = dir.appendingPathComponent("mail.sqlite").path

let store = try MailStore(path: dbPath, key: .randomStoreKey())
try store.upsert(snapshot.envelopes.map {
    StoredMessage(
        accountID: account.username, mailbox: "INBOX", uid: Int64($0.uid), messageID: $0.messageID,
        subject: $0.subject, fromName: $0.fromName, fromAddress: $0.fromAddress, date: $0.date, snippet: $0.preview
    )
})
let header = try FileHandle(forReadingFrom: URL(fileURLWithPath: dbPath)).read(upToCount: 16) ?? Data()
let plaintext = header.starts(with: Data("SQLite format 3".utf8))
print("Stored \(try store.count()) messages; file header is \(plaintext ? "PLAINTEXT (encryption failed!)" : "encrypted")")

if !query.isEmpty {
    let hits = try store.search(query)
    print("Search \"\(query)\": \(hits.count) hit(s)")
    for h in hits.prefix(10) { print("  \(h.fromAddress): \(h.subject)") }
}
