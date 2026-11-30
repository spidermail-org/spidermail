import Foundation
import Observation
import SpiderPrivacy
import SpiderStore
import SpiderSync

/// App state. The encrypted store is the only source for what views show; sync writes to it
/// and the model re-reads after each sync. User actions go through the syncer's outbox:
/// applied locally at once, sent to the server in the background, undoable.
@MainActor @Observable
final class AppModel {
    private(set) var account: AccountConfig?
    private(set) var folders: [StoredFolder] = []
    private(set) var unread: [String: Int] = [:]
    private(set) var messages: [StoredMessage] = []
    private(set) var body: StoredBody?
    private(set) var inlineImages: [String: InlineImage] = [:]
    private(set) var status = ""
    private(set) var lastError: String?
    var showAddAccount = false

    var selectedFolder: String? {
        didSet { guard selectedFolder != oldValue else { return }; folderChanged() }
    }
    /// Selected message rows. The reader shows a message only when exactly one is selected.
    var selection: Set<Int64> = [] {
        didSet {
            guard selection != oldValue else { return }
            let single = selection.count == 1 ? selection.first : nil
            let oldSingle = oldValue.count == 1 ? oldValue.first : nil
            if single != oldSingle { messageChanged() }
        }
    }
    var selectedMessageID: Int64? {
        get { selection.count == 1 ? selection.first : nil }
        set { selection = newValue.map { [$0] } ?? [] }
    }
    var selectedMessage: StoredMessage? { selectedMessageID.flatMap { id in messages.first { $0.id == id } } }
    var selectedMessages: [StoredMessage] { messages.filter { $0.id.map(selection.contains) ?? false } }

    private var store: MailStore?
    private(set) var ledger: NetworkLedger?
    private var session: SwiftMailIMAPSession?
    private var syncer: AccountSyncer?
    private var pushTask: Task<Void, Never>?
    private var inboxTask: Task<Void, Never>?
    private var inboxName: String?
    private var bodyTask: Task<Void, Never>?

    // MARK: Startup and accounts

    private var started = false

    /// Runs once per launch (the app delegate calls it).
    func start() async {
        guard !started else { return }
        started = true
        #if DEBUG
        if let dev = DevAccount.fromEnvironment(), AccountRegistry.load().first != dev.config {
            try? await addAccount(dev.config, password: dev.password)
            return
        }
        #endif
        guard let config = AccountRegistry.load().first else {
            debugLog("start: no saved account, showing sign-in")
            showAddAccount = true
            return
        }
        do {
            guard let credential = try storedCredential(for: config) else {
                debugLog("start: no stored credential for \(config.auth?.rawValue ?? "password") account, showing sign-in")
                showAddAccount = true
                return
            }
            debugLog("start: connecting \(config.imap.host):\(config.imap.port)")
            try await connect(config, credential: credential)
        } catch {
            report(error)
        }
    }

    /// The password, or OAuth tokens wrapped in a provider that refreshes them and writes each
    /// rotated refresh token back to the Keychain.
    private func storedCredential(for config: AccountConfig) throws -> MailCredential? {
        if config.usesMicrosoft {
            guard let data = try Keychain.read(service: AccountConfig.oauthTokensService, account: config.passwordKeychainAccount),
                  let tokens = try? JSONDecoder().decode(OAuthTokens.self, from: data),
                  let clientID = ProviderPresets.microsoftClientID
            else { return nil }
            return .oauth(tokenProvider(tokens, clientID: clientID, keychainAccount: config.passwordKeychainAccount))
        }
        guard let pw = try Keychain.read(service: AccountConfig.passwordService, account: config.passwordKeychainAccount),
              let password = String(data: pw, encoding: .utf8)
        else { return nil }
        return .password(password)
    }

