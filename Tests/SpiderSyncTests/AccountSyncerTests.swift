import Foundation
import SpiderStore
import Testing
@testable import SpiderSync

/// In-memory IMAP server for sync logic tests.
actor FakeIMAPSession: IMAPSession {
    struct Folder {
        var uidValidity: UInt32 = 1
        var nextUID: UInt32 = 1
        var messages: [UInt32: (header: RemoteHeader, raw: Data)] = [:]
        /// CONDSTORE state: the folder's HIGHESTMODSEQ and each message's MODSEQ.
        var highestModSeq: UInt64 = 1
        var modSeqs: [UInt32: UInt64] = [:]
    }
    /// Whether SELECT reports HIGHESTMODSEQ (off: like GreenMail, no CONDSTORE).
    var condStore = false
    /// Gmail-style tabs: nil = the server has none. UIDs not listed are Primary.
    var tabs: [UInt32: ServerTab]?
    /// UIDs the server also reports under Primary, whatever other tab lists them.
    var alsoPrimary: Set<UInt32> = []
    func setAlsoPrimary(_ uids: Set<UInt32>) { alsoPrimary = uids }
    var tabQueries = 0
    var failTabQueries = 0
    func setTabs(_ t: [UInt32: ServerTab]?) { tabs = t }
    func setTabFailures(_ n: Int) { failTabQueries = n }
    /// Every question asked, in order (tests check how few a new message costs).
    var tabQuestions: [ServerTab] = []
    func serverTab(_ tab: ServerTab, uids: ClosedRange<UInt32>) async throws -> Set<UInt32>? {
        guard let tabs else { return nil }
        if tab == .primary {  // the first question of each pass
            tabQueries += 1
            if failTabQueries > 0 { failTabQueries -= 1; throw InjectedFailure() }
        }
        tabQuestions.append(tab)
        var out = Set(tabs.filter { $0.value == tab && uids.contains($0.key) && current.messages[$0.key] != nil }.keys)
        if tab == .primary { out.formUnion(alsoPrimary.filter { uids.contains($0) && current.messages[$0] != nil }) }
        return out
    }
    func setCondStore(_ on: Bool) { condStore = on }
    private(set) var fullFlagFetches = 0
    private(set) var changedSinceFetches = 0
    /// Every mutation bumps HIGHESTMODSEQ; flag changes and new messages also stamp the message.
    private func touch(_ folder: String, _ uids: [UInt32] = []) {
        guard folders[folder] != nil else { return }
        for uid in uids {
            folders[folder]!.highestModSeq += 1
            folders[folder]!.modSeqs[uid] = folders[folder]!.highestModSeq
        }
        if uids.isEmpty { folders[folder]!.highestModSeq += 1 }
    }
    /// Removes a message without bumping HIGHESTMODSEQ (CONDSTORE does not promise expunges do).
    func expungeQuietly(_ uid: UInt32, in folder: String = "INBOX") { folders[folder]?.messages[uid] = nil }
    var folders: [String: Folder] = ["INBOX": Folder()]
    var selected: String?
    private(set) var rawFetches = 0
    private var watchers: [String: AsyncStream<Void>.Continuation] = [:]
    private(set) var stoppedWatches = 0

    private func notify(_ folder: String) { watchers[folder]?.yield() }
    private func watchStopped() { stoppedWatches += 1 }

    @discardableResult
    func deliver(_ subject: String, to folder: String = "INBOX", html: String? = nil, seen: Bool = false,
                 from: String = "elin@northwind.example", attachment: Bool? = nil) -> UInt32 {
        var f = folders[folder, default: Folder()]
        let uid = f.nextUID
        f.nextUID += 1
        let header = RemoteHeader(uid: uid, messageID: "<\(folder.lowercased())-\(uid)-\(UUID().uuidString.prefix(6))@fake.example>",
                                  subject: subject, fromName: from == "elin@northwind.example" ? "Elin" : "", fromAddress: from,
                                  date: Date(timeIntervalSince1970: 1_796_000_000 + Double(uid)), seen: seen)
            .with { $0.hasAttachment = attachment }
        let body = html.map { "Content-Type: text/html; charset=utf-8\r\n\r\n\($0)" } ?? "Content-Type: text/plain\r\n\r\nBody of \(subject)"
        let raw = Data("From: Elin <elin@northwind.example>\r\nSubject: \(subject)\r\nMIME-Version: 1.0\r\n\(body)\r\n".utf8)
        f.messages[uid] = (header, raw)
        folders[folder] = f
        touch(folder, [uid])
        notify(folder)
        return uid
    }

    /// A reply in `folder` that points at `inReplyTo` (for threading tests).
    func deliverReply(_ subject: String, to folder: String, inReplyTo: String) {
        var f = folders[folder, default: Folder()]
        let uid = f.nextUID
        f.nextUID += 1
        let header = RemoteHeader(uid: uid, messageID: "<reply-\(uid)@spider.test>", inReplyTo: inReplyTo, subject: subject,
                                  fromName: "Me", fromAddress: "me@spider.test", date: Date(), seen: true, references: inReplyTo)
        f.messages[uid] = (header, Data("Subject: \(subject)\r\n\r\nreply".utf8))
        folders[folder] = f
        touch(folder, [uid])
        notify(folder)
    }

    /// Stores a message exactly as given (for drafts made by "another device").
    @discardableResult
    func deliverRaw(_ raw: String, subject: String, to folder: String) -> UInt32 {
        var f = folders[folder, default: Folder()]
        let uid = f.nextUID
        f.nextUID += 1
        f.messages[uid] = (RemoteHeader(uid: uid, subject: subject, fromName: "", fromAddress: "me@spider.test", date: Date(), seen: true),
                           Data(raw.utf8))
        folders[folder] = f
        touch(folder, [uid])
        notify(folder)
        return uid
    }

    func removeFolder(_ name: String) { folders[name] = nil }

    func setSeen(_ uid: UInt32, in folder: String = "INBOX") { folders[folder]?.messages[uid]?.header.seen = true; touch(folder, [uid]); notify(folder) }
    func setFlagged(_ uid: UInt32, in folder: String = "INBOX") { folders[folder]?.messages[uid]?.header.flagged = true; touch(folder, [uid]); notify(folder) }
    func expunge(_ uid: UInt32, in folder: String = "INBOX") { folders[folder]?.messages[uid] = nil; touch(folder); notify(folder) }

    /// Simulates a server that renumbers a folder (new UIDVALIDITY, UIDs restart at 1).
    func renumber(_ folder: String = "INBOX") {
        guard var f = folders[folder] else { return }
        let old = f.messages.sorted { $0.key < $1.key }.map(\.value)
        f.uidValidity += 1
        f.nextUID = 1
        f.messages = [:]
        for var m in old {
            m.header.uid = f.nextUID
            f.messages[f.nextUID] = m
            f.nextUID += 1
        }
        folders[folder] = f
    }

    // IMAPSession
    func listFolders() async throws -> [RemoteFolder] {
        folders.keys.sorted().map { name in
            let role: FolderRole? = switch name {
            case "INBOX": .inbox
            case "Archive": .archive
            case "[Gmail]/All Mail": .all
            case "Trash": .trash
            case "Sent": .sent
            case "Drafts": .drafts
            case "Junk": .junk
            default: nil
            }
            return RemoteFolder(name: name, role: role, selectable: true)
        }
    }
    /// When set, select() suspends briefly so concurrent callers can interleave (as on a real network).
    var selectDelay: Duration?
    func setSelectDelay(_ d: Duration?) { selectDelay = d }

    /// Fail the next N selects, like a dropped connection (nothing reaches the server).
    var failSelects = 0
    func setSelectFailures(_ n: Int) { failSelects = n }

    private(set) var selects = 0
    func select(_ folder: String) async throws -> FolderStatus {
        selects += 1
        if failSelects > 0 { failSelects -= 1; throw InjectedFailure() }
        selected = folder
        if let selectDelay { try await Task.sleep(for: selectDelay) }
        guard let f = folders[folder] else { throw InjectedFailure() }  // like "NO SELECT failed. No such mailbox"
        return FolderStatus(uidValidity: f.uidValidity, uidNext: f.nextUID, messageCount: f.messages.count, highestModSeq: condStore ? f.highestModSeq : nil)
    }
    var current: Folder { folders[selected!]! }
    func fetchNewestHeaders(count: Int, messageCount: Int) async throws -> [RemoteHeader] {
        current.messages.keys.sorted().suffix(count).map { current.messages[$0]!.header }
    }
    /// Like Gmail: a message is counted by SELECT but the next N header fetches do not return it.
    var notFetchableYet: [UInt32: Int] = [:]
    func hideFromFetches(_ uid: UInt32, times: Int) { notFetchableYet[uid] = times }
    private(set) var rangeFetches = 0
    func fetchHeaders(uids: ClosedRange<UInt32>) async throws -> [RemoteHeader] {
        rangeFetches += 1
        let hidden = Set(notFetchableYet.filter { $0.value > 0 }.keys)
        for uid in hidden { notFetchableYet[uid]! -= 1 }
        return current.messages.filter { uids.contains($0.key) && !hidden.contains($0.key) }.map(\.value.header).sorted { $0.uid < $1.uid }
    }
    private(set) var searchedFolders: [String] = []
    private(set) var headerFetches: [[UInt32]] = []
    private(set) var searches: [ServerSearch] = []
    func search(_ s: ServerSearch) async throws -> [UInt32] {
        searchedFolders.append(selected!)
        searches.append(s)
        let needle = s.text?.lowercased()
        return current.messages.filter { _, m in
            let textOK = needle.map { m.header.subject.lowercased().contains($0) || String(decoding: m.raw, as: UTF8.self).lowercased().contains($0) } ?? true
            let fromOK = s.from.allSatisfy { m.header.fromAddress.lowercased().contains($0.lowercased()) || m.header.fromName.lowercased().contains($0.lowercased()) }
            let seenOK = s.unseen.map { m.header.seen != $0 } ?? true
            let flagOK = !s.flagged || m.header.flagged
            return textOK && fromOK && seenOK && flagOK
        }.map(\.key).sorted()
    }
    func fetchHeaders(uidList: [UInt32]) async throws -> [RemoteHeader] {
        headerFetches.append(uidList)
        return uidList.compactMap { current.messages[$0]?.header }
    }

    func fetchFlags(uids: ClosedRange<UInt32>, changedSince: UInt64) async throws -> [RemoteFlags] {
        precondition(condStore, "CHANGEDSINCE without CONDSTORE")
        changedSinceFetches += 1
        let f = current
        return f.messages.filter { uids.contains($0.key) && (f.modSeqs[$0.key] ?? 0) > changedSince }
            .map(\.value.header).sorted { $0.uid < $1.uid }
            .map { RemoteFlags(uid: $0.uid, seen: $0.seen, flagged: $0.flagged, answered: $0.answered) }
    }
    func fetchFlags(uids: ClosedRange<UInt32>) async throws -> [RemoteFlags] {
        fullFlagFetches += 1
        return try await fetchHeaders(uids: uids).map { RemoteFlags(uid: $0.uid, seen: $0.seen, flagged: $0.flagged, answered: $0.answered) }
    }
    func fetchRawMessage(uid: UInt32) async throws -> Data {
        rawFetches += 1
        return current.messages[uid]!.raw
    }
    struct InjectedFailure: Error {}
    /// Fail the next N calls of setFlag / move.
    var failFlagCalls = 0
    var failMoveCalls = 0
    private(set) var flagCalls = 0
    private(set) var moveCalls = 0
    func setFailures(flags: Int = 0, moves: Int = 0) { failFlagCalls = flags; failMoveCalls = moves }
    func createFolder(_ name: String) async throws { folders[name] = folders[name] ?? Folder() }
    func subjects(in folder: String) -> [String] { (folders[folder]?.messages.values.map(\.header.subject) ?? []).sorted() }
    func header(_ uid: UInt32, in folder: String = "INBOX") -> RemoteHeader? { folders[folder]?.messages[uid]?.header }

    func setFlag(_ flag: MailFlag, to value: Bool, uids: [UInt32]) async throws {
        flagCalls += 1
        if failFlagCalls > 0 { failFlagCalls -= 1; throw InjectedFailure() }
        for uid in uids {
            switch flag {
            case .seen: folders[selected!]?.messages[uid]?.header.seen = value
            case .flagged: folders[selected!]?.messages[uid]?.header.flagged = value
            }
        }
        touch(selected!, uids)
        notify(selected!)
    }

    func move(uids: [UInt32], to folder: String) async throws {
        moveCalls += 1
        if failMoveCalls > 0 { failMoveCalls -= 1; throw InjectedFailure() }
        guard folders[folder] != nil else { throw InjectedFailure() }
        let source = selected!
        for uid in uids.sorted() {
            guard var m = folders[source]?.messages.removeValue(forKey: uid) else { continue }
            let newUID = folders[folder]!.nextUID
            folders[folder]!.nextUID += 1
            m.header.uid = newUID
            folders[folder]!.messages[newUID] = m
            touch(folder, [newUID])
        }
        touch(source)
        notify(source)
        notify(folder)
    }

    var uidPlus = true
    func setUIDPlus(_ on: Bool) { uidPlus = on }
    func supportsUIDPlus() async -> Bool { uidPlus }

    var failDeleteCalls = 0
    func setDeleteFailures(_ n: Int) { failDeleteCalls = n }
    func deletePermanently(uids: [UInt32]) async throws {
        if failDeleteCalls > 0 { failDeleteCalls -= 1; throw InjectedFailure() }
        for uid in uids { folders[selected!]?.messages[uid] = nil }
        touch(selected!)
        notify(selected!)
    }

    func appendDraft(_ message: OutgoingMessage, to folder: String) async throws -> UInt32? {
        guard folders[folder] != nil else { throw InjectedFailure() }
        let uid = folders[folder]!.nextUID
        folders[folder]!.nextUID += 1
        let header = RemoteHeader(uid: uid, messageID: message.messageID, subject: message.subject,
                                  fromName: message.from.name ?? "", fromAddress: message.from.address, date: Date(), seen: true)
        folders[folder]!.messages[uid] = (header, Data())
        touch(folder, [uid])
        notify(folder)
        return uidPlus ? uid : nil
    }

    private(set) var sentCopies: [(folder: String, message: OutgoingMessage)] = []
    func appendSentCopy(_ message: OutgoingMessage, to folder: String) async throws {
        guard folders[folder] != nil else { throw InjectedFailure() }
        sentCopies.append((folder, message))
    }

    func watch(folder: String) async throws -> FolderWatch {
        let (changes, continuation) = FolderWatch.makeSignalStream()
        watchers[folder] = continuation
        return FolderWatch(changes: changes) { [weak self] in
            continuation.finish()
            await self?.watchStopped()
        }
    }
    func disconnect() async {}
}

