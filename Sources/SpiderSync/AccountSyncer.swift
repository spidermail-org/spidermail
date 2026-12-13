import Foundation
import SpiderPrivacy
import SpiderStore
import SwiftMail

/// Keeps one account's local store in step with its IMAP server.
///
/// The store is the only read model for the UI: sync writes to it, views read from it.
/// M1 scope: folder list, new mail, flag changes, server-side deletions, UIDVALIDITY resets,
/// on-demand bodies, IDLE push, outbox for local changes (AccountSyncer+Outbox.swift).
/// CONDSTORE fast path (see `syncFolderLocked`); QRESYNC is not used.
///
/// IMAP commands act on whichever folder is selected on the connection, and actors are
/// re-entrant at every `await`. Every operation that talks to the server therefore runs
/// inside `exclusive { }`, so a select and the commands that depend on it are never
/// interleaved with another operation's select.
public actor AccountSyncer {
    public let accountID: String
    let store: MailStore
    let session: any IMAPSession
    let pipeline: MailHTMLPipeline
    let initialWindow: Int
    let smtp: (any SMTPTransport)?
    /// False for providers that file sent mail themselves (Gmail), to avoid a second copy.
    let saveSentCopy: Bool
    private var selectedFolder: String?
    private var sessionBusy = false
    private var sessionWaiters: [CheckedContinuation<Void, Never>] = []

    public init(
        accountID: String, store: MailStore, session: any IMAPSession,
        pipeline: MailHTMLPipeline = MailHTMLPipeline(), initialWindow: Int = 200,
        smtp: (any SMTPTransport)? = nil, saveSentCopy: Bool = true
    ) {
        self.accountID = accountID
        self.store = store
        self.session = session
        self.pipeline = pipeline
        self.initialWindow = initialWindow
        self.smtp = smtp
        self.saveSentCopy = saveSentCopy
    }

    public struct FolderReport: Sendable, Equatable {
        public var folder: String
        public var added = 0
        public var flagChanges = 0
        public var deleted = 0
        public var wasReset = false
        /// How existing messages were checked: every flag, only changes since the CONDSTORE
        /// checkpoint, or not at all (nothing changed on the server).
        public var check: Check = .full
        /// UIDs stored by this sync (new mail, or the first window).
        public var addedUIDs: [Int64] = []
        /// First sync of the folder, or a resync after UIDVALIDITY changed: what was added is
        /// existing mail, not new mail (nothing to notify about).
        public var isInitial = false
        /// Messages whose tab was changed to the server's own (Gmail).
        public var retabbed = 0
        public enum Check: Sendable, Equatable { case full, changedSince, unchanged }
    }

    /// How often, and how long apart, a sync asks again for mail the server counted but did not hand over.
    var arrivalRetries = 4
    var arrivalRetryDelay: Duration = .milliseconds(500)
    public func setArrivalRetry(count: Int, delay: Duration) { arrivalRetries = count; arrivalRetryDelay = delay }

    public enum SyncError: Error, Equatable {
        case unknownFolder(String)
        case unknownMessage(uid: Int64)
        /// The server renumbered the folder (UIDVALIDITY changed): stored UIDs no longer mean
        /// the same messages. The folder was reset and must be synced again.
        case folderRenumbered(String)
    }

    // MARK: Folders

    @discardableResult
    public func syncFolderList() async throws -> [StoredFolder] {
        let remote = try await exclusive { try await session.listFolders() }
        // An empty list is a server hiccup, not "the account has no folders": never wipe local mail for it.
        guard !remote.isEmpty else { return try store.folders(accountID: accountID) }
        try store.removeFolders(accountID: accountID, notIn: Set(remote.map(\.name)))
        try store.upsertFolders(remote.map {
            StoredFolder(accountID: accountID, name: $0.name, role: $0.role?.rawValue, selectable: $0.selectable)
        })
        return try store.folders(accountID: accountID)
    }

    // MARK: Messages

    public func syncFolder(_ name: String) async throws -> FolderReport {
        try await exclusive { try await syncFolderLocked(name) }
    }

    private func syncFolderLocked(_ name: String) async throws -> FolderReport {
        guard var folder = try store.folder(accountID: accountID, name: name) else { throw SyncError.unknownFolder(name) }
        var report = FolderReport(folder: name)
        // "Never synced" is about the sync checkpoint, not about having rows: server search may
        // already have stored a few hits (and the UIDVALIDITY) for a folder nobody opened yet.
        var neverSynced = folder.lastSyncedAt == nil
        SyncTrace.note("\(name): sync starts (has the connection)")
        let status = try await select(name)
        SyncTrace.note("\(name): selected, \(status.messageCount) messages")

        if let known = folder.uidValidity, known != Int64(status.uidValidity) {
            // The server renumbered the folder: every local UID is meaningless now.
            try store.resetFolder(accountID: accountID, name: name)
            folder = try store.folder(accountID: accountID, name: name) ?? folder
            report.wasReset = true
            neverSynced = true
        }
        report.isInitial = neverSynced

        let local = try store.uids(accountID: accountID, mailbox: name)
        // Messages with a queued flag change keep their local state until the change is sent.
        let shielded = try store.uidsWithPendingFlagChanges(accountID: accountID, mailbox: name)
        func apply(_ flags: [RemoteFlags]) throws -> Int {
            try store.applyFlags(accountID: accountID, mailbox: name, flags
                .filter { !shielded.contains(Int64($0.uid)) }
                .map { FlagState(uid: Int64($0.uid), seen: $0.seen, flagged: $0.flagged, answered: $0.answered) })
        }
        // CONDSTORE: usable when this folder has a checkpoint from a sync with the same UIDVALIDITY
        // (a reset clears it) and the server still reports modification sequences.
        let checkpoint = folder.highestModSeq.flatMap { $0 > 0 ? UInt64($0) : nil }
        let fast: (since: UInt64, now: UInt64, lastNext: Int64)? = {
            guard let since = checkpoint, let now = status.highestModSeq, let lastNext = folder.uidNext else { return nil }
            return (since, now, lastNext)
        }()

        // 1. Flags of what we already have.
        var needsDeletionCheck = false
        if let low = local.min(), let high = local.max() {
            let range = UInt32(low)...UInt32(high)
            if let fast {
                if fast.now == fast.since && Int64(status.uidNext) == fast.lastNext && Int64(status.messageCount) == folder.messageCount {
                    // Same HIGHESTMODSEQ, UIDNEXT and message count: nothing was added, changed or removed.
                    report.check = .unchanged
                } else {
                    report.check = .changedSince
                    if fast.now != fast.since {
                        report.flagChanges = try apply(try await session.fetchFlags(uids: range, changedSince: fast.since))
                    }
                    needsDeletionCheck = true  // decided after new mail is counted (step 3)
                }
            } else {
                // Without CONDSTORE: one flags fetch, which also tells us which UIDs still exist.
                let remote = try await session.fetchFlags(uids: range)
                let remoteUIDs = Set(remote.map { Int64($0.uid) })
                report.deleted = try store.deleteMessages(accountID: accountID, mailbox: name, uids: local.subtracting(remoteUIDs))
                report.flagChanges = try apply(remote)
            }
        }

        // 2. New mail: everything above the highest UID we hold, or the newest window on first sync.
        var missedArrival = false
        let headers: [RemoteHeader]
        if report.check == .unchanged {
            headers = []
        } else if !neverSynced, let high = local.max(), high < Int64(UInt32.max) {
            let from = UInt32(high) + 1
            // uidNext == 0 means the server did not report it; ask for everything above `from`.
            let to = status.uidNext == 0 ? UInt32.max : status.uidNext &- 1
            var found = from <= to ? try await session.fetchHeaders(uids: from...to) : []
            // Gmail counts a new message a few seconds before it can be fetched (seen on a real
            // account: the count rose, UID FETCH gave nothing, and the mail showed only at the
            // next sync). When the count says something arrived and nothing came, ask again,
            // open-ended in case UIDNEXT was the stale part.
            if Int64(status.messageCount) > folder.messageCount {
                var tries = 0
                while !found.contains(where: { !local.contains(Int64($0.uid)) }), tries < arrivalRetries {
                    tries += 1
                    try await Task.sleep(for: arrivalRetryDelay)
                    found = try await session.fetchHeaders(uids: from...UInt32.max)
                }
                if tries > 0 { SyncTrace.note("\(name): counted but not fetchable at first; \(tries) more ask(s)") }
                missedArrival = !found.contains { !local.contains(Int64($0.uid)) }
            }
            headers = found
        } else {
            headers = try await session.fetchNewestHeaders(count: initialWindow, messageCount: status.messageCount)
        }
        if neverSynced {
            // Where "load older" starts from. The whole folder fitted in the window: nothing older.
            folder.windowLow = Int(status.messageCount) <= headers.count ? 1 : headers.map { Int64($0.uid) }.min()
        }
        let fresh = headers.filter { !local.contains(Int64($0.uid)) }
        try store.upsertThreaded(fresh.map { stored($0, mailbox: name) })
        report.added = fresh.count
        report.addedUIDs = fresh.map { Int64($0.uid) }

        // 3. CONDSTORE does not report expunges. The message count does: last count + arrivals
        // (UIDs at or above the last UIDNEXT) - current count = messages removed since then.
        if needsDeletionCheck, let fast, let low = local.min(), let high = local.max() {
            let arrivals = headers.filter { Int64($0.uid) >= fast.lastNext }.count
            if folder.messageCount + Int64(arrivals) != Int64(status.messageCount) {
                let remoteUIDs = Set(try await session.fetchFlags(uids: UInt32(low)...UInt32(high)).map { Int64($0.uid) })
                report.deleted = try store.deleteMessages(accountID: accountID, mailbox: name, uids: local.subtracting(remoteUIDs))
            }
        }

        // 4. The server's own inbox tabs (Gmail). New mail was sorted by our rules when stored;
        // the server's answer replaces that. New mail is asked about on its own (a small UID
        // range, and the questions stop as soon as every new message has a tab: usually one or
        // two round trips, since this runs before the mail is shown). Everything held is asked
        // once per connection (a message moved between tabs elsewhere is picked up then).
        SyncTrace.note("\(name): \(fresh.count) new stored")
        if folder.role == FolderRole.inbox.rawValue, !fresh.isEmpty || !tabbedFolders.contains(name) {
            let wanted = tabbedFolders.contains(name) ? Set(fresh.map { Int64($0.uid) }) : local.union(fresh.map { Int64($0.uid) })
            // A failed question is not worth failing the sync: the mail keeps the tab our rules
            // gave it, and the next sync asks again (the folder is not marked as asked).
            do {
                if let retabbed = try await readServerTabs(name, wanted: wanted) { report.retabbed = retabbed }
                tabbedFolders.insert(name)
            } catch {}
        }

        folder.uidValidity = Int64(status.uidValidity)
        folder.uidNext = Int64(status.uidNext)
        // While flag changes are queued, their server flags were skipped above; keep the old
        // checkpoint so the next sync asks for those changes again.
        let newCheckpoint = status.highestModSeq.map { Int64(clamping: $0) }
        folder.highestModSeq = shielded.isEmpty ? newCheckpoint : (fast != nil ? folder.highestModSeq : nil)
        // A message that was counted but never came keeps the old count, so the next sync cannot
        // call the folder unchanged and looks again.
        if !missedArrival { folder.messageCount = Int64(status.messageCount) }
        folder.lastSyncedAt = Date()
        try store.saveFolder(folder)
        return report
    }

    /// Asks the server which inbox tab each of these messages is in and stores the answer.
    /// nil when the server has no tabs. The folder must be selected.
    private func readServerTabs(_ name: String, wanted: Set<Int64>) async throws -> Int? {
        guard let low = wanted.min(), let high = wanted.max() else { return nil }
        do {
            var remaining = wanted
            var byCategory: [MailCategory: Set<Int64>] = [:]
            for tab in ServerTab.askOrder where !remaining.isEmpty {
                guard let hits = try await session.serverTab(tab, uids: UInt32(low)...UInt32(high)) else { return nil }
                // The first tab to list a message keeps it, and Primary is asked first.
                let mine = Set(hits.map(Int64.init)).intersection(remaining)
                byCategory[Self.category(for: tab)] = mine
                remaining.subtract(mine)
            }
            SyncTrace.note("\(name): tabs read for \(wanted.count) message(s)")
            return try store.applyServerCategories(accountID: accountID, mailbox: name, uids: low...high, byCategory)
        }
    }

    public struct OlderReport: Sendable, Equatable {
        public var added = 0
        /// Nothing older is left on the server.
        public var reachedStart = false
    }

    /// Whether the folder may hold mail older than what is on this Mac.
    public func hasOlder(_ name: String) throws -> Bool {
        guard let folder = try store.folder(accountID: accountID, name: name), folder.lastSyncedAt != nil else { return false }
        return folder.windowLow != 1
    }

    /// Loads about `count` more messages below the ones held (scrolling to the end of a list).
    /// IMAP cannot ask for "the n messages below this UID", so UID ranges below the mark are
    /// asked for, each twice as wide as the last, until enough came or UID 1 was reached.
    public func loadOlder(_ name: String, count: Int = 200) async throws -> OlderReport {
        try await exclusive { [self] in
            guard var folder = try store.folder(accountID: accountID, name: name), folder.lastSyncedAt != nil else { return OlderReport() }
            if folder.windowLow == 1 { return OlderReport(reachedStart: true) }
            _ = try await selectVerified(name)
            let local = try store.uids(accountID: accountID, mailbox: name)
            // Synced before the mark was recorded: the newest `initialWindow` held are certainly
            // an unbroken run (anything lower may be a single search hit).
            var mark = folder.windowLow ?? {
                let newest = local.sorted(by: >)
                return newest.isEmpty ? 1 : newest[min(initialWindow, newest.count) - 1]
            }()
            var report = OlderReport()
            var span: Int64 = Int64(max(count, 1)) * 2
            var fresh: [RemoteHeader] = []
            while mark > 1, fresh.count < count {
                let low = max(1, mark - span)
                let found = try await session.fetchHeaders(uids: UInt32(low)...UInt32(mark - 1))
                fresh += found.filter { !local.contains(Int64($0.uid)) }
                mark = low
                span *= 2
            }
            try store.upsertThreaded(fresh.map { stored($0, mailbox: name) })
            if folder.role == FolderRole.inbox.rawValue {
                // If this fails the older mail keeps our own rules' tab until the next connection asks.
                _ = try? await readServerTabs(name, wanted: Set(fresh.map { Int64($0.uid) }))
            }
            // Re-read: storing does not touch the folder row, but keep to one writer of the mark.
            folder = try store.folder(accountID: accountID, name: name) ?? folder
            folder.windowLow = mark
            try store.saveFolder(folder)
            report.added = fresh.count
            report.reachedStart = mark <= 1
            return report
        }
    }

    /// Searches the account's mail on the server (IMAP SEARCH TEXT), for mail that is not on this
    /// Mac. Gmail-style accounts search "All Mail" once; others search Inbox, Archive and Sent.
    /// Headers of up to `limit` of the newest hits not stored yet are fetched and stored (bodies
    /// stay on the server until opened). Returns the row IDs of all hits stored here, newest first.
    public func searchServer(_ query: String, limit: Int = 50) async throws -> [Int64] {
        let parsed = SearchQuery.parse(query)
        let text = parsed.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let criteria = ServerSearch(text: text.isEmpty ? nil : text, from: parsed.from,
                                    unseen: parsed.unread, flagged: parsed.flagged)
        guard criteria.isUseful else { return [] }
        let folders = try store.folders(accountID: accountID).filter(\.selectable)
        let targets: [StoredFolder]
        if let all = folders.first(where: { $0.role == FolderRole.all.rawValue }) {
            targets = [all]
        } else {
            let roles: [FolderRole] = [.inbox, .archive, .sent]
            targets = roles.compactMap { role in folders.first { $0.role == role.rawValue } }
        }
        var hits: [(folder: String, uid: Int64)] = []
        var failures: [Error] = []
        for target in targets {
          do {
            let found: [UInt32] = try await exclusive {
                var folder = target
                let status = try await select(folder.name)
                if let known = folder.uidValidity, known != Int64(status.uidValidity) {
                    try store.resetFolder(accountID: accountID, name: folder.name)
                    folder.uidValidity = nil
                }
                if folder.uidValidity == nil {
                    // First contact with a folder we do not sync (e.g. All Mail): remember its
                    // UIDVALIDITY so a later renumbering resets what we store from it.
                    folder.uidValidity = Int64(status.uidValidity)
                    // Only this column: the row read before the lock may be stale by now.
                    try store.setFolderUIDValidity(accountID: accountID, name: folder.name, Int64(status.uidValidity))
                }
                let uids = Array(try await session.search(criteria).sorted(by: >).prefix(limit))
                let known = try store.uids(accountID: accountID, mailbox: folder.name)
                let missing = uids.filter { !known.contains(Int64($0)) }
                if !missing.isEmpty {
                    let headers = try await session.fetchHeaders(uidList: missing)
                    try store.upsertThreaded(headers.map { stored($0, mailbox: folder.name) })
                }
                return uids
            }
            hits += found.map { (target.name, Int64($0)) }
          } catch {
            failures.append(error)  // one folder failing must not lose the others' results
          }
        }
        if hits.isEmpty, let first = failures.first, failures.count == targets.count { throw first }
        var rows: [(id: Int64, date: Date)] = []
        for hit in hits {
            // The server cannot filter on attachments; stored state decides that (and re-checks the rest).
            if let m = try store.message(accountID: accountID, mailbox: hit.folder, uid: hit.uid), let id = m.id,
               parsed.matchesFilters(m) {
                rows.append((id, m.date ?? .distantPast))
            }
        }
        return rows.sorted { $0.date > $1.date }.prefix(limit).map(\.id)
    }

    /// Syncs every folder that has one of `roles` (e.g. Sent, so your replies join their
    /// conversations without opening Sent). Folders without that role are left alone.
    @discardableResult
    public func syncFolders(withRoles roles: Set<FolderRole>) async throws -> [FolderReport] {
        let names = try store.folders(accountID: accountID)
            .filter { $0.selectable && ($0.role.flatMap(FolderRole.init(rawValue:)).map(roles.contains) ?? false) }
            .map(\.name)
        var reports: [FolderReport] = []
        for name in names { reports.append(try await syncFolder(name)) }
        return reports
    }

    /// Folders whose server tabs were read at least once by this syncer (one per connection).
    var tabbedFolders: Set<String> = []

    static func category(for tab: ServerTab) -> MailCategory {
        switch tab {
        case .primary: .primary
        case .social: .social
        case .promotions: .promos
        case .updates: .updates
        case .forums: .forums
        }
    }

    func stored(_ h: RemoteHeader, mailbox: String) -> StoredMessage {
        var m = StoredMessage(
            accountID: accountID, mailbox: mailbox, uid: Int64(h.uid), messageID: h.messageID,
            subject: h.subject, fromName: h.fromName, fromAddress: h.fromAddress, date: h.date, snippet: "",
            seen: h.seen, flagged: h.flagged, answered: h.answered, size: h.size.map(Int64.init),
            inReplyTo: h.inReplyTo, listUnsubscribe: h.listUnsubscribe
        )
        m.listUnsubscribePost = h.listUnsubscribePost
        m.references = h.references
        m.hasAttachment = h.hasAttachment
        // Your correction for this sender wins over the rules.
        m.category = (try? store.senderCategory(h.fromAddress)) ?? MailClassifier.classify(.init(
            fromAddress: h.fromAddress, subject: h.subject, listUnsubscribe: h.listUnsubscribe != nil,
            listID: h.listID, precedence: h.precedence, autoSubmitted: h.autoSubmitted))
        return m
    }

    // MARK: Push

    /// Watches a folder with IDLE and re-syncs it whenever the server reports a change.
    /// Yields one report per sync (the first one runs immediately, to catch up).
    /// Cancelling the consuming task stops the watch and closes its connection.
    public nonisolated func push(folder: String) -> AsyncThrowingStream<FolderReport, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    // Mail first, on the connection we already hold: the watch needs a second
                    // connection and its own sign-in (1.8 s on Gmail, measured 2026-12-11), and
                    // the folder used to stay empty on screen for that long.
                    continuation.yield(try await self.syncFolder(folder))
                    let watch = try await self.session.watch(folder: folder)
                    defer { Task { await watch.stop() } }
                    // What changed while the watch was being set up would otherwise wait for
                    // the next signal.
                    let again = try await self.syncFolder(folder)
                    if again.added + again.flagChanges + again.deleted + again.retabbed > 0 || again.wasReset {
                        continuation.yield(again)
                    }
                    for await _ in watch.changes {
                        try Task.checkCancellation()
                        SyncTrace.note("\(folder): the server signalled a change")
                        continuation.yield(try await self.syncFolder(folder))
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Bodies

    /// Returns the cached body, or downloads it (without marking it read), runs it through the
    /// privacy pipeline with remote content blocked, and caches it in the encrypted store.
    /// The message the user is waiting for: it goes ahead of queued background work (inbox
    /// checks, previews), behind only the operation already running.
    public func body(mailbox: String, uid: Int64) async throws -> StoredBody {
        guard let message = try store.message(accountID: accountID, mailbox: mailbox, uid: uid), let rowID = message.id
        else { throw SyncError.unknownMessage(uid: uid) }
        if let cached = try store.body(messageRowID: rowID) { return cached }

        let raw: Data? = try await exclusive(first: true) {
            // A preview download may have stored it while we waited for the connection.
            if try store.body(messageRowID: rowID) != nil { return nil }
            _ = try await selectVerified(mailbox)
            return try await session.fetchRawMessage(uid: UInt32(uid))
        }
        if raw == nil, let cached = try store.body(messageRowID: rowID) { return cached }
        guard let raw else { throw SyncError.unknownMessage(uid: uid) }
        return try keep(raw: raw, messageRowID: rowID)
    }

    private func keep(raw: Data, messageRowID rowID: Int64) throws -> StoredBody {
        let body = try Self.render(raw: raw, messageRowID: rowID, pipeline: pipeline, allowRemoteContent: false)
        try store.saveBody(body)
        try store.setSnippet(messageRowID: rowID, Self.snippet(text: body.text, html: body.html))
        if let from = try store.messages(rowIDs: [rowID]).first?.fromAddress {
            try store.setSenderVerified(messageRowID: rowID, SenderVerification.isAuthenticated(rawMessage: raw, fromAddress: from))
        }
        return body
    }

    /// Downloads bodies nobody asked for yet, so opening them is instant. A few per turn with
    /// the connection (one SELECT for the group), so a message the user opens waits for one
    /// group at most.
    public func prefetchBodies(mailbox: String, newest limit: Int = 30, maxSize: Int64 = 1_000_000) async throws -> Int {
        try await download(try store.messages(accountID: accountID, mailbox: mailbox, limit: limit), mailbox: mailbox, maxSize: maxSize)
    }

    /// The same for chosen messages of one folder: the rows on screen that have no preview yet.
    public func prefetchBodies(mailbox: String, uids: [Int64], maxSize: Int64 = 1_000_000) async throws -> Int {
        let wanted = try uids.compactMap { try store.message(accountID: accountID, mailbox: mailbox, uid: $0) }
        return try await download(wanted, mailbox: mailbox, maxSize: maxSize)
    }

    private func download(_ messages: [StoredMessage], mailbox: String, maxSize: Int64) async throws -> Int {
        var missing: [(rowID: Int64, uid: Int64)] = []
        for message in messages where (message.size ?? 0) <= maxSize {
            guard let rowID = message.id, try store.body(messageRowID: rowID) == nil else { continue }
            missing.append((rowID, message.uid))
        }
        var fetched = 0
        var rest = missing[...]
        while !rest.isEmpty {
            try Task.checkCancellation()
            let group = rest.prefix(Self.prefetchGroup)
            rest = rest.dropFirst(Self.prefetchGroup)
            let raws: [(rowID: Int64, raw: Data)] = try await exclusive {
                var out: [(rowID: Int64, raw: Data)] = []
                var selected = false
                for item in group where try store.body(messageRowID: item.rowID) == nil {
                    if !selected { _ = try await selectVerified(mailbox); selected = true }
                    out.append((item.rowID, try await session.fetchRawMessage(uid: UInt32(item.uid))))
                }
                return out
            }
            for item in raws {
                _ = try keep(raw: item.raw, messageRowID: item.rowID)
                fetched += 1
            }
        }
        return fetched
    }
    static let prefetchGroup = 3

    /// Parses raw RFC 822 and builds a safe body. Also used to re-render with remote content
    /// allowed ("Load Images") from the stored raw source, without touching the network.
    public static func render(raw: Data, messageRowID: Int64, pipeline: MailHTMLPipeline, allowRemoteContent: Bool) throws -> StoredBody {
        let parsed = try EMLParser.parse(raw)
        var html: String?
        var trackers = 0, blocked = 0
        if let source = parsed.htmlBody {
            let result = try pipeline.process(html: source, allowRemoteContent: allowRemoteContent)
            html = result.html
            trackers = result.removedTrackers.count
            blocked = result.blockedRemoteCount
        }
        let names = parsed.attachments
            .filter { $0.contentType.lowercased() != "message/rfc822" }
            .map { $0.filename ?? $0.suggestedFilename }
        let searchText = parsed.textBody ?? html.flatMap { try? MailHTMLPipeline.plainText(fromHTML: $0) } ?? ""
        return StoredBody(
            messageRowID: messageRowID, raw: raw, text: parsed.textBody, html: html,
            trackersRemoved: trackers, remoteBlocked: blocked, attachmentNames: names, searchText: searchText
        )
    }

    /// List preview: the new part of a reply (quoted history left out), collapsed to one line.
    static func snippet(text: String?, html: String?) -> String {
        let source = text.map { QuotedText.split($0).body } ?? html.flatMap { try? MailHTMLPipeline.plainText(fromHTML: $0) } ?? ""
        let collapsed = source.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(collapsed.prefix(200))
    }

    /// Runs `operation` with the IMAP session to itself (FIFO). Not re-entrant: never call
    /// `exclusive` from inside an operation.
    /// `first` puts the caller at the head of the queue (something the user is waiting for).
    func exclusive<T>(first: Bool = false, _ operation: () async throws -> T) async throws -> T {
        if sessionBusy {
            await withCheckedContinuation { first ? sessionWaiters.insert($0, at: 0) : sessionWaiters.append($0) }
        } else {
            sessionBusy = true
        }
        defer {
            if sessionWaiters.isEmpty { sessionBusy = false } else { sessionWaiters.removeFirst().resume() }
        }
        return try await operation()
    }

    /// Selects a folder for a command that names stored UIDs. If the server renumbered the folder
    /// since we stored them, the folder is reset (its queued changes go with it) and this throws:
    /// acting on the old UIDs would hit different messages.
    func selectVerified(_ name: String) async throws -> FolderStatus {
        let status = try await select(name)
        if let known = try store.folder(accountID: accountID, name: name)?.uidValidity, known != Int64(status.uidValidity) {
            try store.resetFolder(accountID: accountID, name: name)
            throw SyncError.folderRenumbered(name)
        }
        return status
    }

    func select(_ name: String) async throws -> FolderStatus {
        let status = try await session.select(name)
        selectedFolder = name
        return status
    }
}