    private func tokenProvider(_ tokens: OAuthTokens, clientID: String, keychainAccount: String) -> AccessTokenProvider {
        AccessTokenProvider(
            tokens: tokens,
            client: OAuthClient(provider: .microsoft(clientID: clientID), ledger: ledger),
            onRefresh: { fresh in
                if let data = try? JSONEncoder().encode(fresh) {
                    try? Keychain.write(data, service: AccountConfig.oauthTokensService, account: keychainAccount)
                }
            })
    }

    /// Verifies the login first; only then stores the password and settings.
    func addAccount(_ config: AccountConfig, password: String) async throws {
        status = "Signing in to \(config.imap.host)..."
        let probe = try await SwiftMailIMAPSession.connect(endpoint: config.imap, username: config.username, password: password)
        await probe.disconnect()
        try Keychain.write(Data(password.utf8), service: AccountConfig.passwordService, account: config.passwordKeychainAccount)
        try AccountRegistry.save([config])
        showAddAccount = false
        try await connect(config, credential: .password(password))
    }

    var microsoftSignInAvailable: Bool { ProviderPresets.microsoftClientID != nil }

    /// Microsoft sign-in: system browser + local redirect receiver + PKCE, then XOAUTH2 for IMAP
    /// and SMTP. The login is verified before anything is saved.
    func signInWithMicrosoft(email: String) async throws {
        guard let clientID = ProviderPresets.microsoftClientID else {
            throw OAuthError("Microsoft sign-in is not set up in this build (no app registration ID).")
        }
        prepareLedger()
        let provider = OAuthProvider.microsoft(clientID: clientID)
        let pkce = PKCE()
        let state = PKCE.randomVerifier()
        let receiver = try LoopbackReceiver(expectedState: state)
        defer { receiver.stop() }
        status = "Waiting for Microsoft sign-in in your browser..."
        BrowserHandoff.open(provider.authorizationURL(redirectURI: receiver.redirectURI, state: state,
                                                      codeChallenge: pkce.challenge, loginHint: email),
                            reason: "Microsoft sign-in page")
        let code = try await receiver.waitForCode()
        status = "Finishing sign-in..."
        let tokens = try await OAuthClient(provider: provider, ledger: ledger)
            .exchange(code: code, verifier: pkce.verifier, redirectURI: receiver.redirectURI)

        let servers = ProviderPresets.microsoft(for: email)
        let config = AccountConfig(email: email, displayName: email, imap: servers.imap, smtp: servers.smtp,
                                   username: email, auth: .microsoft)
        let provider_ = tokenProvider(tokens, clientID: clientID, keychainAccount: config.passwordKeychainAccount)
        let probe = try await SwiftMailIMAPSession.connect(endpoint: config.imap, username: email, credential: .oauth(provider_))
        await probe.disconnect()
        try Keychain.write(try JSONEncoder().encode(tokens), service: AccountConfig.oauthTokensService, account: config.passwordKeychainAccount)
        try AccountRegistry.save([config])
        showAddAccount = false
        try await connect(config, credential: .oauth(provider_))
    }

    /// The ledger needs the store; sign-in can happen before an account is connected.
    private func prepareLedger() {
        guard ledger == nil, let store = store ?? (try? openStore()) else { return }
        self.store = store
        ledger = NetworkLedger(store: store)
        BrowserHandoff.ledger = ledger
    }

