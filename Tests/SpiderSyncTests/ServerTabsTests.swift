import Foundation
import SpiderStore
import Testing
@testable import SpiderSync

/// Gmail's own inbox tabs: where the server has them, they replace the tab our rules chose.
@Suite struct ServerTabsTests {
    let store: MailStore
    let server = FakeIMAPSession()

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-tabs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
    }

    func syncer() async throws -> AccountSyncer {
        let s = AccountSyncer(accountID: "acct", store: store, session: server)
        try await s.syncFolderList()
        return s
    }

    func tabs(_ mailbox: String = "INBOX") throws -> [Int64: MailCategory] {
        Dictionary(uniqueKeysWithValues: try store.messages(accountID: "acct", mailbox: mailbox).map { ($0.uid, $0.category) })
    }

    @Test func theServersTabsReplaceOurRules() async throws {
        // Our rules call a person Primary and "newsletter@" Promos; the server says otherwise.
        let person = await server.deliver("Someone tagged you", from: "ana@friends.example")
        let shop = await server.deliver("Hello", from: "newsletter@shop.example")
        let forum = await server.deliver("Re: build flags", from: "list@dev.example")
        let plain = await server.deliver("Lunch?")
        await server.setTabs([person: .social, forum: .forums])   // shop: in no tab = Primary
        let report = try await syncer().syncFolder("INBOX")
        #expect(try tabs() == [Int64(person): .social, Int64(shop): .primary, Int64(forum): .forums, Int64(plain): .primary])
        #expect(report.retabbed == 3)
    }

    /// Seen on a real account: Gmail's Primary tab showed mail that also matched
    /// `category:updates`, and all mail of a tab switched off in Gmail's settings (Forums).
    @Test func primaryWinsWhenTheServerListsAMessageUnderTwoTabs() async throws {
        let invoice = await server.deliver("Your invoices", from: "nick@tool.example")
        let advisory = await server.deliver("Security advisory", from: "notifications@code.example")
        let digest = await server.deliver("Daily digest", from: "noreply@reads.example")
        await server.setTabs([invoice: .updates, advisory: .forums, digest: .updates])
        await server.setAlsoPrimary([invoice, advisory])
        _ = try await syncer().syncFolder("INBOX")
        #expect(try tabs() == [Int64(invoice): .primary, Int64(advisory): .primary, Int64(digest): .updates])
    }

    @Test func aServerWithoutTabsKeepsOurRules() async throws {
        let shop = await server.deliver("Hello", from: "newsletter@shop.example")
        let report = try await syncer().syncFolder("INBOX")
        #expect(try tabs() == [Int64(shop): .promos])
        #expect(report.retabbed == 0)
    }

    @Test func newMailGetsTheServersTabBeforeTheReportIsReturned() async throws {
        await server.setTabs([:])
        await server.deliver("First")
        let s = try await syncer()
        _ = try await s.syncFolder("INBOX")
        let promo = await server.deliver("Sale", from: "ana@friends.example")
        await server.setTabs([promo: .promotions])
        let report = try await s.syncFolder("INBOX")
        #expect(report.addedUIDs == [Int64(promo)])
        #expect(try tabs()[Int64(promo)] == .promos)   // notifications read the tab right after the report
    }

    @Test func tabsAreAskedOncePerConnectionAndWhenMailArrives() async throws {
        await server.setTabs([:])
        await server.deliver("First")
        let s = try await syncer()
        _ = try await s.syncFolder("INBOX")
        _ = try await s.syncFolder("INBOX")
        _ = try await s.syncFolder("INBOX")
        #expect(await server.tabQueries == 1)
        await server.deliver("Second")
        _ = try await s.syncFolder("INBOX")
        #expect(await server.tabQueries == 2)
        // A new connection (new syncer) reads them again: a message moved between tabs elsewhere.
        await server.setTabs([1: .updates])
        _ = try await syncer().syncFolder("INBOX")
        #expect(try tabs()[1] == .updates)
    }

    /// This runs before new mail is shown, so it must cost few round trips.
    @Test func aNewMessageCostsOnlyAsManyQuestionsAsItNeeds() async throws {
        await server.deliver("First")
        await server.setTabs([:])
        let s = try await syncer()
        _ = try await s.syncFolder("INBOX")
        let before = await server.tabQuestions.count
        let person = await server.deliver("Lunch?")
        await server.setTabs([person: .primary])
        _ = try await s.syncFolder("INBOX")
        #expect(await Array(server.tabQuestions.dropFirst(before)) == [.primary])            // settled at once
        let promo = await server.deliver("Sale", from: "ana@friends.example")
        await server.setTabs([person: .primary, promo: .promotions])
        let asked = await server.tabQuestions.count
        _ = try await s.syncFolder("INBOX")
        #expect(await Array(server.tabQuestions.dropFirst(asked)) == [.primary, .promotions])
        #expect(try tabs()[Int64(promo)] == .promos)
        #expect(try tabs()[Int64(person)] == .primary)   // older mail is left alone by a new-mail pass
    }

    @Test func onlyTheInboxIsAsked() async throws {
        await server.setTabs([:])
        await server.deliver("Filed", to: "Archive", from: "newsletter@shop.example")
        _ = try await syncer().syncFolder("Archive")
        #expect(await server.tabQueries == 0)
        #expect(try tabs("Archive").values.first == .promos)
    }

    @Test func aFailedTabQueryDoesNotFailTheSyncAndIsAskedAgain() async throws {
        let shop = await server.deliver("Hello", from: "newsletter@shop.example")
        await server.setTabs([shop: .social])
        await server.setTabFailures(1)
        let s = try await syncer()
        let first = try await s.syncFolder("INBOX")
        #expect(first.added == 1)
        #expect(try tabs() == [Int64(shop): .promos])   // our rules, for now
        _ = try await s.syncFolder("INBOX")
        #expect(try tabs() == [Int64(shop): .social])
    }

    @Test func aSenderYouMovedYourselfKeepsYourChoice() async throws {
        let shop = await server.deliver("Hello", from: "Newsletter@Shop.example")
        await server.setTabs([shop: .promotions])
        try store.setSenderCategory("newsletter@shop.example", .primary)
        _ = try await syncer().syncFolder("INBOX")
        #expect(try tabs() == [Int64(shop): .primary])
    }

    @Test func tabsWithMailAreReportedForTheTabBar() async throws {
        let person = await server.deliver("Someone tagged you", from: "ana@friends.example")
        await server.deliver("Lunch?")
        await server.setTabs([person: .social])
        _ = try await syncer().syncFolder("INBOX")
        #expect(try store.categoriesPresent(inFolders: [("acct", "INBOX")]) == [.primary, .social])
        #expect(try store.unreadConversationsByCategory(inFolders: [("acct", "INBOX")]) == [.primary: 1, .social: 1])
    }
}
