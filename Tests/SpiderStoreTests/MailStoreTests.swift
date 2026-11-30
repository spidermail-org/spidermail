import Foundation
import GRDB
import Testing
@testable import SpiderStore

@Suite struct MailStoreTests {
    let dir: URL
    var path: String { dir.appendingPathComponent("mail.sqlite").path }

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func sample(_ uid: Int64, _ subject: String, from: String, daysAgo: Double) -> StoredMessage {
        StoredMessage(
            accountID: "work", mailbox: "INBOX", uid: uid, messageID: "<\(uid)@x>", subject: subject,
            fromName: from, fromAddress: "\(from.lowercased())@northwind.example",
            date: Date(timeIntervalSinceNow: -daysAgo * 86_400), snippet: "body of \(subject)"
        )
    }

    @Test func fileIsEncryptedOnDisk() throws {
        let store = try MailStore(path: path, key: .randomStoreKey())
        try store.upsert([sample(1, "Invoice 0012", from: "Elin", daysAgo: 1)])
        try store.dbQueue.close()

        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        #expect(!data.starts(with: Data("SQLite format 3".utf8)))
        #expect(data.range(of: Data("Invoice 0012".utf8)) == nil)
    }

    @Test func wrongKeyCannotOpen() throws {
        let key = Data.randomStoreKey()
        let store = try MailStore(path: path, key: key)
        try store.upsert([sample(1, "Secret", from: "Elin", daysAgo: 1)])
        try store.dbQueue.close()

        #expect(throws: (any Error).self) { _ = try MailStore(path: path, key: .randomStoreKey()) }
        #expect(try MailStore(path: path, key: key).count() == 1)
    }

    @Test func prefixSearchNewestFirst() throws {
        let store = try MailStore(path: path, key: .randomStoreKey())
        try store.upsert([
            sample(1, "Invoice from Northwind", from: "Elin", daysAgo: 5),
            sample(2, "Saturday ride", from: "Tomas", daysAgo: 1),
            sample(3, "Your invoice is overdue", from: "Billing", daysAgo: 0.5),
        ])
        let hits = try store.search("invo")
        #expect(hits.map(\.uid) == [3, 1])
        #expect(try store.search("invo elin").map(\.uid) == [1])
        #expect(try store.search("   ").isEmpty)
    }

    @Test func searchCanBeScopedToOneAccount() throws {
        let store = try MailStore(path: path, key: .randomStoreKey())
        var other = sample(9, "Invoice for the other account", from: "Elin", daysAgo: 1)
        other.accountID = "personal"
        try store.upsert([sample(1, "Invoice for work", from: "Elin", daysAgo: 2), other])
        #expect(try store.search("invoice").count == 2)
        #expect(try store.search("invoice", accountID: "work").map(\.uid) == [1])
        #expect(try store.search("invoice", accountID: "personal").map(\.uid) == [9])
    }

    @Test func unifiedInboxMergesAccountsNewestFirst() throws {
        let store = try MailStore(path: path, key: .randomStoreKey())
        var personal = sample(5, "From personal", from: "Tomas", daysAgo: 1)
        personal.accountID = "personal"
        var personalArchive = sample(6, "Archived personal", from: "Tomas", daysAgo: 0.1)
        personalArchive.accountID = "personal"
        personalArchive.mailbox = "Archive"
        try store.upsert([sample(1, "Work old", from: "Elin", daysAgo: 3), sample(2, "Work new", from: "Elin", daysAgo: 0.5), personal, personalArchive])
        let unified = try store.messages(inFolders: [("work", "INBOX"), ("personal", "INBOX")])
        #expect(unified.map(\.subject) == ["Work new", "From personal", "Work old"])
    }

    @Test func deletingAnAccountLeavesTheOthers() throws {
        let store = try MailStore(path: path, key: .randomStoreKey())
        var other = sample(9, "Keep me", from: "Anna", daysAgo: 1)
        other.accountID = "personal"
        try store.upsert([sample(1, "Remove me", from: "Elin", daysAgo: 1), other])
        try store.deleteAccountData(accountID: "work")
        #expect(try store.count() == 1)
        #expect(try store.search("keep").count == 1)
        #expect(try store.search("remove").isEmpty)  // FTS rows go with their messages
    }

    @Test func upsertIsIdempotentPerUID() throws {
        let store = try MailStore(path: path, key: .randomStoreKey())
        try store.upsert([sample(7, "Draft v1", from: "Anna", daysAgo: 1)])
        try store.upsert([sample(7, "Draft v2", from: "Anna", daysAgo: 1)])
        #expect(try store.count() == 1)
        #expect(try store.search("v2").count == 1)
    }
}