    private func connect(_ config: AccountConfig, credential: MailCredential) async throws {
        account = config
        let store = try store ?? openStore()
        self.store = store
        let ledger = ledger ?? NetworkLedger(store: store)
        self.ledger = ledger
        BrowserHandoff.ledger = ledger
        BrowserHandoff.accountID = config.id
        status = "Connecting..."
        let session = try await SwiftMailIMAPSession.connect(endpoint: config.imap, username: config.username, credential: credential,
                                                             ledger: ledger, accountID: config.id)
        self.session = session
        let smtp = config.smtp.map {
            SwiftMailSMTPTransport(endpoint: $0, username: config.username, credential: credential, ledger: ledger, accountID: config.id)
        }
        let syncer = AccountSyncer(accountID: config.id, store: store, session: session,
                                   smtp: smtp, saveSentCopy: !config.serverSavesSentCopy)
        self.syncer = syncer
        debugLog("connected; loading folders")
        status = "Loading folders..."
        try await syncer.syncFolderList()
        reloadFolders()
        inboxName = folders.first { $0.role == "inbox" }?.name
        startInboxWatch()
        selectedFolder = inboxName ?? folders.first?.name
        scheduleFlush(after: 0)  // send anything left queued from a previous run
        // A send interrupted by a crash may have gone out: never resend it, hand it back.
        let interrupted = try await syncer.recoverInterruptedSends()
        if !interrupted.isEmpty {
            lastError = interrupted.map { "\"\($0.subject)\": \($0.note)" }.joined(separator: "\n\n")
        }
        reloadDrafts()
        scheduleSendFlush(after: 0)
    }

    private func openStore() throws -> MailStore {
        let account = "default"
        let key: Data
        if let existing = try Keychain.read(service: AccountConfig.storeKeyService, account: account) {
            key = existing
        } else {
            key = .randomStoreKey()
            try Keychain.write(key, service: AccountConfig.storeKeyService, account: account)
        }
        return try MailStore(path: AppPaths.storeFile.path, key: key)
    }

    // MARK: Folders and messages

    private func reloadFolders() {
        guard let store, let account else { return }
        folders = ((try? store.folders(accountID: account.id)) ?? [])
            .filter(\.selectable)
            .sorted { Self.folderOrder($0) < Self.folderOrder($1) }
        unread = Dictionary(uniqueKeysWithValues: folders.map {
            ($0.name, (try? store.unreadCount(accountID: account.id, mailbox: $0.name)) ?? 0)
        })
    }

    static func folderOrder(_ f: StoredFolder) -> (Int, String) {
        let roles = ["inbox", "flagged", "drafts", "sent", "archive", "all", "junk", "trash"]
        return (f.role.flatMap { roles.firstIndex(of: $0) } ?? roles.count, f.name.lowercased())
    }

    // MARK: Search

    /// Full-text search over everything stored locally for this account (all folders).
    var searchText = "" {
        didSet { guard searchText != oldValue else { return }; selection = []; reloadMessages() }
    }
    var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    private func reloadMessages() {
        guard let store, let account else { messages = []; return }
        if isSearching {
            messages = (try? store.search(searchText, accountID: account.id, limit: 300)) ?? []
            return
        }
        guard let folder = selectedFolder else { messages = []; return }
        messages = (try? store.messages(accountID: account.id, mailbox: folder, limit: 500)) ?? []
        unread[folder] = (try? store.unreadCount(accountID: account.id, mailbox: folder)) ?? 0
    }

    /// The inbox stays live (IDLE) whatever folder is on screen, so its unread count is current.
    private func startInboxWatch() {
        inboxTask?.cancel()
        guard let syncer, let inbox = inboxName else { return }
        inboxTask = Task { [weak self] in
            do {
                for try await report in syncer.push(folder: inbox) {
                    guard let self, let store = self.store, let account = self.account else { return }
                    self.unread[inbox] = (try? store.unreadCount(accountID: account.id, mailbox: inbox)) ?? 0
                    if self.selectedFolder == inbox {
                        self.reloadMessages()
                        self.status = report.added > 0 ? "\(report.added) new in \(inbox)" : "\(inbox) up to date"
                    }
                }
            } catch {
                self?.report(error)
            }
        }
    }

