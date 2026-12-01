import Foundation
import SpiderStore
import SpiderNet
import SpiderSync
import Testing

/// Server-side search against GreenMail. Skipped unless SPIDER_GREENMAIL=1.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPIDER_GREENMAIL"] == "1"), .timeLimit(.minutes(1)))
struct ServerSearchGreenMailTests {
    let base: AccountSyncerGreenMailTests

    init() async throws {
        base = try await AccountSyncerGreenMailTests()
    }

    @Test func findsBodyOnlyWordsInMailOutsideTheSyncWindow() async throws {
        let word = "zq\(UUID().uuidString.prefix(6).lowercased())"
        for i in 1...3 { try await base.send("Plain subject \(i)", html: "<p>The secret word is \(word).</p>") }
        for i in 1...3 { try await base.send("Newer \(i)", html: "<p>nothing here</p>") }

        let store = try base.tempStore()
        let session = try await SwiftMailIMAPSession.connect(endpoint: base.endpoint, username: base.user, password: base.user)
        let syncer = AccountSyncer(accountID: base.user, store: store, session: session, initialWindow: 1)
        try await syncer.syncFolderList()
        _ = try await syncer.syncFolder("INBOX")
        #expect(try store.search(word).isEmpty)  // not stored, and only in bodies

        let ids = try await syncer.searchServer(word)
        #expect(ids.count == 3)
        await session.disconnect()
    }
}
