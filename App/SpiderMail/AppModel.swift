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
    var selectedMessageID: Int64? {
        didSet { guard selectedMessageID != oldValue else { return }; messageChanged() }
    }
    var selectedMessage: StoredMessage? { messages.first { $0.id == selectedMessageID } }

    private var store: MailStore?
    private var session: SwiftMailIMAPSession?
    private var syncer: AccountSyncer?
    private var pushTask: Task<Void, Never>?
    private var inboxTask: Task<Void, Never>?
    private var inboxName: String?
    private var bodyTask: Task<Void, Never>?

    // MARK: Startup and accounts

    func start() async {
        #if DEBUG
        if let dev = DevAccount.fromEnvironment(), AccountRegistry.load().first != dev.config {
            try? await addAccount(dev.config, password: dev.password)
            return
        }
        #endif
        guard let config = AccountRegistry.load().first else {
            showAddAccount = true
            return
        }
        do {
            guard let pw = try Keychain.read(service: AccountConfig.passwordService, account: config.passwordKeychainAccount),
                  let password = String(data: pw, encoding: .utf8)
            else {
                showAddAccount = true
                return
            }
            try await connect(config, password: password)
        } catch {
            report(error)
        }
    }

    /// Verifies the login first; only then stores the password and settings.
    func addAccount(_ config: AccountConfig, password: String) async throws {
        status = "Signing in to \(config.imap.host)..."
        let probe = try await SwiftMailIMAPSession.connect(endpoint: config.imap, username: config.username, password: password)
        await probe.disconnect()
        try Keychain.write(Data(password.utf8), service: AccountConfig.passwordService, account: config.passwordKeychainAccount)
        try AccountRegistry.save([config])
        showAddAccount = false
        try await connect(config, password: password)
    }

    private func connect(_ config: AccountConfig, password: String) async throws {
        account = config
        let store = try openStore()
        self.store = store
        status = "Connecting..."
        let session = try await SwiftMailIMAPSession.connect(endpoint: config.imap, username: config.username, password: password)
        self.session = session
        let smtp = config.smtp.map { SwiftMailSMTPTransport(endpoint: $0, username: config.username, password: password) }
        let syncer = AccountSyncer(accountID: config.id, store: store, session: session,
                                   smtp: smtp, saveSentCopy: !config.serverSavesSentCopy)
        self.syncer = syncer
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

    private func reloadMessages() {
        guard let store, let account, let folder = selectedFolder else { messages = []; return }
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
        guard let syncer, let folder = selectedFolder, let message = selectedMessage else { return }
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
        body = rendered
    }

    // MARK: Actions

    struct UndoOffer: Identifiable, Equatable {
        enum Target: Equatable { case change(UndoTicket), send(SendTicket) }
        let id = UUID()
        let label: String
        let target: Target
    }
    private(set) var undoOffer: UndoOffer?

    func archive() { perform(.archive) }
    func trash() { perform(.trash) }
    func toggleRead() { if let m = selectedMessage { perform(.markRead(!m.seen)) } }
    func toggleFlag() { if let m = selectedMessage { perform(.flag(!m.flagged)) } }

    func perform(_ action: MailAction) {
        guard let syncer, let folder = selectedFolder, let message = selectedMessage else { return }
        let isMove = action == .archive || action == .trash
        let next = isMove ? neighbour(of: message) : nil
        Task {
            do {
                let ticket = try await syncer.perform(action, mailbox: folder, uids: [message.uid])
                if isMove { selectedMessageID = next }
                reloadMessages()
                undoOffer = UndoOffer(label: Self.label(for: action), target: .change(ticket))
                // Moves wait out the undo window before they are sent; flags go now.
                scheduleFlush(after: isMove ? AccountSyncer.defaultUndoWindow + 0.5 : 0)
            } catch {
                report(error)
            }
        }
    }

    func undo() {
        guard let offer = undoOffer, let syncer else { return }
        undoOffer = nil
        guard case .change(let ticket) = offer.target else {
            if case .send(let sendTicket) = offer.target { undoSend(sendTicket) }
            return
        }
        Task {
            do {
                guard try await syncer.undo(ticket) else {
                    status = "Already sent to the server, can't undo"
                    return
                }
                reloadMessages()
                if ticket.kind.isMove, ticket.mailbox == selectedFolder {
                    selectedMessageID = messages.first { $0.uid == ticket.uids.first }?.id
                } else {
                    scheduleFlush(after: 0)  // the reversing flag change
                }
                status = "Undone: \(offer.label.lowercased())"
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

    private func neighbour(of message: StoredMessage) -> Int64? {
        guard let i = messages.firstIndex(where: { $0.id == message.id }) else { return nil }
        if i + 1 < messages.count { return messages[i + 1].id }
        return i > 0 ? messages[i - 1].id : nil
    }

    static func label(for action: MailAction) -> String {
        switch action {
        case .archive: "Archived"
        case .trash: "Moved to Trash"
        case .markRead(true): "Marked as read"
        case .markRead(false): "Marked as unread"
        case .flag(true): "Flagged"
        case .flag(false): "Unflagged"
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
                guard let selected = selectedMessage, let folder = selectedFolder else { return nil }
                let original = try await syncer.body(mailbox: folder, uid: selected.uid)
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

    func deleteDraft(_ id: Int64) {
        try? store?.deleteDraft(id: id)
        reloadDrafts()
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

    private func report(_ error: Error) {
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