    private func folderChanged() {
        searchText = ""
        selectedMessageID = nil
        reloadMessages()
        pushTask?.cancel()
        // The inbox already has its own watch; other folders get one while they are on screen.
        guard let syncer, let folder = selectedFolder, folder != inboxName else { return }
        status = "Syncing \(folder)..."
        // One IDLE watch, on the folder being looked at. The first report is the catch-up sync.
        pushTask = Task { [weak self] in
            do {
                for try await report in syncer.push(folder: folder) {
                    guard let self else { return }
                    self.reloadMessages()
                    self.status = report.added > 0 ? "\(report.added) new in \(folder)" : "\(folder) up to date"
                }
            } catch {
                self?.report(error)
            }
        }
    }

    // MARK: Reader

    private func messageChanged() {
        body = nil
        inlineImages = [:]
        bodyTask?.cancel()
        // A message's own folder, not the sidebar's: search results come from any folder.
        guard let syncer, let message = selectedMessage else { return }
        let folder = message.mailbox
        if !message.seen { markReadOnOpen(message, in: folder) }
        bodyTask = Task { [weak self] in
            do {
                let body = try await syncer.body(mailbox: folder, uid: message.uid)
                guard let self, self.selectedMessageID == message.id else { return }
                self.body = body
                self.inlineImages = InlineImages.extract(fromRaw: body.raw)
                self.reloadMessages()  // snippet is filled in once the body is downloaded
            } catch {
                self?.report(error)
            }
        }
    }

    /// "Load Images": re-render from the stored source with remote content allowed. Trackers stay removed.
    func loadRemoteContent() {
        guard let current = body,
              let rendered = try? AccountSyncer.render(raw: current.raw, messageRowID: current.messageRowID,
                                                       pipeline: MailHTMLPipeline(), allowRemoteContent: true)
        else { return }
        // The web view, not our code, makes these requests; record where they will go first.
        for host in NetworkLedger.remoteHosts(inHTML: current.html ?? "") {
            ledger?.record(.remoteContent, host: host, port: nil, encrypted: false, accountID: account?.id,
                           detail: "Images in \"\(selectedMessage?.subject ?? "a message")\"")
        }
        body = rendered
    }

    // MARK: Unsubscribe

    var unsubscribeMethod: UnsubscribeMethod? {
        guard let m = selectedMessage else { return nil }
        return UnsubscribeMethod.best(listUnsubscribe: m.listUnsubscribe, oneClickPost: m.listUnsubscribePost)
    }

    /// Leaves the selected message's mailing list by the quietest method it offers.
    func unsubscribe() {
        guard let method = unsubscribeMethod, let message = selectedMessage, let account else { return }
        let list = message.fromName.isEmpty ? message.fromAddress : message.fromName
        switch method {
        case .oneClick(let url):
            Task {
                do {
                    try await OneClickUnsubscriber(ledger: ledger).unsubscribe(url, accountID: account.id)
                    status = "Unsubscribed from \(list)"
                } catch {
                    report(error)
                }
            }
        case .email(let to, let subject, let body):
            guard let syncer else { return }
            Task {
                do {
                    let request = OutgoingMessage(from: account.address, to: [MailAddress(address: to)], subject: subject, text: body)
                    _ = try await syncer.queueSend(request, fromDraft: nil, delay: 0)
                    scheduleSendFlush(after: 0)
                    status = "Unsubscribe email sent to \(list)"
                } catch {
                    report(error)
                }
            }
        case .webPage(let url):
            BrowserHandoff.open(url, reason: "Unsubscribe page for \(list)")
        }
    }

    // MARK: Network ledger

    func networkDestinations() -> [NetworkDestination] { (try? store?.networkDestinations()) ?? [] }
    func networkEvents() -> [NetworkEvent] { (try? store?.networkEvents()) ?? [] }

    // MARK: Actions

    struct UndoOffer: Identifiable, Equatable {
        enum Target: Equatable { case changes([UndoTicket]), send(SendTicket) }
        let id = UUID()
        let label: String
        let target: Target
    }
    private(set) var undoOffer: UndoOffer?