@Suite struct AccountSyncerTests {
    let store: MailStore
    let server = FakeIMAPSession()

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-sync-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
    }

    func syncer(window: Int = 200) -> AccountSyncer {
        AccountSyncer(accountID: "acct", store: store, session: server, initialWindow: window)
    }

    func localUIDs() throws -> [Int64] { try store.uids(accountID: "acct", mailbox: "INBOX").sorted() }

    @Test func foldersDeletedOnTheServerAreForgotten() async throws {
        await server.deliver("kept")
        await server.deliver("old", to: "Projects")
        let s = syncer()
        try await s.syncFolderList()
        _ = try await s.syncFolder("Projects")
        #expect(try store.messages(accountID: "acct", mailbox: "Projects").count == 1)

        await server.removeFolder("Projects")
        let folders = try await s.syncFolderList()
        #expect(folders.map(\.name) == ["INBOX"])
        #expect(try store.messages(accountID: "acct", mailbox: "Projects").isEmpty)
    }

    @Test func folderListGetsRoles() async throws {
        await server.deliver("x", to: "Receipts")
        let folders = try await syncer().syncFolderList()
        #expect(folders.map(\.name) == ["INBOX", "Receipts"])
        #expect(folders.first?.role == "inbox")
    }

    @Test func firstSyncTakesNewestWindowThenOnlyNewMail() async throws {
        for i in 1...10 { await server.deliver("Message \(i)") }
        let s = syncer(window: 3)
        try await s.syncFolderList()

        let first = try await s.syncFolder("INBOX")
        #expect(first.added == 3)
        #expect(try localUIDs() == [8, 9, 10])

        await server.deliver("Message 11")
        await server.deliver("Message 12")
        let second = try await s.syncFolder("INBOX")
        #expect(second.added == 2)
        #expect(try localUIDs() == [8, 9, 10, 11, 12])

        let third = try await s.syncFolder("INBOX")
        #expect(third == .init(folder: "INBOX"))
    }

    @Test func appliesServerFlagChangesAndDeletions() async throws {
        for i in 1...4 { await server.deliver("Message \(i)") }
        let s = syncer()
        try await s.syncFolderList()
        _ = try await s.syncFolder("INBOX")
        #expect(try store.unreadCount(accountID: "acct", mailbox: "INBOX") == 4)

        await server.setSeen(2)
        await server.expunge(3)
        let report = try await s.syncFolder("INBOX")
        #expect(report.flagChanges == 1)
        #expect(report.deleted == 1)
        #expect(try localUIDs() == [1, 2, 4])
        #expect(try store.unreadCount(accountID: "acct", mailbox: "INBOX") == 2)
    }

    @Test func uidValidityChangeResetsFolder() async throws {
        for i in 1...3 { await server.deliver("Message \(i)") }
        let s = syncer()
        try await s.syncFolderList()
        _ = try await s.syncFolder("INBOX")
        await server.expunge(1)
        await server.renumber()  // remaining two become UIDs 1 and 2 under a new UIDVALIDITY

        let report = try await s.syncFolder("INBOX")
        #expect(report.wasReset)
        #expect(try localUIDs() == [1, 2])
        #expect(try store.messages(accountID: "acct", mailbox: "INBOX").map(\.subject).sorted() == ["Message 2", "Message 3"])
    }

    @Test func bodyGoesThroughPipelineAndIsCached() async throws {
        let html = #"<p>Autumn issue</p><img src="https://papier.us1.list-manage.com/track/open.php?u=1"><img src="https://cdn.example/n.jpg" width="600"><a href="https://papier.example/a?utm_source=nl">Shop</a>"#
        let uid = await server.deliver("Papier Weekly", html: html)
        let s = syncer()
        try await s.syncFolderList()
        _ = try await s.syncFolder("INBOX")

        let body = try await s.body(mailbox: "INBOX", uid: Int64(uid))
        #expect(body.trackersRemoved == 1)
        #expect(body.remoteBlocked == 1)
        #expect(body.html?.contains("list-manage") == false)
        #expect(body.html?.contains("utm_source") == false)
        #expect(body.html?.contains("data-spider-blocked-src") == true)

        _ = try await s.body(mailbox: "INBOX", uid: Int64(uid))
        #expect(await server.rawFetches == 1)

        // Snippet is filled from the body, and it is searchable.
        #expect(try store.message(accountID: "acct", mailbox: "INBOX", uid: Int64(uid))?.snippet.contains("Autumn issue") == true)
        #expect(try store.search("autumn").count == 1)

        // "Load Images" re-renders from the stored raw source: no network, tracker still gone.
        let loaded = try AccountSyncer.render(raw: body.raw, messageRowID: body.messageRowID, pipeline: .init(), allowRemoteContent: true)
        #expect(loaded.remoteBlocked == 0)
        #expect(loaded.html?.contains("cdn.example/n.jpg") == true)
        #expect(loaded.html?.contains("list-manage") == false)
    }

    @Test func prefetchFillsPreviewsForNewestWithoutMarkingRead() async throws {
        for i in 1...5 { await server.deliver("Message \(i)") }
        let s = syncer()
        try await s.syncFolderList()
        _ = try await s.syncFolder("INBOX")
        #expect(try await s.prefetchBodies(mailbox: "INBOX", newest: 3) == 3)
        let rows = try store.messages(accountID: "acct", mailbox: "INBOX")
        #expect(rows.prefix(3).allSatisfy { $0.snippet.hasPrefix("Body of") })
        #expect(rows.suffix(2).allSatisfy { $0.snippet.isEmpty })
        #expect(rows.allSatisfy { !$0.seen })
        #expect(try await s.prefetchBodies(mailbox: "INBOX", newest: 3) == 0)  // already there
    }

    @Test func previewsDownloadInGroupsWithOneSelectEach() async throws {
        for i in 1...7 { await server.deliver("Message \(i)") }
        let s = syncer()
        try await s.syncFolderList()
        _ = try await s.syncFolder("INBOX")
        let before = await server.selects
        #expect(try await s.prefetchBodies(mailbox: "INBOX", newest: 7) == 7)
        #expect(await server.selects - before == 3)  // groups of 3, 3 and 1
        #expect(await server.rawFetches == 7)
    }

    @Test func olderMailLoadsFromBelowWhatIsHeld() async throws {
        for i in 1...30 { await server.deliver("Message \(i)") }
        let s = syncer(window: 10)
        try await s.syncFolderList()
        _ = try await s.syncFolder("INBOX")
        func held() throws -> [Int64] { try store.messages(accountID: "acct", mailbox: "INBOX", limit: 1000).map(\.uid).sorted() }
        #expect(try held() == Array(21...30))
        #expect(try await s.hasOlder("INBOX"))

        // Asks for 5, gets the range it had to ask for (10 UIDs wide): no gap is left behind.
        let first = try await s.loadOlder("INBOX", count: 5)
        #expect(first == .init(added: 10, reachedStart: false))
        #expect(try held() == Array(11...30))

        let second = try await s.loadOlder("INBOX", count: 50)
        #expect(second == .init(added: 10, reachedStart: true))
        #expect(try held() == Array(1...30))
        #expect(try await !s.hasOlder("INBOX"))
        #expect(try await s.loadOlder("INBOX") == .init(added: 0, reachedStart: true))

        // The folder list and later syncs keep the mark, and nothing loaded is lost.
        try await s.syncFolderList()
        await server.deliver("Message 31")
        #expect(try await s.syncFolder("INBOX").added == 1)
        #expect(try held() == Array(1...31))
        #expect(try await !s.hasOlder("INBOX"))
    }

    @Test func olderMailSkipsGapsAndSingleSearchHits() async throws {
        for i in 1...60 { await server.deliver("Message \(i)") }
        // UIDs 31...50 were deleted on the server long ago: a wide hole below the window.
        for uid in UInt32(31)...50 { await server.expungeQuietly(uid) }
        let s = syncer(window: 10)
        try await s.syncFolderList()
        _ = try await s.syncFolder("INBOX")
        let report = try await s.loadOlder("INBOX", count: 4)
        // First range 43...50 is empty, the next (27...42) holds 27...30.
        #expect(report == .init(added: 4, reachedStart: false))
        let held = try store.messages(accountID: "acct", mailbox: "INBOX", limit: 1000).map(\.uid).sorted()
        #expect(held == Array(27...30) + Array(51...60))
    }

    @Test func aSmallFolderHasNothingOlder() async throws {
        for i in 1...6 { await server.deliver("Message \(i)") }
        let s = syncer()
        try await s.syncFolderList()
        #expect(try await !s.hasOlder("INBOX"))  // never synced: nothing to ask yet
        _ = try await s.syncFolder("INBOX")
        #expect(try await !s.hasOlder("INBOX"))
    }

    @Test func previewsForChosenMessagesOnly() async throws {
        for i in 1...6 { await server.deliver("Message \(i)") }
        let s = syncer()
        try await s.syncFolderList()
        _ = try await s.syncFolder("INBOX")
        #expect(try await s.prefetchBodies(mailbox: "INBOX", uids: [2, 5, 99]) == 2)  // 99 is not a message
        let rows = try store.messages(accountID: "acct", mailbox: "INBOX")
        #expect(Set(rows.filter { !$0.snippet.isEmpty }.map(\.uid)) == [2, 5])
        #expect(try store.downloadedBodies(among: rows.compactMap(\.id)) == Set(rows.filter { [2, 5].contains($0.uid) }.compactMap(\.id)))
        #expect(rows.allSatisfy { !$0.seen })
        #expect(try await s.prefetchBodies(mailbox: "INBOX", uids: [2, 5]) == 0)
    }

    @Test func aMessageOpenedWhilePreviewsDownloadIsFetchedOnce() async throws {
        for i in 1...6 { await server.deliver("Message \(i)") }
        let s = syncer()
        try await s.syncFolderList()
        _ = try await s.syncFolder("INBOX")
        async let previews = s.prefetchBodies(mailbox: "INBOX", newest: 6)
        async let opened = s.body(mailbox: "INBOX", uid: 6)
        _ = try await previews
        #expect(try await opened.text?.contains("Body of") == true)
        #expect(await server.rawFetches == 6)  // whoever got there second used the stored copy
    }

    @Test func syncingSentThreadsMyReplyIntoTheInboxConversation() async throws {
        let original = await server.deliver("Q4 print run")
        try await server.createFolder("Sent")
        let s = syncer()
        try await s.syncFolderList()
        _ = try await s.syncFolder("INBOX")
        // My reply lands in Sent (as a sent copy would), referencing the inbox message.
        let inboxMessage = try #require(try store.message(accountID: "acct", mailbox: "INBOX", uid: Int64(original)))
        await server.deliverReply("Re: Q4 print run", to: "Sent", inReplyTo: inboxMessage.messageID!)

        let reports = try await s.syncFolders(withRoles: [.sent])
        #expect(reports.map(\.folder) == ["Sent"])
        #expect(reports.first?.added == 1)
        let thread = try #require(inboxMessage.threadID)
        #expect(try store.threadMessages(accountID: "acct", threadID: thread).map(\.subject) == ["Q4 print run", "Re: Q4 print run"])
        #expect(try store.conversations(inFolders: [("acct", "INBOX")]).first?.count == 2)
    }

    @Test func deletingMessageDropsItsBody() async throws {
        let uid = await server.deliver("Short-lived")
        let s = syncer()
        try await s.syncFolderList()
        _ = try await s.syncFolder("INBOX")
        let body = try await s.body(mailbox: "INBOX", uid: Int64(uid))

        await server.expunge(uid)
        _ = try await s.syncFolder("INBOX")
        #expect(try store.body(messageRowID: body.messageRowID) == nil)
    }

    @Test func pushSyncsOnServerChangesAndStopsOnCancel() async throws {
        await server.deliver("Before watching")
        let s = syncer()
        try await s.syncFolderList()

        var reports = s.push(folder: "INBOX").makeAsyncIterator()
        let catchUp = try #require(try await reports.next())
        #expect(catchUp.added == 1)

        await server.deliver("Pushed")
        let pushed = try #require(try await reports.next())
        #expect(pushed.added == 1)

        await server.setSeen(1)
        let flagged = try #require(try await reports.next())
        #expect(flagged.flagChanges == 1)
        #expect(try store.unreadCount(accountID: "acct", mailbox: "INBOX") == 1)

        reports = s.push(folder: "INBOX").makeAsyncIterator()  // drops the first stream: its task is cancelled
        _ = try await reports.next()
        try await Task.sleep(for: .milliseconds(100))
        #expect(await server.stoppedWatches >= 1)
    }

    @Test func concurrentOperationsNeverUseTheWrongFolder() async throws {
        // Same UID in two folders, different content: a body fetched from the wrong folder shows up.
        // INBOX has UIDs 1-2, Receipts only UID 1: an INBOX sync that runs against Receipts
        // would wrongly "see" INBOX UID 2 deleted.
        await server.deliver("Inbox one")
        await server.deliver("Inbox two")
        await server.deliver("Receipts one", to: "Receipts")
        let s = syncer()
        try await s.syncFolderList()
        _ = try await s.syncFolder("INBOX")
        _ = try await s.syncFolder("Receipts")
        await server.setSelectDelay(.milliseconds(20))

        for _ in 0..<5 {
            async let inboxSync = s.syncFolder("INBOX")
            async let receiptsBody = s.body(mailbox: "Receipts", uid: 1)
            _ = try await inboxSync
            let body = try await receiptsBody
            #expect(body.text?.contains("Receipts one") == true, "body came from the wrong folder: \(body.text ?? "nil")")
            #expect(try localUIDs() == [1, 2], "INBOX sync ran against another folder")
            try await store.dbQueue.write { try $0.execute(sql: "DELETE FROM message_body") }  // force a refetch next round
        }
    }

    @Test func unknownFolderThrows() async throws {
        await #expect(throws: AccountSyncer.SyncError.unknownFolder("Nope")) {
            _ = try await syncer().syncFolder("Nope")
        }
    }
}

@Suite struct InlineImagesTests {
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/mime")

    @Test func extractsCidImageFromRelatedPart() throws {
        let raw = try Data(contentsOf: Self.fixtures.appendingPathComponent("05-alternative-with-related-inline-image.eml"))
        let images = InlineImages.extract(fromRaw: raw)
        #expect(Array(images.keys) == ["logo@papier"])
        #expect(images["logo@papier"]?.mimeType == "image/png")
        #expect(images["logo@papier"]?.data.starts(with: [0x89, 0x50, 0x4E, 0x47]) == true)  // PNG signature
    }

    @Test func contentIDFromURL() {
        #expect(InlineImages.contentID(from: URL(string: "cid:logo@papier")!) == "logo@papier")
        #expect(InlineImages.contentID(from: URL(string: "cid:image001.png%4001D9")!) == "image001.png@01D9")
        #expect(InlineImages.contentID(from: URL(string: "https://x.example/a.png")!) == nil)
    }
}