    /// In Trash or Junk, Delete means "delete permanently" and needs confirmation.
    var inTrashOrJunk: Bool {
        // While searching, the selected messages' own folders decide.
        let names = isSearching ? Set(selectedMessages.map(\.mailbox)) : Set([selectedFolder].compactMap { $0 })
        guard !names.isEmpty else { return false }
        return names.allSatisfy { name in
            let role = folders.first { $0.name == name }?.role
            return role == "trash" || role == "junk"
        }
    }
    var confirmPermanentDelete = false

    func archive() { perform(.archive) }
    func trash() {
        if inTrashOrJunk { confirmPermanentDelete = !selectedMessages.isEmpty } else { perform(.trash) }
    }
    func deletePermanentlyConfirmed() { perform(.deletePermanently) }
    /// Mixed selections go to "read" / "flagged" first, as in Apple Mail.
    func toggleRead() { let m = selectedMessages; if !m.isEmpty { perform(.markRead(m.contains { !$0.seen })) } }
    func toggleFlag() { let m = selectedMessages; if !m.isEmpty { perform(.flag(m.contains { !$0.flagged })) } }

    func perform(_ action: MailAction) {
        let targets = selectedMessages
        guard let syncer, !targets.isEmpty else { return }
        let hides = action == .archive || action == .trash || action == .deletePermanently
        let next = hides ? neighbour(after: targets) : nil
        // One queued change per folder (search results can span folders).
        let byFolder = Dictionary(grouping: targets, by: \.mailbox)
        Task {
            do {
                var tickets: [UndoTicket] = []
                for (folder, messages) in byFolder.sorted(by: { $0.key < $1.key }) {
                    tickets.append(try await syncer.perform(action, mailbox: folder, uids: messages.map(\.uid)))
                }
                if hides { selectedMessageID = next }
                reloadMessages()
                if action == .deletePermanently {
                    status = Self.label(for: action, count: targets.count)  // nothing to undo
                } else {
                    undoOffer = UndoOffer(label: Self.label(for: action, count: targets.count), target: .changes(tickets))
                }
                // Moves wait out the undo window before they are sent; everything else goes now.
                scheduleFlush(after: tickets.contains { $0.kind.isMove } ? AccountSyncer.defaultUndoWindow + 0.5 : 0)
            } catch {
                report(error)
            }
        }
    }

    func undo() {
        guard let offer = undoOffer, let syncer else { return }
        undoOffer = nil
        guard case .changes(let tickets) = offer.target else {
            if case .send(let sendTicket) = offer.target { undoSend(sendTicket) }
            return
        }
        Task {
            do {
                var undone: [UndoTicket] = []
                for ticket in tickets where try await syncer.undo(ticket) { undone.append(ticket) }
                guard !undone.isEmpty else {
                    status = "Already sent to the server, can't undo"
                    return
                }
                reloadMessages()
                let restored = undone.filter(\.kind.isMove)
                if !restored.isEmpty {
                    selection = Set(messages.filter { m in restored.contains { $0.mailbox == m.mailbox && $0.uids.contains(m.uid) } }.compactMap(\.id))
                }
                if undone.contains(where: { !$0.kind.isMove }) { scheduleFlush(after: 0) }  // reversing flag changes
                status = undone.count == tickets.count ? "Undone: \(offer.label.lowercased())" : "Partly undone: some changes had already been sent"
            } catch {
                report(error)
            }
        }
    }

    func dismissUndo(_ id: UndoOffer.ID) {
        if undoOffer?.id == id { undoOffer = nil }
    }

    private func markReadOnOpen(_ message: StoredMessage, in folder: String) {
        guard let syncer else { return }
        Task {
            do {
                try await syncer.perform(.markRead(true), mailbox: folder, uids: [message.uid])
                reloadMessages()
                scheduleFlush(after: 0)
            } catch {
                report(error)
            }
        }
    }

    /// Sends due outbox changes after `delay`. Changes the server rejected were rolled back by
    /// the syncer; say so. Flag changes that hit an error are retried a little later.
    private func scheduleFlush(after delay: TimeInterval) {
        guard let syncer else { return }
        Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            do {
                let result = try await syncer.flushOutbox()
                guard let self else { return }
                if !result.rolledBack.isEmpty { self.lastError = result.rolledBack.joined(separator: "\n") }
                if result.willRetry > 0 { self.scheduleFlush(after: 10) }
                self.reloadMessages()
                self.reloadFolders()
            } catch {
                self?.report(error)
            }
        }
    }

    /// The message to select after the targets disappear: the next one below them, else above.
    private func neighbour(after targets: [StoredMessage]) -> Int64? {
        let ids = Set(targets.compactMap(\.id))
        let indices = messages.indices.filter { messages[$0].id.map(ids.contains) ?? false }
        guard let last = indices.max(), let first = indices.min() else { return nil }
        if let below = messages[(last + 1)...].first(where: { !($0.id.map(ids.contains) ?? false) }) { return below.id }
        return first > 0 ? messages[first - 1].id : nil
    }

    static func label(for action: MailAction, count: Int = 1) -> String {
        let n = count == 1 ? "" : " \(count) messages"
        return switch action {
        case .archive: "Archived\(n)"
        case .trash: "Moved\(n) to Trash"
        case .deletePermanently: count == 1 ? "Deleted permanently" : "Deleted \(count) messages permanently"
        case .markRead(true): "Marked\(n) as read"
        case .markRead(false): "Marked\(n) as unread"
        case .flag(true): "Flagged\(n)"
        case .flag(false): "Unflagged\(n)"
        }
    }

    // MARK: Compose and send

    struct DraftSummary: Identifiable, Equatable {
        let id: Int64
        let subject: String
        let note: String?
    }
    private(set) var drafts: [DraftSummary] = []
    /// Set to ask the UI to open a compose window for this draft (after Undo Send, failures).
    var draftToOpen: Int64?
    var canSend: Bool { account?.smtp != nil }

    /// Creates a draft for a new message, or a reply/forward of the selected message, and
    /// returns its ID for the compose window.
    func startCompose(_ kind: ComposeFactory.Kind?) async -> Int64? {
        guard let syncer, let account else { return nil }
        do {
            var message = ComposeFactory.new(from: account.address)
            if let kind {
                guard let selected = selectedMessage else { return nil }
                let original = try await syncer.body(mailbox: selected.mailbox, uid: selected.uid)
                message = try ComposeFactory.make(kind, original: original.raw, me: account.address)
            }
            let id = try await syncer.saveDraft(message)
            reloadDrafts()
            return id
        } catch {
            report(error)
            return nil
        }
    }

    func loadDraft(_ id: Int64) async -> (message: OutgoingMessage, note: String?)? {
        guard let syncer else { return nil }
        return try? await syncer.draft(id: id)
    }

    func saveDraft(_ id: Int64, _ message: OutgoingMessage) async {
        guard let syncer else { return }
        do {
            try await syncer.saveDraft(message, id: id)
            reloadDrafts()
        } catch {
            report(error)
        }
    }

    /// Deletes the draft here and queues removal of its server copy.
    func deleteDraft(_ id: Int64) {
        guard let syncer else { return }
        Task {
            do {
                try await syncer.discardDraft(id: id)
                reloadDrafts()
                scheduleFlush(after: 0)
            } catch {
                report(error)
            }
        }
    }

    /// Puts the draft's current version in the server's Drafts folder (when the server allows
    /// doing that without leaving stale copies behind), so other devices see it.
    func mirrorDraft(_ id: Int64) {
        guard let syncer else { return }
        Task {
            do {
                if try await syncer.mirrorDraft(id: id) { scheduleFlush(after: 0) }
            } catch {
                status = "Draft kept on this Mac; could not save it to the server"
            }
        }
    }

    /// Queues the message (Undo Send window) and closes the draft. Returns false if it was refused.
    func send(draftID: Int64, _ message: OutgoingMessage) async -> Bool {
        guard let syncer else { return false }
        do {
            let ticket = try await syncer.queueSend(message, fromDraft: draftID)
            reloadDrafts()
            undoOffer = UndoOffer(label: "Sending \"\(message.subject.isEmpty ? "(no subject)" : message.subject)\"", target: .send(ticket))
            scheduleSendFlush(after: AccountSyncer.defaultUndoSendDelay + 0.5)
            return true
        } catch {
            report(error)
            return false
        }
    }

    private func undoSend(_ ticket: SendTicket) {
        guard let syncer else { return }
        Task {
            do {
                if let draftID = try await syncer.undoSend(ticket) {
                    reloadDrafts()
                    draftToOpen = draftID
                    status = "Sending cancelled"
                } else {
                    status = "Already sending, can't undo"
                }
            } catch {
                report(error)
            }
        }
    }

    private func scheduleSendFlush(after delay: TimeInterval) {
        guard let syncer else { return }
        Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            do {
                let result = try await syncer.flushSends()
                guard let self else { return }
                if result.sent > 0 { self.status = result.sent == 1 ? "Message sent" : "\(result.sent) messages sent" }
                var problems = result.returnedToDrafts.map { "\"\($0.subject)\" is back in Drafts. \($0.note)" }
                problems += result.sentCopyFailures
                if !problems.isEmpty { self.lastError = problems.joined(separator: "\n\n") }
                if result.retrying > 0 { self.scheduleSendFlush(after: 30) }
                self.reloadDrafts()
            } catch {
                self?.report(error)
            }
        }
    }

    private func reloadDrafts() {
        guard let store, let account else { drafts = []; return }
        drafts = ((try? store.drafts(accountID: account.id)) ?? []).compactMap { record in
            guard let id = record.id else { return nil }
            let subject = (try? OutgoingMessage.decoded(record.payload).subject) ?? ""
            return DraftSummary(id: id, subject: subject.isEmpty ? "(no subject)" : subject, note: record.note)
        }
    }

    func dismissError() { lastError = nil }

    /// Debug builds echo state changes and errors to stderr (never credentials), so a run from
    /// the terminal shows why the app is where it is. Release builds stay silent.
    private func debugLog(_ message: @autoclosure () -> String) {
        #if DEBUG
        FileHandle.standardError.write(Data("[spider-mail] \(message())\n".utf8))
        #endif
    }

    private func report(_ error: Error) {
        debugLog("error: \(error)")
        lastError = String(describing: error)
        status = "Error"
    }
}

#if DEBUG
/// Development shortcut: launch with SPIDER_DEV_IMAP_HOST/PORT/SECURITY/USER/PASS set to add
/// that account without the sign-in sheet (e.g. the local GreenMail server). Debug builds only.
struct DevAccount {
    var config: AccountConfig
    var password: String

    static func fromEnvironment() -> DevAccount? {
        let env = ProcessInfo.processInfo.environment
        guard let host = env["SPIDER_DEV_IMAP_HOST"], let user = env["SPIDER_DEV_IMAP_USER"],
              let password = env["SPIDER_DEV_IMAP_PASS"] else { return nil }
        let security: TransportSecurity = env["SPIDER_DEV_IMAP_SECURITY"] == "plain" ? .plainText : .implicitTLS
        let port = Int(env["SPIDER_DEV_IMAP_PORT"] ?? "") ?? (security == .plainText ? 143 : 993)
        let smtp = env["SPIDER_DEV_SMTP_PORT"].flatMap(Int.init).map {
            ServerEndpoint(host: env["SPIDER_DEV_SMTP_HOST"] ?? host, port: $0, security: security)
        }
        return DevAccount(
            config: AccountConfig(email: user, displayName: user, imap: .init(host: host, port: port, security: security),
                                  smtp: smtp, username: user),
            password: password
        )
    }
}
#endif
