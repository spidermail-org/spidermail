import AppKit
import Foundation
import Observation
import SpiderAI
import SpiderPrivacy
import SpiderStore
import SpiderNet
import SpiderSync

/// A place in the sidebar: every account's inbox merged, or one folder of one account.
enum FolderRef: Hashable {
    case allInboxes
    /// Flagged messages in any folder of any account.
    case flagged
    /// Conversations waiting on you (a person asked, you have not answered).
    case toReply
    /// Conversations where you wrote last and nobody has answered for a few days.
    case waiting
    case folder(account: String, name: String)

    var accountID: String? { if case .folder(let a, _) = self { a } else { nil } }
    var name: String? { if case .folder(_, let n) = self { n } else { nil } }
}

/// One connected account: its IMAP session, sync engine, folders and inbox push watch.
@MainActor
final class AccountRuntime {
    let config: AccountConfig
    let session: SwiftMailIMAPSession
    let syncer: AccountSyncer
    var folders: [StoredFolder] = []
    var inboxName: String? { folders.first { $0.role == "inbox" }?.name }
    var inboxTask: Task<Void, Never>?
    var inboxCheckTask: Task<Void, Never>?
    /// Polls folders that are not watched with IDLE (Sent), so replies join conversations.
    var backgroundTask: Task<Void, Never>?
    /// Brings snoozed mail back when it is due (checked every minute while the app runs).
    var snoozeTask: Task<Void, Never>?

    func stop() {
        inboxTask?.cancel()
        inboxCheckTask?.cancel()
        backgroundTask?.cancel()
        snoozeTask?.cancel()
    }

    init(config: AccountConfig, session: SwiftMailIMAPSession, syncer: AccountSyncer) {
        self.config = config
        self.session = session
        self.syncer = syncer
    }

    func role(of folder: String) -> String? { folders.first { $0.name == folder }?.role }
}

/// App state for any number of accounts. The encrypted store (shared, keyed by account) is
/// the only source for what views show; each account's syncer writes to it. User actions go
/// through that account's outbox: applied locally at once, sent in the background, undoable.
@MainActor @Observable
final class AppModel {
    private(set) var accounts: [AccountConfig] = []
    /// The saved accounts were read and there are none: the window shows one "add an account"
    /// card, not an empty list, search and chat with nothing behind them.
    var hasNoAccounts: Bool { accountsLoaded && accounts.isEmpty }
    private var accountsLoaded = false
    private var runtimes: [String: AccountRuntime] = [:]
    private(set) var unread: [FolderRef: Int] = [:]
    private(set) var messages: [StoredMessage] = []
    /// The list is empty because its mail has not been fetched yet (an account still connecting,
    /// a folder never synced), not because there is none: the list shows a spinner, not "No Messages".
    var listLoading: Bool {
        guard messages.isEmpty, !isSearching, !accounts.isEmpty else { return false }
        return selectedFolder == nil ? runtimes.isEmpty : folderAwaitingFirstSync
    }
    private var folderAwaitingFirstSync = false
    private func awaitingFirstSync(_ ref: FolderRef?) -> Bool {
        func never(_ account: String, _ name: String) -> Bool {
            ((try? store?.folder(accountID: account, name: name))??.lastSyncedAt) == nil
        }
        switch ref {
        case .folder(let account, let name): return runtimes[account] == nil || never(account, name)
        case .allInboxes: return inboxFolders.isEmpty || inboxFolders.contains { never($0.accountID, $0.mailbox) }
        default: return false
        }
    }
    private(set) var body: StoredBody?
    /// Conversation totals for list rows, keyed by the row (its newest message's id). Empty for
    /// lists that are not grouped (search, Flagged).
    private(set) var conversationInfo: [Int64: Conversation] = [:]
    /// The open conversation, oldest first, across folders (your replies in Sent included),
    /// and the bodies downloaded so far.
    private(set) var conversation: [StoredMessage] = []
    private(set) var conversationBodies: [Int64: StoredBody] = [:]
    private(set) var inlineImages: [String: InlineImage] = [:]
    /// Attachments of the messages on screen, by message row ID (decoded from the stored source).
    private(set) var attachments: [Int64: [MailAttachment]] = [:]
    /// Remote images of the message in the reader.
    enum ImageState: Equatable {
        case blocked
        case loadedOnce
        /// Loaded on its own: the sender is on the allow list and the provider authenticated it.
        case loadedForSender
        /// The sender is on the allow list, but this message is not authenticated as theirs.
        case senderNotVerified
        /// Loaded on its own: "verified senders" is on in Settings and the provider authenticated it.
        case loadedVerified
    }
    private(set) var imageState: ImageState = .blocked

    /// Settings > Privacy: load remote images on their own for mail the receiving provider
    /// authenticated. Off unless the user turns it on.
    // MARK: Sender logos (off by default)

    static let brandLogosKey = "showBrandLogos"
    /// Verified senders' brand logos in place of initials. See `BrandLogoFetcher` for what it
    /// connects to; nothing is asked while this is off.
    var showBrandLogos = UserDefaults.standard.bool(forKey: AppModel.brandLogosKey) {
        didSet {
            UserDefaults.standard.set(showBrandLogos, forKey: Self.brandLogosKey)
            if showBrandLogos {
                refreshLogos()
            } else {
                logoTask?.cancel(); logoTask = nil
                logos = [:]; logoDomainsChecked = []; logosLoaded = false
                try? store?.deleteSenderLogos()
            }
        }
    }
    /// Sender domain -> its logo. Negative answers are only in `logoDomainsChecked`.
    private(set) var logos: [String: NSImage] = [:]
    private var logoDomainsChecked: Set<String> = []
    private var logosLoaded = false
    private var logoTask: Task<Void, Never>?
    /// Lookups per launch: a mailbox full of new senders must not turn into a burst of requests.
    private var logoLookupsLeft = 60
    static let logoRecheckAfter: TimeInterval = 30 * 24 * 3600

    static func senderDomain(_ address: String) -> String? {
        let parts = address.lowercased().split(separator: "@")
        guard parts.count == 2, parts[1].contains(".") else { return nil }
        return String(parts[1])
    }

    /// The logo for a message's avatar: only with the setting on, and only when this very
    /// message passed the sender check (a forged From line gets initials).
    func logo(for message: StoredMessage) -> NSImage? {
        guard showBrandLogos, message.senderVerified == true, let domain = Self.senderDomain(message.fromAddress) else { return nil }
        return logos[domain]
    }

    /// Fills in logos for the mail on screen: marks which downloaded messages are verified
    /// (store only), then looks up domains not asked about in the last 30 days, a few at a time.
    private func refreshLogos() {
        guard showBrandLogos, logoTask == nil, let store, let ledger else { return }
        let listed = Array(messages.prefix(150))
        logoTask = Task { [weak self] in
            defer { self?.logoTask = nil }
            guard let self else { return }
            if !self.logosLoaded {
                let saved = (try? store.senderLogos(checkedSince: Date().addingTimeInterval(-Self.logoRecheckAfter))) ?? []
                self.logoDomainsChecked = Set(saved.map(\.domain))
                for row in saved { if let png = row.png, let image = NSImage(data: png) { self.logos[row.domain] = image } }
                self.logosLoaded = true
            }
            // Mail downloaded before this existed: read the stored source once, off the main thread.
            let unknown = listed.filter { $0.senderVerified == nil }.compactMap { m in m.id.map { ($0, m.fromAddress) } }
            let marked = await Task.detached(priority: .utility) { () -> Int in
                var n = 0
                for (id, from) in unknown {
                    guard let raw = try? store.body(messageRowID: id)?.raw else { continue }
                    try? store.setSenderVerified(messageRowID: id, SenderVerification.isAuthenticated(rawMessage: raw, fromAddress: from))
                    n += 1
                }
                return n
            }.value
            let current = marked > 0 ? ((try? store.messages(rowIDs: listed.compactMap(\.id))) ?? listed) : listed
            let wanted = Set(current.filter { $0.senderVerified == true }.compactMap { Self.senderDomain($0.fromAddress) })
                .subtracting(self.logoDomainsChecked)
            let fetcher = BrandLogoFetcher(ledger: ledger)
            var found = 0
            for domain in wanted.sorted() {
                guard !Task.isCancelled, self.showBrandLogos, self.logoLookupsLeft > 0 else { break }
                self.logoLookupsLeft -= 1
                let png = await fetcher.logoSVG(for: domain).flatMap(Self.png(fromSVG:))
                guard !Task.isCancelled, self.showBrandLogos else { break }
                try? store.saveSenderLogo(SenderLogo(domain: domain, png: png))
                self.logoDomainsChecked.insert(domain)
                if let png, let image = NSImage(data: png) { self.logos[domain] = image; found += 1 }
            }
            self.debugLog("logos: \(marked) message(s) checked, \(wanted.count) domain(s) asked, \(found) logo(s)")
            if marked > 0 { self.reloadMessages(refreshLogos: false) }
        }
    }

    /// The SVG drawn once into a small PNG; only the PNG is kept and shown. `MarkCertificate`
    /// already refused drawings with scripts or outside references.
    static func png(fromSVG svg: Data) -> Data? {
        guard let image = NSImage(data: svg), image.size.width > 0, image.size.height > 0 else { return nil }
        let side = 128
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    static let loadVerifiedImagesKey = "loadVerifiedImages"
    var loadVerifiedImages = UserDefaults.standard.bool(forKey: AppModel.loadVerifiedImagesKey) {
        didSet { UserDefaults.standard.set(loadVerifiedImages, forKey: Self.loadVerifiedImagesKey) }
    }

    /// The file Quick Look is showing (set by `quickLook`, cleared when the panel closes).
    var previewURL: URL? {
        // The decrypted copy goes away with the preview, not at quit.
        didSet { if let old = oldValue, old != previewURL { AttachmentFiles.remove(old) } }
    }
    private(set) var status = ""
    private(set) var lastError: String?
    var showAddAccount = false
    /// First launch: the welcome steps cover the main window until the first account is added.
    var showOnboarding = false
    /// The provider picked there; the add-account sheet words itself for it. Nil = no choice made.
    var addAccountProvider: MailProvider?
    static let onboardedKey = "onboardingDone"

    /// Trial, licensed, or expired (`Licensing`). Expired: accounts are not connected and the
    /// window shows the trial-ended screen; stored mail is left alone.
    private(set) var license: License.State = .notRequired

    /// Checks and saves a pasted key. When it unlocks an expired trial, start-up continues.
    func useLicense(_ key: String) async -> Bool {
        guard await Licensing.save(key: key) else { return false }
        let wasExpired = license == .expired
        license = await Licensing.currentState()
        if wasExpired, license != .expired { await start() }
        return true
    }

    func finishOnboarding() {
        UserDefaults.standard.set(true, forKey: Self.onboardedKey)
        showOnboarding = false
    }
    /// Set by the sidebar to ask for confirmation before removing an account.
    var accountToRemove: AccountConfig?

    var selectedFolder: FolderRef? {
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
    /// Accounts whose interrupted sends were handed back as drafts in this launch.
    private var recoveredSends: Set<String> = []
    private var pushTask: Task<Void, Never>?
    private var bodyTask: Task<Void, Never>?

    func folders(of accountID: String) -> [StoredFolder] { runtimes[accountID]?.folders ?? [] }
    func isConnected(_ accountID: String) -> Bool { runtimes[accountID] != nil }
    private func syncer(_ accountID: String) -> AccountSyncer? { runtimes[accountID]?.syncer }
    private func config(_ accountID: String) -> AccountConfig? { accounts.first { $0.id == accountID } }

    // MARK: Startup and accounts

    private var started = false

    /// Runs once per launch (the app delegate calls it). Accounts connect in parallel; one that
    /// fails (offline server, expired sign-in) does not hold up the others.
    func start() async {
        guard !started else { return }
        started = true
        do {
            try await prepareStore()
        } catch {
            report(error)
            return
        }
        license = await Licensing.currentState()
        if license == .expired {
            debugLog("start: trial ended, not connecting")
            started = false  // a key entered later runs start-up again
            return
        }
        #if DEBUG
        // Does the logo lookup work inside the sandbox? SPIDER_DEV_LOGO_CHECK=<domain> asks for one
        // domain's logo at launch and prints what came back (no setting changed, nothing stored).
        if let domain = ProcessInfo.processInfo.environment["SPIDER_DEV_LOGO_CHECK"] {
            let svg = await BrandLogoFetcher(ledger: nil).logoSVG(for: domain)
            debugLog("logo check \(domain): svg \(svg?.count ?? 0) B, png \(svg.flatMap(Self.png(fromSVG:))?.count ?? 0) B")
        }
        for dev in DevAccount.allFromEnvironment() where AccountRegistry.load().first(where: { $0.id == dev.config.id }) != dev.config {
            try? await addAccount(dev.config, password: dev.password)
        }
        #endif
        accounts = AccountRegistry.load()
        accountsLoaded = true
        guard !accounts.isEmpty else {
            debugLog("start: no saved accounts, showing sign-in")
            // The welcome steps once; after that (all accounts removed) just the sign-in sheet.
            if UserDefaults.standard.bool(forKey: Self.onboardedKey) || headless { showAddAccount = true } else { showOnboarding = true }
            return
        }
        #if DEBUG
        if ProcessInfo.processInfo.environment["SPIDER_DEV_ONBOARDING"] != nil { showOnboarding = true }
        #endif
        let tasks = accounts.filter { runtimes[$0.id] == nil }.map(startConnecting)
        for task in tasks { await task.value }
        reloadDrafts()
    }

    /// One connect loop per account at a time; a new one (after wake) replaces a waiting one.
    private var connectTasks: [String: Task<Void, Never>] = [:]

    @discardableResult
    private func startConnecting(_ config: AccountConfig) -> Task<Void, Never> {
        connectTasks[config.id]?.cancel()
        let task = Task { await self.connectSaved(config) }
        connectTasks[config.id] = task
        return task
    }

    private var catchUpTask: Task<Void, Never>?

    /// After sleep or a network change, every connection may be dead without the app knowing
    /// (the server or a NAT forgot it). Waiting for timeouts can take many minutes, so each account
    /// is reconnected from scratch: a fresh session, IDLE watches restarted, and a sync that
    /// catches up on what arrived meanwhile. Repeated triggers within `delay` collapse into one.
    func catchUp(reason: String, after delay: Duration) {
        catchUpTask?.cancel()
        catchUpTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, self.store != nil else { return }
            self.debugLog("catch up (\(reason)): reconnecting \(self.accounts.count) account(s)")
            for config in self.accounts {
                if let old = self.runtimes.removeValue(forKey: config.id) {
                    old.stop()
                    if self.selectedFolder?.accountID == config.id { self.pushTask?.cancel() }
                    Task.detached { await old.session.disconnect() }  // may hang on a dead socket; never wait for it
                }
                self.startConnecting(config)
            }
        }
    }

    /// Connects a saved account, retrying with backoff when the failure looks temporary
    /// (timeouts, network, throttling). A rejected password or token is not retried: retrying
    /// would only lock the account; the user has to sign in again.
    private func connectSaved(_ config: AccountConfig) async {
        let delays: [Duration] = [.seconds(30), .seconds(60), .seconds(120), .seconds(300)]
        var attempt = 0
        while !Task.isCancelled, accounts.contains(where: { $0.id == config.id }), runtimes[config.id] == nil {
            do {
                guard let credential = try await storedCredential(for: config) else {
                    debugLog("start: no stored credential for \(config.email)")
                    lastError = "\(config.email): sign in again (no saved password or token)."
                    return
                }
                debugLog("connecting \(config.email) at \(config.imap.host):\(config.imap.port) (attempt \(attempt + 1))")
                try await connect(config, credential: credential)
                if attempt > 0 { status = "\(config.email) connected" }
                return
            } catch is CancellationError {
                return  // superseded by a newer attempt, or the account was removed
            } catch {
                if Self.isAuthenticationFailure(error) {
                    report(error, account: config.email)
                    lastError = "\(config.email): the server rejected the saved password or sign-in. Remove the account and add it again with a new app password."
                    return
                }
                let delay = attempt < delays.count ? delays[attempt] : .seconds(600)
                debugLog("connect \(config.email) failed (\(error)); retrying in \(delay)")
                status = "\(config.email): could not connect, retrying"
                attempt += 1
                try? await Task.sleep(for: delay)
            }
        }
    }

    static func isAuthenticationFailure(_ error: Error) -> Bool {
        let text = "\(error)".lowercased()
        return ["authenticationfailed", "invalid credentials", "invalid login", "authentication failed", "invalid_grant", "signed out"]
            .contains { text.contains($0) }
    }

    /// The password, or OAuth tokens wrapped in a provider that refreshes them and writes each
    /// rotated refresh token back to the Keychain.
    private func storedCredential(for config: AccountConfig) async throws -> MailCredential? {
        if config.usesOAuth {
            guard let data = try await Keychain.readAsync(service: AccountConfig.oauthTokensService, account: config.passwordKeychainAccount),
                  let tokens = try? JSONDecoder().decode(OAuthTokens.self, from: data),
                  let provider = ProviderPresets.oauthProvider(for: config.auth)
            else { return nil }
            return .oauth(tokenProvider(tokens, provider: provider, keychainAccount: config.passwordKeychainAccount))
        }
        guard let pw = try await Keychain.readAsync(service: AccountConfig.passwordService, account: config.passwordKeychainAccount),
              let password = String(data: pw, encoding: .utf8)
        else { return nil }
        return .password(password)
    }

    private func tokenProvider(_ tokens: OAuthTokens, provider: OAuthProvider, keychainAccount: String) -> AccessTokenProvider {
        AccessTokenProvider(
            tokens: tokens,
            client: OAuthClient(provider: provider, ledger: ledger),
            onRefresh: { fresh in
                if let data = try? JSONEncoder().encode(fresh) {
                    try? Keychain.write(data, service: AccountConfig.oauthTokensService, account: keychainAccount)
                }
            })
    }

    /// Verifies the login first; only then stores the password and settings.
    func addAccount(_ config: AccountConfig, password: String) async throws {
        try await prepareStore()
        status = "Signing in to \(config.imap.host)..."
        let probe = try await SwiftMailIMAPSession.connect(endpoint: config.imap, username: config.username, password: password,
                                                                 ledger: ledger, accountID: config.id)
        await probe.disconnect()
        try await Keychain.writeAsync(Data(password.utf8), service: AccountConfig.passwordService, account: config.passwordKeychainAccount)
        try register(config)
        try await connect(config, credential: .password(password))
    }

    // MARK: Updates (only when asked)

    /// What "Check for Updates" found, for the dialog.
    struct UpdateNotice: Equatable {
        var title: String
        var message: String
        /// The site's download page, when a newer version exists.
        var downloadPage: URL?
    }
    var updateNotice: UpdateNotice?
    private(set) var checkingForUpdates = false

    /// The site's host from the build (SPIDER_SITE_HOST). nil = this build cannot check.
    static var siteHost: String? {
        let v = (Bundle.main.object(forInfoDictionaryKey: "SpiderSiteHost") as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        return v.isEmpty || v.hasPrefix("$(") ? nil : v
    }
    var canCheckForUpdates: Bool { Self.siteHost != nil && !checkingForUpdates }

    /// One request to the site's list of published versions, because the user chose the menu item.
    /// Never called at launch or on a timer. Nothing is downloaded: the dialog offers the download page.
    func checkForUpdates() {
        guard let host = Self.siteHost, !checkingForUpdates else { return }
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        checkingForUpdates = true
        Task {
            defer { checkingForUpdates = false }
            do {
                try await prepareStore()  // the ledger lives in the store
                let checker = UpdateChecker(host: host, ledger: ledger)
                switch try await checker.check(currentVersion: current) {
                case .upToDate:
                    updateNotice = UpdateNotice(title: "Spider Mail is up to date", message: "Version \(current) is the newest published version.")
                case .available(let release):
                    updateNotice = UpdateNotice(
                        title: "Spider Mail \(release.version) is available",
                        message: "You have \(current). The download page opens in your browser; Spider Mail does not download or install anything itself."
                            + (release.minimumSystem.isEmpty ? "" : "\nNeeds macOS \(release.minimumSystem) or later."),
                        downloadPage: checker.downloadPage)
                }
            } catch {
                updateNotice = UpdateNotice(title: "Could not check for updates", message: (error as? UpdateChecker.Failed)?.description ?? error.localizedDescription)
            }
        }
    }

    func openDownloadPage() {
        if let url = updateNotice?.downloadPage { BrowserHandoff.open(url, reason: "Spider Mail download page") }
        updateNotice = nil
    }

    var microsoftSignInAvailable: Bool { ProviderPresets.microsoftClientID != nil }
    var googleSignInAvailable: Bool { ProviderPresets.google != nil }

    /// Microsoft sign-in: system browser + local redirect receiver + PKCE, then XOAUTH2 for IMAP
    /// and SMTP. The login is verified before anything is saved.
    func signInWithMicrosoft(email: String) async throws {
        guard let clientID = ProviderPresets.microsoftClientID else {
            throw OAuthError("Microsoft sign-in is not set up in this build (no app registration ID).")
        }
        let servers = ProviderPresets.microsoft(for: email)
        try await signIn(with: .microsoft(clientID: clientID), kind: .microsoft, email: email, imap: servers.imap, smtp: servers.smtp)
    }

    /// Google sign-in for Gmail and Google Workspace: the same flow, with Google's endpoints.
    func signInWithGoogle(email: String) async throws {
        guard let provider = ProviderPresets.google else {
            throw OAuthError("Google sign-in is not set up in this build (no Google client ID).")
        }
        // Workspace addresses on their own domain use Gmail's servers too.
        try await signIn(with: provider, kind: .google, email: email,
                         imap: ServerEndpoint(host: "imap.gmail.com", port: 993, security: .implicitTLS),
                         smtp: ServerEndpoint(host: "smtp.gmail.com", port: 465, security: .implicitTLS))
    }

    private func signIn(with provider: OAuthProvider, kind: AccountConfig.AuthKind, email: String,
                        imap: ServerEndpoint, smtp: ServerEndpoint) async throws {
        try await prepareStore()
        let pkce = PKCE()
        let state = PKCE.randomVerifier()
        let receiver = try LoopbackReceiver(expectedState: state)
        defer { receiver.stop() }
        let redirect = provider.loopbackRedirect(receiver.port)
        status = "Waiting for \(provider.name) sign-in in your browser..."
        BrowserHandoff.open(provider.authorizationURL(redirectURI: redirect, state: state,
                                                      codeChallenge: pkce.challenge, loginHint: email),
                            reason: "\(provider.name) sign-in page")
        let code = try await receiver.waitForCode()
        status = "Finishing sign-in..."
        let tokens = try await OAuthClient(provider: provider, ledger: ledger)
            .exchange(code: code, verifier: pkce.verifier, redirectURI: redirect)

        let config = AccountConfig(email: email, displayName: email, imap: imap, smtp: smtp, username: email, auth: kind)
        let tokenSource = tokenProvider(tokens, provider: provider, keychainAccount: config.passwordKeychainAccount)
        let probe = try await SwiftMailIMAPSession.connect(endpoint: config.imap, username: email, credential: .oauth(tokenSource),
                                                                 ledger: ledger, accountID: config.id)
        await probe.disconnect()
        try await Keychain.writeAsync(try JSONEncoder().encode(tokens), service: AccountConfig.oauthTokensService, account: config.passwordKeychainAccount)
        try register(config)
        try await connect(config, credential: .oauth(tokenSource))
    }

    /// Adds or replaces (same address) an account in the saved list.
    private func register(_ config: AccountConfig) throws {
        var saved = AccountRegistry.load().filter { $0.id != config.id }
        saved.append(config)
        try AccountRegistry.save(saved)
        accounts = saved
        showAddAccount = false
    }

    /// Opens the shared encrypted store and the network ledger (once).
    private func prepareStore() async throws {
        guard store == nil else { return }
        let key: Data
        if let existing = try await Keychain.readAsync(service: AccountConfig.storeKeyService, account: "default") {
            key = existing
        } else {
            key = .randomStoreKey()
            try await Keychain.writeAsync(key, service: AccountConfig.storeKeyService, account: "default")
        }
        guard store == nil else { return }  // another caller finished first while we waited
        let store = try MailStore(path: AppPaths.storeFile.path, key: key)
        self.store = store
        let ledger = NetworkLedger(store: store)
        self.ledger = ledger
        BrowserHandoff.ledger = ledger
        watchExternalChanges()
        reloadTemplates()
    }

    // MARK: Changes made by the MCP server (another process)

    private var externalWatch: Task<Void, Never>?
    /// What agents did through the MCP server, newest first (for the Agent Activity window).
    private(set) var agentActions: [AgentAction] = []

    func reloadAgentActions() { agentActions = (try? store?.agentActions()) ?? [] }
    func clearAgentActions() { try? store?.clearAgentActions(); reloadAgentActions() }

    /// The MCP server process reads the store and queues changes, but has no connection to the
    /// mail server. SQLite's data version tells us when another process wrote something; then we
    /// download the bodies it asked for, send what it queued and refresh what is on screen.
    private func watchExternalChanges() {
        guard externalWatch == nil, let store else { return }
        reloadAgentActions()
        externalWatch = Task { [weak self] in
            var seen = (try? store.dataVersion()) ?? 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, let version = try? store.dataVersion(), version != seen else { continue }
                seen = version
                await self.handleExternalChange()
            }
        }
    }

    private func handleExternalChange() async {
        guard let store else { return }
        for rowID in (try? store.pendingBodyRequests()) ?? [] {
            if let message = try? store.messages(rowIDs: [rowID]).first, let syncer = syncer(message.accountID) {
                _ = try? await syncer.body(mailbox: message.mailbox, uid: message.uid)
            }
            try? store.clearBodyRequest(messageRowID: rowID)
        }
        for account in accounts where runtimes[account.id] != nil {
            scheduleFlush(account.id, after: 0)                                        // flags: at once
            scheduleFlush(account.id, after: AccountSyncer.defaultUndoWindow + 0.5)    // agent moves use the default window
        }
        reloadMessages()
        reloadDrafts()
        reloadAgentActions()
        debugLog("external change: \(agentActions.first.map { "\($0.client) \($0.tool)" } ?? "none logged")")
    }

    private func connect(_ config: AccountConfig, credential: MailCredential) async throws {
        try await prepareStore()
        guard let store, let ledger else { return }
        if let old = runtimes.removeValue(forKey: config.id) {  // re-adding an account: replace its connection
            old.stop()
            Task.detached { await old.session.disconnect() }  // not awaited: a dead socket can hang
        }
        status = "Connecting \(config.email)..."
        let session = try await SwiftMailIMAPSession.connect(endpoint: config.imap, username: config.username, credential: credential,
                                                             ledger: ledger, accountID: config.id)
        // Everything below runs after a wait, during which the account may have been removed, this
        // attempt cancelled (a catch-up started a newer one) or another attempt finished first.
        // Registering then would leave two live connections for one account, one of them unowned.
        func stillWanted() -> Bool {
            !Task.isCancelled && accounts.contains { $0.id == config.id } && runtimes[config.id] == nil
        }
        guard stillWanted() else {
            Task.detached { await session.disconnect() }
            throw CancellationError()
        }
        let smtp = config.smtp.map {
            SwiftMailSMTPTransport(endpoint: $0, username: config.username, credential: credential, ledger: ledger, accountID: config.id)
        }
        let syncer = AccountSyncer(accountID: config.id, store: store, session: session,
                                   smtp: smtp, saveSentCopy: !config.serverSavesSentCopy)
        let runtime = AccountRuntime(config: config, session: session, syncer: syncer)
        debugLog("connected \(config.email); loading folders")
        do {
            try await syncer.syncFolderList()
        } catch {
            Task.detached { await session.disconnect() }
            throw error
        }
        guard stillWanted() else {
            Task.detached { await session.disconnect() }
            throw CancellationError()
        }
        // Registered only once its folders are known: actions look up Archive/Trash from them,
        // and the retry loop runs while an account has no runtime.
        runtimes[config.id] = runtime
        reloadFolders(of: config.id)
        debugLog("folders for \(config.email): \(runtime.folders.count), roles: " + runtime.folders.compactMap { f in f.role.map { "\($0)=\(f.name)" } }.joined(separator: ", "))
        startInboxWatch(runtime)
        startBackgroundSync(runtime)
        startSnoozeWaker(runtime)
        startInboxCheck(runtime)
        if selectedFolder?.accountID == config.id { startFolderWatch() }  // after a reconnect
        if selectedFolder == nil {
            selectedFolder = accounts.count > 1 ? .allInboxes : runtime.inboxName.map { .folder(account: config.id, name: $0) }
        } else if selectedFolder == .allInboxes {
            reloadMessages()
        }
        scheduleFlush(config.id, after: 0)  // send anything left queued from a previous run
        // A send interrupted by a crash may have gone out: never resend it, hand it back. Once per
        // launch only: on a later reconnect, a row marked "sending" is a send in flight right now.
        if recoveredSends.insert(config.id).inserted {
            let interrupted = try await syncer.recoverInterruptedSends()
            if !interrupted.isEmpty {
                lastError = interrupted.map { "\"\($0.subject)\": \($0.note)" }.joined(separator: "\n\n")
            }
        }
        reloadDrafts()
        scheduleSendFlush(config.id, after: 0)
        status = ""
    }

    /// Stops syncing an account and deletes everything stored for it on this Mac: mail, drafts,
    /// queued changes, ledger entries and its Keychain items. Nothing on the server changes.
    func removeAccount(_ config: AccountConfig) async {
        connectTasks.removeValue(forKey: config.id)?.cancel()
        if let runtime = runtimes.removeValue(forKey: config.id) {
            runtime.stop()
            Task.detached { await runtime.session.disconnect() }
        }
        if selectedFolder?.accountID == config.id || (selectedFolder == .allInboxes && accounts.count <= 2) {
            pushTask?.cancel()
            selectedFolder = nil
        }
        ThemeSettings.shared.accountColors[config.id] = nil
        do {
            try store?.deleteAccountData(accountID: config.id)
            await Keychain.deleteAsync(service: AccountConfig.passwordService, account: config.passwordKeychainAccount)
            await Keychain.deleteAsync(service: AccountConfig.oauthTokensService, account: config.passwordKeychainAccount)
            AgentSettings.setHidden(false, account: config.id)  // the setting holds the address; do not keep it
            let remaining = AccountRegistry.load().filter { $0.id != config.id }
            try AccountRegistry.save(remaining)
            accounts = remaining
        } catch {
            report(error)
        }
        unread = unread.filter { $0.key.accountID != config.id }
        reloadDrafts()
        if let first = accounts.first, selectedFolder == nil {
            selectedFolder = accounts.count > 1 ? .allInboxes : folders(of: first.id).first { $0.role == "inbox" }.map { .folder(account: first.id, name: $0.name) }
        }
        // Counts and lists built from the removed account's mail (All inboxes, To Reply, the
        // chat's "Waiting on you") must not outlive it.
        selection = []
        updateAllInboxesUnread()
        reloadMessages()
        if accounts.isEmpty { messages = []; showAddAccount = true }
        status = "Removed \(config.email) from this Mac"
    }

    // MARK: Folders and messages

    private func reloadFolders(of accountID: String) {
        guard let store, let runtime = runtimes[accountID] else { return }
        runtime.folders = ((try? store.folders(accountID: accountID)) ?? [])
            .filter(\.selectable)
            .sorted { Self.folderOrder($0) < Self.folderOrder($1) }
        for folder in runtime.folders {
            unread[.folder(account: accountID, name: folder.name)] = (try? store.unreadCount(accountID: accountID, mailbox: folder.name)) ?? 0
        }
        updateAllInboxesUnread()
    }

    private func updateAllInboxesUnread() {
        unread[.allInboxes] = runtimes.values.compactMap { r in r.inboxName.flatMap { unread[.folder(account: r.config.id, name: $0)] } }.reduce(0, +)
        unread[.flagged] = (try? store?.flaggedCount()) ?? 0  // shown as a count, not "unread"
        unread[.toReply] = (try? store?.toReplyConversations(inFolders: inboxFolders, myAddresses: myAddresses).count) ?? 0
        unread[.waiting] = waitingConversations().count
        updateDockBadge()
    }

    /// Unread messages in one account's inbox (the sidebar's account rows).
    func inboxUnread(_ accountID: String) -> Int {
        runtimes[accountID]?.inboxName.flatMap { unread[.folder(account: accountID, name: $0)] } ?? 0
    }

    func inboxRef(_ accountID: String) -> FolderRef? {
        runtimes[accountID]?.inboxName.map { .folder(account: accountID, name: $0) }
    }

    /// Position of an account, for its colour.
    func accountIndex(_ accountID: String) -> Int { accounts.firstIndex { $0.id == accountID } ?? 0 }
    /// Short name for an account: its display name if set; else its domain ("Northwind") when no
    /// other account shares that domain; else the name before the "@" ("Alice").
    func accountLabel(_ accountID: String) -> String {
        guard let c = config(accountID) else { return accountID }
        if c.displayName != c.email, !c.displayName.isEmpty { return c.displayName }
        let parts = c.email.split(separator: "@")
        let local = String(parts.first ?? "")
        let domain = parts.count > 1 ? String(parts[1].split(separator: ".").first ?? "") : ""
        let shared = accounts.filter { $0.email.split(separator: "@").last == parts.last }.count > 1
        return (domain.isEmpty || shared ? local : domain).capitalized
    }

    // MARK: Corrections

    /// Sends the selected messages' senders to a tab from now on (and re-sorts their mail here).
    func moveSenders(to category: MailCategory) {
        guard let store else { return }
        let senders = Set(selectedMessages.filter { !isMine($0) }.map { $0.fromAddress.lowercased() })
        do {
            for sender in senders { try store.setSenderCategory(sender, category) }
            status = senders.count == 1 ? "Mail from \(senders.first!) goes to \(category.rawValue.capitalized)"
                                        : "\(senders.count) senders go to \(category.rawValue.capitalized)"
            selection = []
            reloadMessages()
        } catch {
            report(error)
        }
    }

    /// Takes the selected conversations out of To Reply until someone writes again.
    func noReplyNeeded() {
        guard let store else { return }
        do {
            for row in selectedMessages {
                guard let thread = row.threadID,
                      let last = try store.threadMessages(accountID: row.accountID, threadID: thread).last, let lastID = last.id
                else { continue }
                try store.dismissReply(accountID: row.accountID, threadID: thread, lastMessageRowID: lastID)
            }
            status = selectedFolder == .waiting ? "Removed from Waiting" : "Removed from To Reply"
            if selectedFolder == .toReply || selectedFolder == .waiting { selection = [] }
            reloadMessages()
            updateAllInboxesUnread()
        } catch {
            report(error)
        }
    }

    // MARK: Quick reply

    /// Sends a reply typed in the reader's reply bar, from `accountID` (default: the account that
    /// received the message). Goes through the normal queue, so Undo Send works.
    func quickReply(_ text: String, from accountID: String? = nil) async -> Bool {
        guard let message = selectedMessage, let account = config(accountID ?? message.accountID),
              let syncer = syncer(account.id), let receiving = self.syncer(message.accountID) else { return false }
        do {
            let original = try await receiving.body(mailbox: message.mailbox, uid: message.uid)
            var reply = try ComposeFactory.make(.reply, original: original.raw, identities: account.identities,
                                                signature: signature(for: account.id))
            reply.text = text + reply.text  // what you typed, your signature, then the quote
            let ticket = try await syncer.queueSend(reply, fromDraft: nil)
            undoOffer = UndoOffer(label: "Sending reply to \(message.fromName.isEmpty ? message.fromAddress : message.fromName)",
                                  target: .send(ticket, accountID: account.id))
            scheduleSendFlush(account.id, after: AccountSyncer.defaultUndoSendDelay + 0.5)
            return true
        } catch {
            report(error)
            return false
        }
    }

    func canSend(from accountID: String) -> Bool { config(accountID)?.smtp != nil }

    static func folderOrder(_ f: StoredFolder) -> (Int, String) {
        let roles = ["inbox", "flagged", "drafts", "sent", "archive", "all", "junk", "trash"]
        return (f.role.flatMap { roles.firstIndex(of: $0) } ?? roles.count, f.name.lowercased())
    }

    func title(of ref: FolderRef?) -> String {
        switch ref {
        case .allInboxes: "All inboxes"
        case .flagged: "Flagged"
        case .toReply: "To Reply"
        case .waiting: "Waiting for Reply"
        case .folder(let account, let name): accounts.count > 1 ? "\(name) – \(config(account)?.email ?? account)" : name
        case nil: "Spider Mail"
        }
    }

    // MARK: Search

    /// Full-text search over everything stored locally, every account and folder.
    var searchText = "" {
        didSet {
            guard searchText != oldValue else { return }
            selection = []
            serverHits = []
            reloadMessages()
            scheduleServerSearch()
        }
    }

    /// Rows found by searching the servers (older mail that was not on this Mac).
    private var serverHits: [Int64] = []
    /// Of the rows on screen, those that only the server search found.
    private(set) var foundOnServer: Set<Int64> = []
    private(set) var serverSearchStatus: String?
    private var serverSearchTask: Task<Void, Never>?

    /// After a pause in typing, asks every account's server too. Results merge into the list.
    private func scheduleServerSearch() {
        serverSearchTask?.cancel()
        serverSearchStatus = nil
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard query.count >= 2 else { return }
        let syncers = runtimes.values.map(\.syncer)
        serverSearchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard let self, !Task.isCancelled, self.searchText.trimmingCharacters(in: .whitespaces) == query else { return }
            self.serverSearchStatus = "Searching servers…"
            var ids: [Int64] = []
            var failed = 0
            await withTaskGroup(of: [Int64]?.self) { group in
                for syncer in syncers { group.addTask { try? await syncer.searchServer(query) } }
                for await result in group { if let result { ids += result } else { failed += 1 } }
            }
            guard !Task.isCancelled, self.searchText.trimmingCharacters(in: .whitespaces) == query else { return }
            self.serverHits = ids
            self.reloadMessages()
            let extra = self.foundOnServer.count
            self.serverSearchStatus = (extra == 0 ? "Nothing more on the servers" : "\(extra) more found on the servers")
                + (failed > 0 ? " (\(failed) account\(failed == 1 ? "" : "s") could not be searched)" : "")
        }
    }
    var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }
    /// The search window (`SearchModal`) is open over the main window.
    var showSearch = false

    /// The best few matches on this Mac for what is being typed (the search panel). No server
    /// search here: that starts when the search is committed with Return.
    func quickSearch(_ text: String, limit: Int = 6) -> [StoredMessage] {
        guard let store, !SearchQuery.parse(text).isEmpty else { return [] }
        var seen = Set<String>()
        return ((try? store.search(text, limit: limit * 3)) ?? [])
            .filter { m in m.messageID.map { seen.insert(m.accountID + $0).inserted } ?? true }
            .prefix(limit).map { $0 }
    }

    /// A match picked in the search window: that message opens in its place (the inboxes when
    /// it is there, else its own folder) and the list is NOT turned into search results; only
    /// Return in the search window does that.
    func openSearchResult(_ message: StoredMessage, query: String) {
        searchText = ""
        // Already in the list on screen (this folder, this tab): nothing moves, it is just opened.
        func rowInList() -> Int64? {
            (messages.first { $0.id == message.id }
                ?? messages.first { $0.threadID != nil && $0.threadID == message.threadID && $0.accountID == message.accountID })?.id
        }
        if let id = rowInList() { selection = [id]; return }
        // Only when it is not there does the folder or the tab change.
        openFromChat(message)
        guard selection.isEmpty else { return }
        // Too far down its folder to be in the list: the search is the only list that holds it.
        searchText = query
        let row = messages.first { $0.id == message.id }
            ?? messages.first { $0.accountID == message.accountID && $0.messageID != nil && $0.messageID == message.messageID }
        if let id = row?.id { selection = [id] }
    }

    // MARK: Tabs

    /// The inbox tab (nil = All). Only applies to inbox views. Primary at launch, like Gmail;
    /// it stays as chosen while the app runs.
    var inboxTab: MailCategory? = .primary {
        didSet { guard inboxTab != oldValue else { return }; selection = []; reloadMessages() }
    }
    private(set) var tabCounts: [MailCategory: Int] = [:]
    /// Tabs to show: Primary, Updates and Promos always; Social and Forums (Gmail's own tabs)
    /// only when the inboxes shown hold such mail, or while one of them is selected.
    private(set) var shownTabs: [MailCategory] = [.primary, .updates, .promos]

    /// Tabs show on All inboxes and on an account's inbox.
    var showsTabs: Bool {
        guard !isSearching else { return false }
        switch selectedFolder {
        case .allInboxes: return true
        case .folder(let account, let name): return runtimes[account]?.inboxName == name
        default: return false
        }
    }

    // MARK: Follow-ups

    static let followUpDaysKey = "followUpDays"
    /// Days without an answer before a conversation shows under Waiting for Reply (2, 3, 5 or 7).
    var followUpDays: Int {
        let saved = UserDefaults.standard.integer(forKey: Self.followUpDaysKey)
        return [2, 3, 5, 7].contains(saved) ? saved : 3
    }

    private var sentFolders: [(accountID: String, mailbox: String)] {
        runtimes.values.flatMap { r in r.folders.filter { $0.role == "sent" }.map { (accountID: r.config.id, mailbox: $0.name) } }
    }

    private func waitingConversations() -> [Conversation] {
        (try? store?.awaitingReplyConversations(sentFolders: sentFolders, myAddresses: myAddresses,
                                                after: Double(followUpDays) * 86_400)) ?? []
    }

    private var inboxFolders: [(accountID: String, mailbox: String)] {
        runtimes.values.compactMap { r in r.inboxName.map { (accountID: r.config.id, mailbox: $0) } }
    }

    // MARK: Older mail (scrolling to the end of a folder)

    /// How many conversations a folder list shows; it grows as older mail is loaded.
    private var listLimit = 500
    /// The folder on screen may hold older mail on the server (the list ends with a way to load it).
    private(set) var hasOlderMail = false
    private(set) var loadingOlder = false
    @ObservationIgnored private var olderTask: Task<Void, Never>?

    /// The folders "load older" applies to: the one on screen, or every inbox.
    private var olderTargets: [(accountID: String, mailbox: String)] {
        guard !isSearching else { return [] }
        switch selectedFolder {
        case .allInboxes: return inboxFolders
        case .folder(let account, let name): return [(account, name)]
        default: return []
        }
    }

    /// Read from the store (the syncer keeps the mark there), so it is right after every reload.
    private func refreshHasOlder() {
        guard let store else { hasOlderMail = false; return }
        hasOlderMail = olderTargets.contains { t in
            guard let folder = try? store.folder(accountID: t.accountID, name: t.mailbox), folder.lastSyncedAt != nil else { return false }
            return folder.windowLow != 1
        }
    }

    /// The end of the list came on screen (or its button was pressed): 200 more headers per
    /// folder. In a tab, a batch may add nothing to this tab, so it goes on for a few batches
    /// until the list grew or the folder's start was reached.
    func loadOlder() {
        guard !loadingOlder, hasOlderMail else { return }
        let targets = olderTargets
        guard !targets.isEmpty else { return }
        let folder = selectedFolder
        loadingOlder = true
        olderTask = Task {
            defer { if selectedFolder == folder { loadingOlder = false } }
            let shownBefore = messages.count
            for _ in 0..<5 {
                var added = 0
                var more = false
                for t in targets {
                    guard let syncer = syncer(t.accountID) else { continue }
                    do {
                        let report = try await syncer.loadOlder(t.mailbox)
                        added += report.added
                        if !report.reachedStart { more = true }
                    } catch {
                        // Offline or the connection dropped: the button stays, to try again.
                        if Task.isCancelled || selectedFolder != folder { return }
                        lastError = "Older mail could not be loaded: \(error.localizedDescription)"
                        return
                    }
                }
                guard !Task.isCancelled, selectedFolder == folder else { return }
                listLimit += added
                reloadMessages()  // also re-reads whether more is left
                if !more || messages.count > shownBefore { return }
            }
        }
    }

    // MARK: Previews for the rows on screen

    static let previewMaxSize: Int64 = 1_000_000
    /// Listed messages whose body is on this Mac (so an empty preview means "no text", not "not yet").
    private var downloadedRows: Set<Int64> = []
    /// Rows whose preview was asked for, and those where asking failed (no spinner for ever).
    private var previewRequested: Set<Int64> = []
    private var previewFailed: Set<Int64> = []
    private var previewQueue: [StoredMessage] = []
    private var previewTask: Task<Void, Never>?

    /// The row should show a placeholder: its preview is coming (or will, once it is on screen).
    func previewPending(_ m: StoredMessage) -> Bool {
        guard m.snippet.isEmpty, let id = m.id, !downloadedRows.contains(id), !previewFailed.contains(id) else { return false }
        return (m.size ?? 0) <= Self.previewMaxSize && runtimes[m.accountID] != nil
    }

    /// A row came into view: download its body for the preview, a few rows at a time, behind
    /// anything the user opens (`prefetchBodies` waits its turn; an opened message goes first).
    func rowAppeared(_ m: StoredMessage) {
        guard previewPending(m), let id = m.id, previewRequested.insert(id).inserted else { return }
        previewQueue.append(m)
        guard previewTask == nil else { return }
        previewTask = Task { [weak self] in
            defer { self?.previewTask = nil }
            while let self, !Task.isCancelled, !self.previewQueue.isEmpty {
                try? await Task.sleep(for: .milliseconds(200))  // let a scroll settle; take what is on screen now
                // The rows that appeared last are the ones being looked at.
                let batch = Array(self.previewQueue.suffix(6))
                self.previewQueue.removeLast(batch.count)
                for (key, rows) in Dictionary(grouping: batch, by: { $0.accountID + "\u{0}" + $0.mailbox }) {
                    guard let first = rows.first, let syncer = self.syncer(first.accountID) else { continue }
                    let done = try? await syncer.prefetchBodies(mailbox: first.mailbox, uids: rows.map(\.uid), maxSize: Self.previewMaxSize)
                    if done == nil { self.previewFailed.formUnion(rows.compactMap(\.id)); self.debugLog("previews failed for \(key.count) key chars") }
                }
                self.reloadMessages()
            }
        }
    }

    private func reloadMessages(refreshLogos wantLogos: Bool = true) {
        guard let store else { messages = []; return }
        defer {
            downloadedRows = (try? store.downloadedBodies(among: messages.compactMap(\.id))) ?? []
            refreshHasOlder()
            if wantLogos, showBrandLogos { refreshLogos() }
        }
        folderAwaitingFirstSync = awaitingFirstSync(selectedFolder)
        conversationInfo = [:]
        if isSearching {
            let local = (try? store.search(searchText, limit: 300)) ?? []
            let localIDs = Set(local.compactMap(\.id))
            let remote = ((try? store.messages(rowIDs: serverHits)) ?? []).filter { !localIDs.contains($0.id ?? -1) }
            // One row per message: the same Message-ID can be in Inbox and All Mail.
            var seen = Set<String>()
            messages = (local + remote)
                .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
                .filter { m in m.messageID.map { seen.insert(m.accountID + $0).inserted } ?? true }
            // "On server": a server hit whose body is still only on the server (it downloads when
            // opened). Hits matched by subject are also found locally once their header is
            // stored, so "not in the local results" would undercount.
            let visible = Set(messages.compactMap(\.id))
            foundOnServer = Set(serverHits.filter { visible.contains($0) && (try? store.body(messageRowID: $0)) == nil })
            return
        }
        foundOnServer = []
        /// Folder views list conversations: one row each, newest message first.
        func showConversations(_ folders: [(accountID: String, mailbox: String)], tabs: Bool = false) {
            if tabs {
                tabCounts = (try? store.unreadConversationsByCategory(inFolders: folders)) ?? [:]
                let present = (try? store.categoriesPresent(inFolders: folders)) ?? []
                shownTabs = MailCategory.allCases.filter { [.primary, .updates, .promos].contains($0) || present.contains($0) || $0 == inboxTab }
            }
            let rows = (try? store.conversations(inFolders: folders, category: tabs ? inboxTab : nil, limit: listLimit)) ?? []
            messages = rows.map(\.latest)
            conversationInfo = Dictionary(rows.compactMap { c in c.latest.id.map { ($0, c) } }, uniquingKeysWith: { a, _ in a })
        }
        switch selectedFolder {
        case .allInboxes:
            let inboxes = inboxFolders
            showConversations(inboxes, tabs: true)
            for (account, inbox) in inboxes {
                unread[.folder(account: account, name: inbox)] = (try? store.unreadCount(accountID: account, mailbox: inbox)) ?? 0
            }
            updateAllInboxesUnread()
        case .flagged:
            messages = (try? store.flaggedMessages()) ?? []
        case .toReply:
            let rows = (try? store.toReplyConversations(inFolders: inboxFolders, myAddresses: myAddresses)) ?? []
            messages = rows.map(\.latest)
            conversationInfo = Dictionary(rows.compactMap { c in c.latest.id.map { ($0, c) } }, uniquingKeysWith: { a, _ in a })
            unread[.toReply] = rows.count
        case .waiting:
            let rows = waitingConversations()
            messages = rows.map(\.latest)
            conversationInfo = Dictionary(rows.compactMap { c in c.latest.id.map { ($0, c) } }, uniquingKeysWith: { a, _ in a })
            unread[.waiting] = rows.count
        case .folder(let account, let name):
            showConversations([(account, name)], tabs: runtimes[account]?.inboxName == name)
            if name == AccountSyncer.snoozedFolderName {
                snoozedUntil = Dictionary(((try? store.snoozes(accountID: account)) ?? []).map { ($0.messageID, $0.until) },
                                          uniquingKeysWith: { a, _ in a })
            }
            unread[.folder(account: account, name: name)] = (try? store.unreadCount(accountID: account, mailbox: name)) ?? 0
            updateAllInboxesUnread()
        case nil:
            messages = []
        }
    }

    /// Each account's inbox stays live (IDLE) whatever is on screen, so unread counts are current.
    /// What follows every inbox sync, whoever asked for it (the server's signal or our own check).
    private func inboxSynced(_ report: AccountSyncer.FolderReport, runtime: AccountRuntime, inbox: String) {
        guard let store else { return }
        let ref = FolderRef.folder(account: runtime.config.id, name: inbox)
        let syncer = runtime.syncer
        debugLog("inbox sync \(runtime.config.email): check=\(report.check) added=\(report.added) flags=\(report.flagChanges) deleted=\(report.deleted) retabbed=\(report.retabbed)")
        unread[ref] = (try? store.unreadCount(accountID: runtime.config.id, mailbox: inbox)) ?? 0
        updateAllInboxesUnread()
        if selectedFolder == ref || selectedFolder == .allInboxes || selectedFolder == .flagged
            || selectedFolder == .toReply || isSearching {
            reloadMessages()
        }
        // Previews for the newest mail, in the background.
        Task { [weak self] in
            if (try? await syncer.prefetchBodies(mailbox: inbox)) ?? 0 > 0 { self?.reloadMessages() }
        }
        if report.added > 0 { status = "\(report.added) new for \(runtime.config.email)" }
        notifyNewMail(report, runtime: runtime)
    }

    /// The server's signal can trail the mail: on Gmail it came 5 to 16 s after the message was
    /// already in the inbox (measured 2026-12-10). So the inbox is also looked at on a timer, on
    /// the connection we already hold: one SELECT when nothing changed. Whichever sees new mail
    /// first shows it; the other then finds nothing to add.
    static let inboxCheckInterval: Duration = .seconds(5)
    private func startInboxCheck(_ runtime: AccountRuntime) {
        runtime.inboxCheckTask?.cancel()
        guard let inbox = runtime.inboxName else { return }
        let syncer = runtime.syncer
        runtime.inboxCheckTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.inboxCheckInterval)
                guard !Task.isCancelled, let self, self.runtimes[runtime.config.id] === runtime else { return }
                // A failed check says nothing new: a dead connection is the catch-up's business.
                if let report = try? await syncer.syncFolder(inbox), report.check != .unchanged {
                    self.inboxSynced(report, runtime: runtime, inbox: inbox)
                }
            }
        }
    }

    private func startInboxWatch(_ runtime: AccountRuntime, attempt: Int = 0) {
        runtime.inboxTask?.cancel()
        guard let inbox = runtime.inboxName else { return }
        let ref = FolderRef.folder(account: runtime.config.id, name: inbox)
        let syncer = runtime.syncer
        runtime.inboxTask = Task { [weak self] in
            do {
                for try await report in syncer.push(folder: inbox) {
                    guard let self else { return }
                    self.inboxSynced(report, runtime: runtime, inbox: inbox)
                }
            } catch {
                // Push failed (the IDLE connection could not sign in, or dropped for good). Not worth
                // an alert: fetch mail the plain way now, then try push again with a growing pause.
                guard let self, !Task.isCancelled, self.runtimes[runtime.config.id] === runtime else { return }
                self.debugLog("inbox push failed for \(runtime.config.email) (\(error)); retry \(attempt + 1)")
                if (try? await syncer.syncFolder(inbox)) != nil {
                    self.unread[ref] = (try? self.store?.unreadCount(accountID: runtime.config.id, mailbox: inbox)) ?? 0
                    self.updateAllInboxesUnread()
                    self.reloadMessages()
                }
                let delays: [Double] = [15, 30, 60, 120, 300]
                try? await Task.sleep(for: .seconds(delays[min(attempt, delays.count - 1)]))
                guard !Task.isCancelled, self.runtimes[runtime.config.id] === runtime else { return }
                self.startInboxWatch(runtime, attempt: attempt + 1)
            }
        }
    }

    // MARK: Notifications and badge

    private func notifyNewMail(_ report: AccountSyncer.FolderReport, runtime: AccountRuntime) {
        guard !headless, let store, !report.isInitial, !report.addedUIDs.isEmpty else { return }
        let added = report.addedUIDs.compactMap { try? store.message(accountID: runtime.config.id, mailbox: report.folder, uid: $0) }
        // "Mine" is this account's own addresses only: mail from another of your accounts is
        // real incoming mail here and notifies like any other.
        let worth = NewMailNotices.worthNotifying(report, messages: added, myAddresses: runtime.config.identities.map(\.address))
        // Sign-in mail in any tab, when a one-time code is really in it (the body is read to know).
        let maybeCodes = NewMailNotices.possibleCodeMail(report, messages: added)
        debugLog("new mail \(runtime.config.email): \(added.count) added, \(worth.count) worth a notification, \(maybeCodes.count) may carry a code")
        guard !worth.isEmpty || !maybeCodes.isEmpty else { return }
        let label = accounts.count > 1 ? accountLabel(runtime.config.id) : nil
        let syncer = runtime.syncer
        Task {
            var withCode: [StoredMessage] = []
            for message in maybeCodes {
                guard let body = try? await syncer.body(mailbox: message.mailbox, uid: message.uid),
                      Self.signInCode(in: message, body: body) != nil else { continue }
                withCode.append(message)
            }
            let codeIDs = Set(withCode.compactMap(\.id))
            let all = worth + withCode.filter { m in !worth.contains { $0.id == m.id } }
            guard !all.isEmpty else { return }
            await MailNotifier.shared.notify(all, withCode: codeIDs, accountLabel: label)
        }
    }

    static func signInCode(in message: StoredMessage, body: StoredBody) -> String? {
        let text = body.text ?? body.html.flatMap { try? MailHTMLPipeline.plainText(fromHTML: $0) } ?? ""
        return NewMailNotices.code(subject: message.subject, text: text)
    }

    /// "Copy Code" on a notification: the code is read from the stored message now (it was never
    /// in the notification) and put on the clipboard. The app stays in the background.
    func copyCodeFromNotification(rowID: Int64) async {
        try? await prepareStore()  // the button can launch the app
        guard let store, let message = try? store.messages(rowIDs: [rowID]).first else { return }
        var body = try? store.body(messageRowID: rowID)
        if body == nil { body = try? await syncer(message.accountID)?.body(mailbox: message.mailbox, uid: message.uid) }
        guard let body, let code = Self.signInCode(in: message, body: body) else {
            debugLog("copy code: no code found in message \(rowID)")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code.filter { !$0.isWhitespace }, forType: .string)
        status = "Code copied"
        debugLog("copy code: copied from message \(rowID)")
    }

    /// A notification was clicked: show that message (or the inboxes, for a summary).
    func openFromNotification(rowID: Int64?) {
        guard let store else { return }
        let message = rowID.flatMap { try? store.messages(rowIDs: [$0]).first }
        if let message, accounts.count <= 1, let inbox = runtimes[message.accountID]?.inboxName {
            selectedFolder = .folder(account: message.accountID, name: inbox)
        } else {
            selectedFolder = .allInboxes
        }
        inboxTab = nil
        guard let message else { return }
        // Lists show one row per conversation: select the row that stands for this message.
        let row = messages.first { $0.id == message.id }
            ?? messages.first { $0.threadID != nil && $0.threadID == message.threadID && $0.accountID == message.accountID }
        if let id = row?.id { selection = [id] }
    }

    /// Dock badge: unread conversations in Primary, the same number the Primary tab shows.
    /// Updates and Promos do not count, so newsletters cannot keep the badge up.
    @ObservationIgnored private var lastBadge = -1
    @ObservationIgnored private var checkedBadgeSetting = false
    private func updateDockBadge() {
        guard !headless else { return }
        let primary = (try? store?.unreadConversationsByCategory(inFolders: inboxFolders)[.primary]) ?? 0
        NSApp.dockTile.badgeLabel = primary > 0 ? "\(primary)" : nil
        if primary != lastBadge {
            lastBadge = primary
            debugLog("dock badge \(primary)")
            if !checkedBadgeSetting {
                checkedBadgeSetting = true
                Task { let state = await MailNotifier.shared.allowBadgeIfPermitted(); debugLog(state) }
            }
        }
    }

    // MARK: Snooze

    /// Snoozes the selected conversations until `date` (moved to Snoozed, back unread then).
    func snooze(until date: Date, label: String) {
        let rows = selectedMessages
        let targets = actionTargets
        guard !targets.isEmpty else { return }
        let next = neighbour(after: rows)
        let groups = Dictionary(grouping: targets) { FolderKey(account: $0.accountID, mailbox: $0.mailbox) }
        Task {
            var undos: [UndoOffer.SnoozeUndo] = []
            for (key, messages) in groups {
                guard let syncer = syncer(key.account) else { continue }
                do {
                    let ticket = try await syncer.snooze(mailbox: key.mailbox, messages: messages, until: date, undoWindow: undoWindow)
                    undos.append(.init(ticket: ticket, messageIDs: messages.compactMap(\.messageID)))
                    scheduleFlush(key.account, after: undoWindow + 0.5)
                    reloadFolders(of: key.account)  // Snoozed may be new
                } catch {
                    report(error)
                }
            }
            guard !undos.isEmpty else { return }
            selectedMessageID = next
            reloadMessages()
            undoOffer = UndoOffer(label: "Snoozed until \(label)", target: .snooze(undos))
        }
    }

    /// When each message in the Snoozed folder comes back (for the list), by Message-ID.
    private(set) var snoozedUntil: [String: Date] = [:]

    private func startSnoozeWaker(_ runtime: AccountRuntime) {
        let syncer = runtime.syncer
        let accountID = runtime.config.id
        runtime.snoozeTask?.cancel()
        runtime.snoozeTask = Task { [weak self] in
            while !Task.isCancelled {
                if let woken = try? await syncer.wakeDueSnoozes(), woken > 0, let self {
                    self.status = woken == 1 ? "A snoozed message is back" : "\(woken) snoozed messages are back"
                    self.reloadFolders(of: accountID)
                    self.reloadMessages()
                }
                self?.scheduleSendFlush(accountID, after: 0)  // Send Later: anything whose time has come
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// Sent is not watched with IDLE (one connection per watched folder); poll it instead, so
    /// your replies, including ones sent from other devices, join their conversations.
    static let backgroundSyncInterval: Duration = .seconds(180)

    private func startBackgroundSync(_ runtime: AccountRuntime) {
        runtime.backgroundTask?.cancel()
        let syncer = runtime.syncer
        runtime.backgroundTask = Task { [weak self] in
            while !Task.isCancelled {
                if let reports = try? await syncer.syncFolders(withRoles: [.sent]), reports.contains(where: { $0.added > 0 || $0.deleted > 0 }) {
                    self?.reloadMessages()
                }
                try? await Task.sleep(for: Self.backgroundSyncInterval)
            }
        }
    }

    private func folderChanged() {
        previewQueue = []; previewRequested = []; previewFailed = []
        listLimit = 500
        olderTask?.cancel(); olderTask = nil; loadingOlder = false
        searchText = ""
        selectedMessageID = nil
        reloadMessages()
        startFolderWatch()
    }

    /// Inboxes have their own watches; another folder gets one while it is on screen.
    private func startFolderWatch() {
        pushTask?.cancel()
        guard case .folder(let account, let folder)? = selectedFolder, let runtime = runtimes[account],
              folder != runtime.inboxName else { return }
        status = "Syncing \(folder)..."
        let syncer = runtime.syncer
        pushTask = Task { [weak self] in
            do {
                for try await report in syncer.push(folder: folder) {
                    guard let self else { return }
                    self.reloadMessages()
                    self.status = report.added > 0 ? "\(report.added) new in \(folder)" : "\(folder) up to date"
                    // Bodies of the newest mail here, so opening one does not wait for the server.
                    if (try? await syncer.prefetchBodies(mailbox: folder, newest: 20)) ?? 0 > 0, !Task.isCancelled {
                        self.reloadMessages()
                    }
                }
            } catch {
                self?.folderAwaitingFirstSync = false  // the error is shown; do not spin for ever
                self?.report(error)
            }
        }
    }

    // MARK: Reader

    private func messageChanged() {
        body = nil
        inlineImages = [:]
        conversation = []
        conversationBodies = [:]
        attachments = [:]
        imageState = .blocked
        invite = nil
        aiCard = nil
        aiTask?.cancel()
        aiBusy = nil  // the cancelled task belongs to the previous message and will not clear it
        bodyTask?.cancel()
        // The message's own account and folder: unified and search lists mix both.
        guard let message = selectedMessage, let syncer = syncer(message.accountID) else { return }
        let unread = rowMembers(message).filter { !$0.seen }
        if !unread.isEmpty { markReadOnOpen(unread) }
        let thread = message.threadID.flatMap { try? store?.threadMessages(accountID: message.accountID, threadID: $0) } ?? []
        conversation = thread.isEmpty ? [message] : thread
        let members = conversation
        bodyTask = Task { [weak self] in
            do {
                // The selected message first (it drives the chips and Load Images), then the rest,
                // newest first, so the bottom of the conversation fills in first.
                let first = try await syncer.body(mailbox: message.mailbox, uid: message.uid)
                guard let self, self.selectedMessageID == message.id else { return }
                self.body = first
                self.inlineImages = InlineImages.extract(fromRaw: first.raw)
                self.invite = CalendarInvite.find(inRaw: first.raw)
                self.applyImagePreference(for: message, body: first)
                if let id = message.id { await self.keep(first, for: id) }
                for other in members.reversed() where other.id != message.id {
                    try Task.checkCancellation()
                    guard let otherSyncer = self.syncer(other.accountID), let id = other.id else { continue }
                    let b = try await otherSyncer.body(mailbox: other.mailbox, uid: other.uid)
                    guard self.selectedMessageID == message.id else { return }
                    await self.keep(b, for: id)
                }
                self.reloadMessages()  // snippets are filled in once bodies are downloaded
            } catch is CancellationError {
            } catch {
                self?.report(error)
            }
        }
    }

    /// Keeps a body for the reader and decodes its attachments off the main thread.
    private func keep(_ body: StoredBody, for id: Int64) async {
        conversationBodies[id] = body
        let raw = body.raw
        let files = await Task.detached(priority: .userInitiated) { Attachments.extract(fromRaw: raw) }.value
        if conversationBodies[id] != nil { attachments[id] = files }
        #if DEBUG
        if ProcessInfo.processInfo.environment["SPIDER_DEV_ATTACHMENT_CHECK"] != nil, let file = files.first {
            do {
                let url = try AttachmentFiles.write(file)
                let quarantined = getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0) > 0
                let mode = (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int).map { String($0, radix: 8) } ?? "?"
                debugLog("attachment check: \(files.count) file(s), first \(file.filename) \(file.size) B, written mode \(mode), quarantined=\(quarantined)")
                AttachmentFiles.removeAll()
            } catch {
                debugLog("attachment check failed: \(error)")
            }
        }
        #endif
    }

    // MARK: Terminal client (`Spider Mail --tui`)

    /// Running as the terminal client: no notifications, no Dock badge, no windows.
    var headless = false

    /// A new message, reply, reply-all or forward, ready to edit, with the account it goes from.
    func composeForTerminal(_ kind: ComposeFactory.Kind?) async -> (message: OutgoingMessage, accountID: String)? {
        guard let account = kind == nil ? composeAccount : selectedMessage.flatMap({ config($0.accountID) }),
              let syncer = syncer(account.id) else { return nil }
        do {
            let signature = self.signature(for: account.id)
            guard let kind else { return (ComposeFactory.new(from: account.address, signature: signature), account.id) }
            guard let selected = selectedMessage else { return nil }
            let original = try await syncer.body(mailbox: selected.mailbox, uid: selected.uid)
            return (try ComposeFactory.make(kind, original: original.raw, identities: account.identities, signature: signature), account.id)
        } catch {
            report(error)
            return nil
        }
    }

    /// Queues a message written in the terminal, with the usual Undo Send window.
    func sendComposed(_ message: OutgoingMessage, accountID: String) async -> Bool {
        guard let syncer = syncer(accountID) else { return false }
        do {
            let ticket = try await syncer.queueSend(message, fromDraft: nil)
            undoOffer = UndoOffer(label: "Sending \"\(message.subject.isEmpty ? "(no subject)" : message.subject)\"",
                                  target: .send(ticket, accountID: accountID))
            scheduleSendFlush(accountID, after: AccountSyncer.defaultUndoSendDelay + 0.5)
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// Keeps a message written in the terminal as a draft (and copies it to the server).
    func saveComposedDraft(_ message: OutgoingMessage, accountID: String) async {
        guard let syncer = syncer(accountID) else { return }
        do {
            let id = try await syncer.saveDraft(message)
            reloadDrafts()
            mirrorDraft(id)
            status = "Saved as a draft"
        } catch {
            report(error)
        }
    }

    /// A message is waiting out its Undo Send window.
    var hasPendingSend: Bool {
        if case .send? = undoOffer?.target { return true }
        return false
    }

    // MARK: AI (off unless chosen in Settings; runs only when a button is clicked)

    var aiConfig = AIConfig.load() { didSet { aiConfig.save() } }
    var aiEnabled: Bool { aiConfig.kind != .off }

    struct AICard: Equatable {
        enum Kind: Equatable { case summary, translation(String) }
        var kind: Kind
        var text: String
        var truncated: Bool
        /// "On this Mac", "api.anthropic.com", ...
        var destination: String
        var onDevice: Bool
    }
    private(set) var aiCard: AICard?
    /// What the AI is doing right now, for the reader ("Summarizing…"), or nil.
    private(set) var aiBusy: String?
    private var aiTask: Task<Void, Never>?

    func dismissAICard() { aiCard = nil }

    private func makeAI() async throws -> MailAI {
        MailAI(provider: try await aiConfig.makeProvider(ledger: ledger))
    }

    /// The message as the AI sees it: sender, date, subject and plain text (quoted history left
    /// out when `newPartOnly`). nil until its body is downloaded.
    private func aiMail(_ m: StoredMessage, newPartOnly: Bool) -> AIMail? {
        guard let id = m.id, let body = conversationBodies[id] else { return nil }
        let full = body.text ?? body.html.flatMap { try? MailHTMLPipeline.plainText(fromHTML: $0) } ?? ""
        let text = newPartOnly ? QuotedText.split(full).body : full
        let from = m.fromName.isEmpty ? m.fromAddress : "\(m.fromName) <\(m.fromAddress)>"
        return AIMail(from: from, date: m.date, subject: m.subject, text: text)
    }

    private var aiThread: [AIMail] {
        conversation.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }.compactMap { aiMail($0, newPartOnly: true) }
    }

    func summarizeConversation() {
        let thread = aiThread
        guard !thread.isEmpty else { return }
        runAI("Summarizing…") { ai in
            let r = try await ai.summarize(thread)
            return AICard(kind: .summary, text: r.text, truncated: r.truncated, destination: r.destination, onDevice: ai.isOnDevice)
        }
    }

    /// Translates the selected message into the language this Mac uses.
    func translateSelected() {
        guard let m = selectedMessage, let mail = aiMail(m, newPartOnly: false) else { return }
        let language = Self.systemLanguageName
        runAI("Translating…") { ai in
            let r = try await ai.translate(mail, to: language)
            return AICard(kind: .translation(language), text: r.text, truncated: r.truncated, destination: r.destination, onDevice: ai.isOnDevice)
        }
    }

    static var systemLanguageName: String {
        let code = Locale.current.language.languageCode?.identifier ?? "en"
        return Locale.current.localizedString(forLanguageCode: code)?.capitalized ?? "English"
    }

    private func runAI(_ label: String, _ work: @escaping (MailAI) async throws -> AICard) {
        aiTask?.cancel()
        let selected = selectedMessageID
        aiBusy = label
        aiTask = Task { [weak self] in
            guard let self else { return }
            defer { if self.selectedMessageID == selected { self.aiBusy = nil } }
            do {
                let card = try await work(try await self.makeAI())
                guard !Task.isCancelled, self.selectedMessageID == selected else { return }
                self.aiCard = card
            } catch is CancellationError {
            } catch {
                guard self.selectedMessageID == selected else { return }
                self.lastError = (error as? AIError)?.description ?? "\(error)"
            }
        }
    }

    // MARK: Chat with your mail (reader pane when nothing is open, and Window > Ask AI)

    struct AskTurn: Identifiable, Equatable {
        /// One thing the app did on this Mac to gather mail for the question.
        struct Step: Identifiable, Equatable {
            let id = UUID()
            var label: String
            var detail: String
        }
        /// An action the user asked for in words. Nothing happens until they press its button.
        struct Proposal: Equatable {
            enum State: Equatable { case pending, done, cancelled }
            var action: ChatPlan.Action
            var state: State = .pending
        }
        let id = UUID()
        var question: String
        var answer: String?
        var error: String?
        /// What is happening right now ("Reading your question…"), nil when finished.
        var working: String?
        var steps: [Step] = []
        /// The messages the answer cites (or, for a proposal, the ones it would act on).
        var sources: [StoredMessage] = []
        var proposal: Proposal?
        /// How many messages were given to the AI, and where it ran.
        var sent = 0
        var destination = ""
        var onDevice = false
        var truncated = false
    }
    private(set) var askTurns: [AskTurn] = []
    private(set) var askBusy = false
    private var askTask: Task<Void, Never>?

    func clearAsk() {
        askTask?.cancel()
        askTurns = []
        askBusy = false
    }

    #if DEBUG
    /// Design snapshots only.
    func previewAsk(_ turns: [AskTurn]) { askTurns = turns }
    #endif

    private func updateAskTurn(_ id: UUID, _ update: (inout AskTurn) -> Void) {
        if let index = askTurns.firstIndex(where: { $0.id == id }) { update(&askTurns[index]) }
    }

    /// Conversations someone is waiting on you for, newest first (the chat's start page).
    func waitingOnYou(limit: Int = 4) -> [StoredMessage] {
        let rows = (try? store?.toReplyConversations(inFolders: inboxFolders, myAddresses: myAddresses)) ?? []
        return rows.prefix(limit).map(\.latest)
    }

    /// The name to greet you by: the first word of the first account's display name, if it has one.
    var greetingName: String? {
        guard let c = accounts.first, c.displayName != c.email else { return nil }
        return c.displayName.split(separator: " ").first.map(String.init)
    }

    /// The message's text as the AI may see it, or nil when it is sign-in mail (codes, reset links).
    private func chatText(_ m: StoredMessage, store: MailStore) -> String? {
        let body = m.id.flatMap { try? store.body(messageRowID: $0) }
        let full = body.flatMap { $0.text ?? $0.html.flatMap { try? MailHTMLPipeline.plainText(fromHTML: $0) } } ?? m.snippet
        return SignInMail.isSensitive(subject: m.subject, snippet: m.snippet, body: full) ? nil : full
    }

    /// One chat turn. The AI first reads only your words and says where to look (unread, needs a
    /// reply, flagged, a search...); the app gathers that mail on this Mac; then the AI answers
    /// from those messages only. Sign-in codes and password resets are never included. When you
    /// ask for a change ("archive these"), the turn ends in a button; nothing is changed until
    /// you press it.
    func ask(_ question: String, accountID: String?) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !askBusy, let store else { return }
        let history = askTurns.compactMap { t in t.proposal == nil ? t.answer.map { (question: t.question, answer: $0) } : nil }
        let listed = askTurns.last { !$0.sources.isEmpty && $0.proposal?.state != .done }?.sources ?? []
        let turn = AskTurn(question: q, working: "Reading your question…")
        let id = turn.id
        askTurns.append(turn)
        askBusy = true
        let scope = accountID.map { [$0] } ?? accounts.map(\.id)
        askTask = Task { [weak self] in
            guard let self else { return }
            let finish: @MainActor ((inout AskTurn) -> Void) -> Void = { update in self.updateAskTurn(id, update) }
            defer {
                if self.askTurns.contains(where: { $0.id == id }) { self.askBusy = false }
                finish { $0.working = nil }
            }
            do {
                let ai = try await self.makeAI()
                let plan = try await ai.plan(q, previousQuestion: history.last?.question,
                                             listed: listed.map { "\($0.fromName.isEmpty ? $0.fromAddress : $0.fromName): \($0.subject)" })
                try Task.checkCancellation()

                if let action = plan.action {
                    let wanted = plan.targets.isEmpty ? listed : plan.targets.map { listed[$0] }
                    // Read them again: some may have been moved since they were listed.
                    let current = (try? store.messages(rowIDs: wanted.compactMap(\.id))) ?? []
                    let targets = wanted.compactMap { w in current.first { $0.id == w.id } }
                    finish {
                        if targets.isEmpty {
                            $0.answer = "Those messages are no longer where they were, so there is nothing to change."
                        } else {
                            $0.sources = targets
                            $0.proposal = AskTurn.Proposal(action: action)
                        }
                    }
                    return
                }

                // Gather on this Mac. Each message keeps the reasons it was picked.
                var order: [String] = []
                var picked: [String: (message: StoredMessage, notes: [String])] = [:]
                let since: Date? = plan.days == 0 ? nil
                    : plan.days == 1 ? Calendar.current.startOfDay(for: .now) : Date().addingTimeInterval(-Double(plan.days) * 86_400)
                func add(_ messages: [StoredMessage], note: String?) -> [StoredMessage] {
                    let kept = messages.filter { m in scope.contains(m.accountID) && (since == nil || (m.date ?? .distantPast) >= since!) }
                    for m in kept {
                        let key = m.accountID + "\u{1F}" + (m.messageID ?? "row-\(m.id ?? 0)")
                        if picked[key] == nil { picked[key] = (m, []); order.append(key) }
                        if let note, picked[key]?.notes.contains(note) == false { picked[key]?.notes.append(note) }
                    }
                    return kept
                }
                func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
                let inboxes = self.inboxFolders
                // Mail that needs an answer goes first, so it survives the size limit.
                for source in plan.sources.filter({ $0 == .toReply }) + plan.sources.filter({ $0 != .toReply }) {
                    let step: AskTurn.Step
                    switch source {
                    case .toReply:
                        let rows = (try? store.toReplyConversations(inFolders: inboxes, myAddresses: self.myAddresses)) ?? []
                        let kept = add(rows.map(\.latest), note: "needs your reply")
                        step = .init(label: "Checking what needs a reply", detail: count(Set(kept.map { $0.fromAddress.lowercased() }).count, "person", "people"))
                    case .unread:
                        let rows = ((try? store.conversations(inFolders: inboxes)) ?? []).filter(\.hasUnread)
                        // People first, then updates and promotions.
                        let kept = add(rows.map(\.latest).filter { $0.category == .primary } + rows.map(\.latest).filter { $0.category != .primary }, note: "unread")
                        step = .init(label: "Reading your unread mail", detail: count(kept.count, "conversation", "conversations"))
                    case .flagged:
                        let kept = add((try? store.flaggedMessages(limit: 50)) ?? [], note: "flagged")
                        step = .init(label: "Going through flagged mail", detail: count(kept.count, "message", "messages"))
                    case .waiting:
                        let kept = add(self.waitingConversations().map(\.latest), note: "you wrote this, no answer yet")
                        step = .init(label: "Checking who has not answered you", detail: count(kept.count, "conversation", "conversations"))
                    case .recent:
                        let kept = add(((try? store.conversations(inFolders: inboxes, limit: 30)) ?? []).map(\.latest), note: nil)
                        step = .init(label: "Reading your newest mail", detail: count(kept.count, "conversation", "conversations"))
                    case .search:
                        let kept = add((try? store.relevantMessages(for: plan.search, accountIDs: scope, limit: 20)) ?? [], note: nil)
                        step = .init(label: "Searching this Mac for “\(plan.search)”", detail: count(kept.count, "message", "messages"))
                    }
                    finish { $0.steps.append(step) }
                }

                // Sign-in mail is recognised from the text too, not only the subject, before anything is sent.
                var chosen: [(message: StoredMessage, mail: ChatMail)] = []
                for key in order {
                    guard chosen.count < ai.chatLimits.messages, let item = picked[key], let text = self.chatText(item.message, store: store) else { continue }
                    let m = item.message
                    chosen.append((m, ChatMail(mail: AIMail(from: m.fromName.isEmpty ? m.fromAddress : "\(m.fromName) <\(m.fromAddress)>", date: m.date,
                                                            subject: m.subject, text: QuotedText.split(text).body), notes: item.notes)))
                }
                guard !chosen.isEmpty else {
                    finish {
                        $0.answer = plan.sources == [.search]
                            ? "Nothing in the mail on this Mac matches that. Try other words, or use the search field first: it also looks on the server."
                            : "Nothing there right now."
                    }
                    return
                }
                finish { $0.working = "Writing the answer…" }
                let answer = try await ai.chat(q, mail: chosen.map(\.mail), history: history)
                try Task.checkCancellation()
                finish {
                    $0.answer = MailAI.withoutCitations(answer.text)
                    $0.sources = answer.cited.map { chosen[$0].message }
                    $0.sent = chosen.count
                    $0.destination = answer.destination
                    $0.onDevice = ai.isOnDevice
                    $0.truncated = answer.truncated || order.count > chosen.count
                }
            } catch is CancellationError {
            } catch {
                finish { $0.error = (error as? AIError)?.description ?? "\(error)" }
            }
        }
    }

    static func mailAction(for action: ChatPlan.Action) -> MailAction {
        switch action {
        case .archive: .archive
        case .trash: .trash
        case .markRead: .markRead(true)
        case .markUnread: .markRead(false)
        case .flag: .flag(true)
        case .unflag: .flag(false)
        }
    }

    /// The button under a proposal was pressed: do it, through the outbox, with the usual Undo.
    func applyProposal(_ turnID: UUID) {
        guard let turn = askTurns.first(where: { $0.id == turnID }), let proposal = turn.proposal, proposal.state == .pending else { return }
        updateAskTurn(turnID) { $0.proposal?.state = .done }
        perform(Self.mailAction(for: proposal.action), rows: turn.sources, targets: turn.sources, advance: false)
    }

    func cancelProposal(_ turnID: UUID) {
        updateAskTurn(turnID) { if $0.proposal?.state == .pending { $0.proposal?.state = .cancelled } }
    }

    /// Shows a message the chat listed: in the inboxes when it is there, else in its own folder.
    func openFromChat(_ message: StoredMessage) {
        openFromNotification(rowID: message.id)
        guard selection.isEmpty else { return }
        selectedFolder = .folder(account: message.accountID, name: message.mailbox)
        let row = messages.first { $0.id == message.id }
            ?? messages.first { $0.threadID != nil && $0.threadID == message.threadID && $0.accountID == message.accountID }
        if let id = row?.id { selection = [id] }
    }

    /// Three short replies to the selected conversation, for the reply bar.
    func suggestReplies() async -> [String] {
        let thread = aiThread
        guard !thread.isEmpty, let m = selectedMessage else { return [] }
        let me = config(m.accountID).map { $0.displayName == $0.email ? "" : $0.displayName } ?? ""
        do {
            return try await makeAI().suggestReplies(to: thread, myName: me).replies
        } catch {
            lastError = (error as? AIError)?.description ?? "\(error)"
            return []
        }
    }

    /// Rewrites text from the compose window. nil on failure (the error is shown).
    func rewrite(_ text: String, style: MailAI.Style) async -> String? {
        do {
            return try await makeAI().rewrite(text, style: style)
        } catch {
            lastError = (error as? AIError)?.description ?? "\(error)"
            return nil
        }
    }

    // MARK: Attachments

    /// Shows the attachment in Quick Look (a quarantined copy in the app's temporary folder).
    func quickLook(_ attachment: MailAttachment) {
        guard allowsOpening(attachment) else { return }
        do { previewURL = try AttachmentFiles.write(attachment) } catch { report(error) }
    }

    /// Opens the attachment in the app macOS picks for it. Gatekeeper checks it first, as it
    /// would a download.
    func openAttachment(_ attachment: MailAttachment) {
        guard allowsOpening(attachment) else { return }
        do { AttachmentFiles.open(try AttachmentFiles.write(attachment)) } catch { report(error) }
    }

    /// Files that run, or that a web engine shows, are not opened or previewed from here: say why
    /// and leave Save As, so starting one is a deliberate act in Finder.
    private func allowsOpening(_ attachment: MailAttachment) -> Bool {
        switch Attachments.handling(filename: attachment.filename) {
        case .ordinary:
            return true
        case .web:
            lastError = "\(attachment.filename) is a web page or a link file. Opening it here would contact whatever it points to, outside the network ledger. Use Save As if you trust the sender."
        case .runs:
            lastError = "\(attachment.filename) is a program, script or installer. Spider Mail does not open those. Use Save As if you trust the sender."
        }
        return false
    }

    /// Asks where to save the attachment, then writes it there.
    func saveAttachment(_ attachment: MailAttachment) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = attachment.filename
        panel.canCreateDirectories = true
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do { try AttachmentFiles.save(attachment, to: url); self?.status = "Saved \(url.lastPathComponent)" }
            catch { self?.report(error) }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: done) } else { panel.begin(completionHandler: done) }
    }

    /// Saves every attachment of a message into a folder the user picks.
    func saveAllAttachments(_ files: [MailAttachment]) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Save Here"
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let folder = panel.url else { return }
            var saved = 0
            for file in files {
                var url = folder.appendingPathComponent(file.filename)
                var n = 2
                while FileManager.default.fileExists(atPath: url.path) {
                    let stem = (file.filename as NSString).deletingPathExtension, ext = (file.filename as NSString).pathExtension
                    url = folder.appendingPathComponent(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)")
                    n += 1
                }
                do { try AttachmentFiles.save(file, to: url); saved += 1 } catch { self?.report(error) }
            }
            self?.status = "Saved \(saved) attachment\(saved == 1 ? "" : "s")"
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: done) } else { panel.begin(completionHandler: done) }
    }

    /// Whether a message was sent by one of your accounts (it goes on the right).
    func isMine(_ message: StoredMessage) -> Bool {
        myAddresses.contains { $0.caseInsensitiveCompare(message.fromAddress) == .orderedSame }
    }

    /// Every address that is you: each account's own and its aliases.
    var myAddresses: [String] { accounts.flatMap { $0.identities.map(\.address) } }

    // MARK: Aliases

    /// Saves an account's extra sending addresses ("Name <a@x>, b@y").
    func setAliases(_ text: String, for accountID: String) {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }) else { return }
        let parsed = MailAddress.parseList(text).filter { $0.address.contains("@") }
        var all = accounts
        all[index].aliases = parsed.isEmpty ? nil : parsed
        do {
            try AccountRegistry.save(all)
            accounts = all
        } catch { report(error) }
    }

    /// One address a message can be sent from, and the account it belongs to.
    struct Sender: Hashable, Identifiable {
        let accountID: String
        let address: MailAddress
        var id: String { accountID + "|" + address.address.lowercased() }
    }

    /// Every address you can send from: each account that can send, then its aliases.
    var senders: [Sender] {
        accounts.filter { $0.smtp != nil }.flatMap { account in account.identities.map { Sender(accountID: account.id, address: $0) } }
    }

    /// Changes who a draft is from. Picking another account moves the draft to that account
    /// (it is then saved, mirrored and sent there) and swaps the signature if it is still the
    /// untouched one. Returns the message to keep editing, or nil if nothing changed.
    func changeSender(draftID: Int64, _ message: OutgoingMessage, to sender: Sender) async -> OutgoingMessage? {
        guard let oldAccount = draftAccount(draftID) else { return nil }
        var updated = message
        updated.from = sender.address
        if oldAccount != sender.accountID {
            guard let oldSyncer = syncer(oldAccount), syncer(sender.accountID) != nil else {
                lastError = "\(config(sender.accountID)?.email ?? sender.accountID) is not connected yet. Try again in a moment."
                return nil
            }
            let oldBlock = ComposeFactory.signatureBlock(signature(for: oldAccount))
            let newBlock = ComposeFactory.signatureBlock(signature(for: sender.accountID))
            if oldBlock != newBlock {
                if !oldBlock.isEmpty, let range = updated.text.range(of: oldBlock) {
                    updated.text.replaceSubrange(range, with: newBlock)
                } else if oldBlock.isEmpty, !newBlock.isEmpty, updated.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    updated.text = newBlock
                }
                updated.rich = nil  // the signature text changed; formatting is rebuilt from the text
            }
            do {
                try await oldSyncer.releaseDraft(id: draftID, to: sender.accountID)
                scheduleFlush(oldAccount, after: 0)
            } catch {
                report(error)
                return nil
            }
        }
        await saveDraft(draftID, updated)
        return updated
    }

    // MARK: Templates

    private(set) var templates: [MailTemplate] = []
    func reloadTemplates() { templates = (try? store?.templates()) ?? [] }

    func saveTemplate(name: String, subject: String, body: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        do { try store?.saveTemplate(MailTemplate(name: trimmed, subject: subject, body: body)); reloadTemplates(); status = "Saved template \"\(trimmed)\"" }
        catch { report(error) }
    }

    func deleteTemplate(_ template: MailTemplate) {
        guard let id = template.id else { return }
        do { try store?.deleteTemplate(id: id); reloadTemplates() } catch { report(error) }
    }

    // MARK: Calendar invitations

    /// The invitation in the message being read, if it carries one.
    private(set) var invite: CalendarInvite?
    /// What you answered in this session, by invitation UID (shown instead of the buttons).
    private(set) var inviteAnswers: [String: CalendarInvite.Answer] = [:]

    /// Tells the organizer your answer by email, through the normal queue (so Undo Send works).
    func answerInvite(_ answer: CalendarInvite.Answer) {
        guard let invite, let m = selectedMessage, let account = config(m.accountID), let syncer = syncer(account.id) else { return }
        // Answer as the address that was invited, when it is one of yours.
        let me = account.identities.first { id in invite.attendees.contains { $0.address.caseInsensitiveCompare(id.address) == .orderedSame } } ?? account.address
        guard let reply = invite.replyMessage(answer, me: me) else { lastError = "This invitation names no organizer to answer."; return }
        Task {
            do {
                let ticket = try await syncer.queueSend(reply, fromDraft: nil)
                inviteAnswers[invite.uid] = answer
                undoOffer = UndoOffer(label: "\(answer.past): \(invite.summary)", target: .send(ticket, accountID: account.id))
                scheduleSendFlush(account.id, after: AccountSyncer.defaultUndoSendDelay + 0.5)
            } catch { report(error) }
        }
    }

    /// Opens the invitation in the Calendar app (which asks before adding it).
    func openInviteInCalendar() {
        guard let invite else { return }
        do { AttachmentFiles.open(try AttachmentFiles.write(MailAttachment(id: 0, filename: "invitation.ics", mimeType: "text/calendar", data: invite.data))) }
        catch { report(error) }
    }

    /// The messages an action on a list row applies to: in grouped lists, every message of that
    /// conversation in the row's folder; otherwise the row itself.
    private func rowMembers(_ row: StoredMessage) -> [StoredMessage] {
        guard let id = row.id, conversationInfo[id] != nil, let thread = row.threadID,
              let members = try? store?.threadMessages(accountID: row.accountID, threadID: thread, mailbox: row.mailbox),
              !members.isEmpty
        else { return [row] }
        return members
    }

    /// Every message the current selection stands for.
    var actionTargets: [StoredMessage] { selectedMessages.flatMap(rowMembers) }

    /// "Load Images": re-render from the stored source with remote content allowed. Trackers stay removed.
    func loadRemoteContent() {
        renderWithRemoteContent()
        if body?.remoteBlocked == 0 { imageState = .loadedOnce }
    }

    /// Images load on their own only when the receiving provider authenticated the message
    /// (a From line alone is easy to forge), and then only for a sender you allowed or, with
    /// "verified senders" on in Settings, for any such message. See `ImagePolicy`.
    private func applyImagePreference(for message: StoredMessage, body: StoredBody) {
        guard body.remoteBlocked > 0 else { return }
        let allowed = (try? store?.imagesAllowed(from: message.fromAddress)) == true
        guard allowed || loadVerifiedImages else { return }
        let authenticated = SenderVerification.isAuthenticated(rawMessage: body.raw, fromAddress: message.fromAddress)
        switch ImagePolicy.decide(senderAllowed: allowed, loadVerified: loadVerifiedImages, authenticated: authenticated) {
        case .blocked: break
        case .loadForSender: renderWithRemoteContent(); imageState = .loadedForSender
        case .loadVerified: renderWithRemoteContent(); imageState = .loadedVerified
        case .senderNotVerified: imageState = .senderNotVerified
        }
    }

    /// "Always Load Images from <sender>": remembered, and this message's images load now.
    func alwaysLoadImages() {
        guard let message = selectedMessage else { return }
        do { try store?.allowImages(from: message.fromAddress) } catch { report(error); return }
        renderWithRemoteContent()
        imageState = .loadedForSender
        status = "Images from \(message.fromAddress) will load when the message is verified as theirs"
    }

    /// Forgets the sender and shows this message with images blocked again.
    func stopImages(from address: String) {
        do { try store?.stopImages(from: address) } catch { report(error); return }
        if selectedMessage?.fromAddress.caseInsensitiveCompare(address) == .orderedSame,
           let id = selectedMessage?.id, let blocked = conversationBodies[id] {
            body = blocked
            imageState = .blocked
        }
    }

    func imageSenders() -> [String] { (try? store?.imageSenders()) ?? [] }

    private func renderWithRemoteContent() {
        guard let current = body,
              let rendered = try? AccountSyncer.render(raw: current.raw, messageRowID: current.messageRowID,
                                                       pipeline: MailHTMLPipeline(), allowRemoteContent: true)
        else { return }
        // The web view, not our code, makes these requests; record where they will go first.
        // From the page as it will be shown: images and CSS backgrounds, not links, not trackers.
        for host in MailHTMLPipeline().remoteHosts(inProcessedHTML: rendered.html ?? "") {
            ledger?.record(.remoteContent, host: host, port: nil, encrypted: false, accountID: selectedMessage?.accountID,
                           detail: "Images in \"\(selectedMessage?.subject ?? "a message")\"")
        }
        body = rendered
    }

    // MARK: Unsubscribe

    var unsubscribeMethod: UnsubscribeMethod? {
        guard let m = selectedMessage else { return nil }
        return UnsubscribeMethod.best(listUnsubscribe: m.listUnsubscribe, oneClickPost: m.listUnsubscribePost)
    }

    /// Leaves the selected message's mailing list by the quietest method it offers, from the
    /// account that received it.
    func unsubscribe() {
        guard let method = unsubscribeMethod, let message = selectedMessage, let account = config(message.accountID) else { return }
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
            guard let syncer = syncer(account.id) else { return }
            Task {
                do {
                    // The message's sender wrote this address and text. It goes out like any other
                    // mail of yours: named in the Undo bar, with the usual time to stop it.
                    let request = OutgoingMessage(from: account.address, to: [MailAddress(address: to)],
                                                  subject: String(subject.prefix(200)), text: String(body.prefix(1000)))
                    let ticket = try await syncer.queueSend(request, fromDraft: nil)
                    undoOffer = UndoOffer(label: "Sending unsubscribe email to \(to)", target: .send(ticket, accountID: account.id))
                    scheduleSendFlush(account.id, after: AccountSyncer.defaultUndoSendDelay + 0.5)
                    status = "Unsubscribing from \(list)"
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
        enum Target: Equatable {
            case changes([UndoTicket])
            case send(SendTicket, accountID: String)
            case snooze([SnoozeUndo])
        }
        struct SnoozeUndo: Equatable { let ticket: UndoTicket; let messageIDs: [String] }
        let id = UUID()
        let label: String
        let target: Target
    }
    private(set) var undoOffer: UndoOffer?

    /// How long an offer can still be taken back, which is how long its bar stays.
    func undoSeconds(for offer: UndoOffer) -> TimeInterval {
        switch offer.target {
        case .send: AccountSyncer.defaultUndoSendDelay
        case .changes, .snooze: undoWindow
        }
    }

    /// The text view being typed in, if any. Menu and button key equivalents fire window-wide, so
    /// ⌘⌫ and ⌘Z must go to it instead of acting on mail.
    static var typingTextView: NSTextView? {
        guard let view = NSApp.keyWindow?.firstResponder as? NSTextView, view.isEditable else { return nil }
        return view
    }

    /// In Trash or Junk, Delete means "delete permanently" and needs confirmation. Decided by
    /// each selected message's own folder role (lists can mix folders and accounts).
    /// The selected message sits in a Drafts folder (saved by another device, or a copy of one
    /// of ours), so it can be opened for editing.
    var selectedIsServerDraft: Bool {
        guard let m = selectedMessage else { return false }
        return runtimes[m.accountID]?.role(of: m.mailbox) == "drafts"
    }

    /// Opens the selected server draft in a compose window; it then owns that server copy.
    func editSelectedDraft() async -> Int64? {
        guard selectedIsServerDraft, let m = selectedMessage, let account = config(m.accountID), let syncer = syncer(m.accountID)
        else { return nil }
        do {
            let id = try await syncer.editServerDraft(mailbox: m.mailbox, uid: m.uid, me: account.address)
            reloadDrafts()
            return id
        } catch {
            report(error)
            return nil
        }
    }

    var inTrashOrJunk: Bool {
        let targets = selectedMessages
        guard !targets.isEmpty else {
            guard case .folder(let account, let name)? = selectedFolder else { return false }
            let role = runtimes[account]?.role(of: name)
            return role == "trash" || role == "junk"
        }
        return targets.allSatisfy { m in
            let role = runtimes[m.accountID]?.role(of: m.mailbox)
            return role == "trash" || role == "junk"
        }
    }
    var confirmPermanentDelete = false

    /// How long archive, trash, move and snooze wait before they reach the server, so Undo can
    /// cancel them cleanly (Settings > General; 5 to 60 seconds, default 10).
    static let undoWindowKey = "undoWindowSeconds"
    var undoWindow: TimeInterval {
        let saved = UserDefaults.standard.double(forKey: Self.undoWindowKey)
        return saved >= 5 && saved <= 300 ? saved : 10
    }

    /// Folders the selected messages can move to: only when they all belong to one account.
    var moveTargets: [StoredFolder] {
        let accounts = Set(actionTargets.map(\.accountID))
        guard accounts.count == 1, let account = accounts.first else { return [] }
        let current = Set(actionTargets.map(\.mailbox))
        return folders(of: account).filter { !(current.count == 1 && current.contains($0.name)) && $0.role != "drafts" && $0.role != "all" }
    }

    func move(to folder: String) { perform(.move(to: folder)) }

    /// Marks everything unread in the folder(s) on screen as read.
    func markAllRead() {
        guard let store else { return }
        let targets: [(accountID: String, mailbox: String)]
        switch selectedFolder {
        case .allInboxes: targets = inboxFolders
        case .folder(let account, let name): targets = [(account, name)]
        default: return
        }
        // "All" means all of what is on screen. With a search showing, that is not the folder.
        guard !isSearching else { status = "Clear the search to mark the whole folder as read"; return }
        let tab = showsTabs ? inboxTab : nil
        Task {
            var count = 0
            var tickets: [UndoTicket] = []
            var cleared: [Int64] = []
            for target in targets {
                guard let syncer = syncer(target.accountID) else { continue }
                let unread = ((try? store.messages(accountID: target.accountID, mailbox: target.mailbox, limit: 100_000)) ?? [])
                    .filter { !$0.seen && (tab == nil || $0.category == tab) }
                guard !unread.isEmpty else { continue }
                do {
                    tickets.append(try await syncer.perform(.markRead(true), mailbox: target.mailbox, uids: unread.map(\.uid)))
                    count += unread.count
                    cleared += unread.compactMap(\.id)
                    scheduleFlush(target.accountID, after: 0)
                } catch { report(error) }
            }
            MailNotifier.shared.clear(rowIDs: cleared)
            reloadMessages()
            for target in targets { reloadFolders(of: target.accountID) }
            if count > 0 { undoOffer = UndoOffer(label: "Marked \(count) message\(count == 1 ? "" : "s") as read", target: .changes(tickets)) }
            else { status = "Nothing unread here" }
        }
    }

    /// The folder on screen is Trash or Junk (so it can be emptied).
    var canEmptyFolder: Bool {
        guard case .folder(let account, let name)? = selectedFolder else { return false }
        let role = runtimes[account]?.role(of: name)
        return (role == "trash" || role == "junk") && !messages.isEmpty
    }
    var confirmEmptyFolder = false

    /// Permanently deletes everything in the Trash or Junk folder on screen (after confirmation).
    /// Messages "Empty" will delete: every message in the folder, not the rows on screen.
    var emptyFolderCount: Int {
        guard let store, case .folder(let account, let name)? = selectedFolder else { return 0 }
        return ((try? store.messages(accountID: account, mailbox: name, limit: 100_000)) ?? []).count
    }

    func emptyFolderConfirmed() {
        guard let store, case .folder(let account, let name)? = selectedFolder, let syncer = syncer(account) else { return }
        let uids = ((try? store.messages(accountID: account, mailbox: name, limit: 100_000)) ?? []).map(\.uid)
        guard !uids.isEmpty else { return }
        Task {
            do {
                _ = try await syncer.perform(.deletePermanently, mailbox: name, uids: uids)
                selection = []
                reloadMessages()
                status = "Deleted \(uids.count) message\(uids.count == 1 ? "" : "s") permanently"
                scheduleFlush(account, after: 0)
            } catch { report(error) }
        }
    }

    func archive() { perform(.archive) }
    func trash() {
        if inTrashOrJunk { confirmPermanentDelete = !selectedMessages.isEmpty } else { perform(.trash) }
    }
    func deletePermanentlyConfirmed() { perform(.deletePermanently) }
    /// Mixed selections go to "read" / "flagged" first, as in Apple Mail.
    func toggleRead() { let m = actionTargets; if !m.isEmpty { perform(.markRead(m.contains { !$0.seen })) } }
    func toggleFlag() { let m = actionTargets; if !m.isEmpty { perform(.flag(m.contains { !$0.flagged })) } }

    private struct FolderKey: Hashable { let account: String; let mailbox: String }

    func perform(_ action: MailAction) { perform(action, rows: selectedMessages, targets: actionTargets, advance: true) }

    /// `rows` are what the user sees (for the label and the next selection), `targets` every
    /// message they stand for. `advance` moves the selection on when the rows leave the list.
    private func perform(_ action: MailAction, rows: [StoredMessage], targets: [StoredMessage], advance: Bool) {
        guard !targets.isEmpty else { return }
        var hides = action == .archive || action == .trash || action == .deletePermanently
        if case .move = action { hides = true }
        let next = hides && advance ? neighbour(after: rows) : nil
        let window = undoWindow
        // One queued change per account and folder, each through that account's outbox.
        let groups = Dictionary(grouping: targets) { FolderKey(account: $0.accountID, mailbox: $0.mailbox) }
        Task {
            var tickets: [UndoTicket] = []
            var failures: [String] = []
            for (key, messages) in groups.sorted(by: { ($0.key.account, $0.key.mailbox) < ($1.key.account, $1.key.mailbox) }) {
                guard let syncer = syncer(key.account) else {
                    failures.append("\(config(key.account)?.email ?? key.account) is not connected yet. Try again in a moment.")
                    continue
                }
                do {
                    tickets.append(try await syncer.perform(action, mailbox: key.mailbox, uids: messages.map(\.uid), undoWindow: window))
                } catch {
                    failures.append(String(describing: error))
                }
            }
            if !failures.isEmpty { lastError = failures.joined(separator: "\n") }
            guard !tickets.isEmpty else { return }
            if hides && advance { selectedMessageID = next }
            reloadMessages()
            if action == .deletePermanently {
                status = Self.label(for: action, count: rows.count)  // nothing to undo
            } else {
                undoOffer = UndoOffer(label: Self.label(for: action, count: rows.count), target: .changes(tickets))
            }
            // Moves wait out the undo window before they are sent; everything else goes now.
            for account in Set(tickets.map(\.accountID)) {
                let moves = tickets.contains { $0.accountID == account && $0.kind.isMove }
                scheduleFlush(account, after: moves ? window + 0.5 : 0)
            }
        }
    }

    func undo() {
        guard let offer = undoOffer else { return }
        undoOffer = nil
        switch offer.target {
        case .send(let ticket, let accountID):
            undoSend(ticket, accountID: accountID)
        case .snooze(let items):
            Task {
                var undone = 0
                for item in items {
                    guard let syncer = syncer(item.ticket.accountID) else { continue }
                    if (try? await syncer.undoSnooze(item.ticket, messageIDs: item.messageIDs)) == true { undone += 1 }
                }
                reloadMessages()
                status = undone == items.count ? "Snooze undone" : "Already moved to Snoozed, can't undo"
            }
        case .changes(let tickets):
            Task {
                do {
                    var undone: [UndoTicket] = []
                    for ticket in tickets {
                        if let syncer = syncer(ticket.accountID), try await syncer.undo(ticket) { undone.append(ticket) }
                    }
                    guard !undone.isEmpty else {
                        status = "Already sent to the server, can't undo"
                        return
                    }
                    reloadMessages()
                    let restored = undone.filter(\.kind.isMove)
                    if !restored.isEmpty {
                        selection = Set(messages.filter { m in
                            restored.contains { $0.accountID == m.accountID && $0.mailbox == m.mailbox && $0.uids.contains(m.uid) }
                        }.compactMap(\.id))
                    }
                    for ticket in undone where !ticket.kind.isMove { scheduleFlush(ticket.accountID, after: 0) }  // reversing flags
                    status = undone.count == tickets.count ? "Undone: \(offer.label.lowercased())" : "Partly undone: some changes had already been sent"
                } catch {
                    report(error)
                }
            }
        }
    }

    func dismissUndo(_ id: UndoOffer.ID) {
        if undoOffer?.id == id { undoOffer = nil }
    }

    /// Marks the given messages read (opening a conversation reads all of its unread messages
    /// in that folder), one queued change per account and folder.
    private func markReadOnOpen(_ messages: [StoredMessage]) {
        MailNotifier.shared.clear(rowIDs: messages.compactMap(\.id))
        let groups = Dictionary(grouping: messages) { FolderKey(account: $0.accountID, mailbox: $0.mailbox) }
        Task {
            for (key, group) in groups {
                guard let syncer = syncer(key.account) else { continue }
                do {
                    _ = try await syncer.perform(.markRead(true), mailbox: key.mailbox, uids: group.map(\.uid))
                    scheduleFlush(key.account, after: 0)
                } catch {
                    report(error)
                }
            }
            reloadMessages()
        }
    }

    /// Sends an account's due outbox changes after `delay`. Changes the server rejected were
    /// rolled back by the syncer; say so. Flag changes that hit an error are retried later.
    private func scheduleFlush(_ accountID: String, after delay: TimeInterval) {
        guard syncer(accountID) != nil else { return }
        Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            // Looked up after the wait: a catch-up may have replaced the connection meanwhile, and
            // the old syncer's session is closed. (The new connection flushes when it comes up.)
            guard let syncer = self?.syncer(accountID) else { return }
            do {
                let result = try await syncer.flushOutbox()
                guard let self else { return }
                if !result.rolledBack.isEmpty { self.lastError = result.rolledBack.joined(separator: "\n") }
                if result.willRetry > 0 { self.scheduleFlush(accountID, after: 10) }
                self.reloadMessages()
                self.reloadFolders(of: accountID)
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
        case .move(let folder): "Moved\(n) to \(folder)"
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
        let accountEmail: String
        let subject: String
        let note: String?
    }
    private(set) var drafts: [DraftSummary] = []

    /// A message queued with Send Later.
    struct ScheduledSummary: Identifiable, Equatable {
        let id: Int64
        let accountID: String
        let subject: String
        let to: String
        let at: Date
        /// Set when this is not a Send Later but a send that failed and is waiting to be tried again.
        var retryReason: String?
    }
    private(set) var scheduled: [ScheduledSummary] = []

    /// Queues the draft to be sent at `date` (the first time the app is running at or after it).
    func sendLater(draftID: Int64, _ message: OutgoingMessage, at date: Date) async -> Bool {
        guard let account = draftAccount(draftID) else { return false }
        guard let syncer = syncer(account) else {
            await saveDraft(draftID, message)
            lastError = "\(account) is not connected, so this cannot be scheduled yet. It is saved as a draft."
            return false
        }
        do {
            _ = try await syncer.queueSend(message, fromDraft: draftID, at: date)
            reloadDrafts()
            status = "Will send \(date.formatted(date: .abbreviated, time: .shortened)) while Spider Mail is open"
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// Takes a scheduled message back; it becomes a draft again.
    func cancelScheduled(_ item: ScheduledSummary) {
        guard let syncer = syncer(item.accountID) else { return }
        Task {
            do {
                if let draft = try await syncer.undoSend(SendTicket(outgoingID: item.id)) {
                    reloadDrafts()
                    draftToOpen = draft
                } else {
                    status = "That message is already being sent"
                    reloadDrafts()
                }
            } catch { report(error) }
        }
    }

    /// People to suggest for what is being typed in To, Cc or Bcc.
    func addressSuggestions(for typed: String, excluding taken: [String]) -> [AddressSuggestion] {
        (try? store?.addressSuggestions(matching: typed, excluding: taken)) ?? []
    }

    /// A new draft from a mailto: link (Spider Mail as the default mail app).
    func composeFromMailto(_ url: URL) async -> Int64? {
        guard let account = composeAccount, let syncer = syncer(account.id),
              let message = MailtoLink.message(from: url, me: account.address, signature: signature(for: account.id)) else { return nil }
        do {
            let id = try await syncer.saveDraft(message)
            reloadDrafts()
            debugLog("mailto: draft \(id) to \(message.to.count) recipient(s), subject \(message.subject.count) chars")
            return id
        } catch {
            report(error)
            return nil
        }
    }

    /// The one-time code in the message being read, if it is a sign-in message with one.
    var signInCode: String? {
        guard let m = selectedMessage, let body, SignInMail.isSensitive(subject: m.subject, snippet: m.snippet) else { return nil }
        let text = body.text ?? body.html.flatMap { try? MailHTMLPipeline.plainText(fromHTML: $0) } ?? ""
        return SignInMail.code(subject: m.subject, text: text)
    }

    func copySignInCode() {
        guard let code = signInCode else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code.filter { !$0.isWhitespace }, forType: .string)
        status = "Code copied"
    }
    /// Set to ask the UI to open a compose window for this draft (after Undo Send, failures).
    var draftToOpen: Int64?

    /// The account a new message or reply is written from: the selected message's account,
    /// else the selected folder's, else the first account.
    private var composeAccount: AccountConfig? {
        let id = selectedMessage?.accountID ?? selectedFolder?.accountID ?? accounts.first?.id
        return id.flatMap(config)
    }

    /// The account a draft belongs to (drafts are stored per account).
    private func draftAccount(_ draftID: Int64) -> String? { try? store?.draft(id: draftID)?.accountID }

    /// A new message nobody wrote anything in (see `ComposeFactory.isBlank`): closing its window
    /// discards it instead of leaving an empty draft behind.
    func isBlankDraft(_ draftID: Int64, _ message: OutgoingMessage) -> Bool {
        guard let account = draftAccount(draftID) else { return false }
        return ComposeFactory.isBlank(message, signature: signature(for: account))
    }

    func canSend(draftID: Int64) -> Bool { draftAccount(draftID).flatMap(config)?.smtp != nil }
    func sendingAccountEmail(draftID: Int64) -> String? { draftAccount(draftID).flatMap(config)?.email }

    /// Creates a draft for a new message, or a reply/forward of the selected message, and
    /// returns its ID for the compose window.
    func startCompose(_ kind: ComposeFactory.Kind?) async -> Int64? {
        guard let account = composeAccount, let syncer = syncer(account.id) else { return nil }
        do {
            let signature = self.signature(for: account.id)
            var message = ComposeFactory.new(from: account.address, signature: signature)
            if let kind {
                guard let selected = selectedMessage else { return nil }
                let original = try await syncer.body(mailbox: selected.mailbox, uid: selected.uid)
                message = try ComposeFactory.make(kind, original: original.raw, identities: account.identities, signature: signature)
            }
            let id = try await syncer.saveDraft(message)
            reloadDrafts()
            return id
        } catch {
            report(error)
            return nil
        }
    }

    // MARK: Signatures (kept in the encrypted store)

    func signature(for accountID: String) -> String? { try? store?.signature(accountID: accountID) }

    func setSignature(_ text: String, for accountID: String) {
        do { try store?.setSignature(accountID: accountID, text: text) } catch { report(error) }
    }

    // Drafts live in the store. Reading, saving and discarding one must work while its account
    // is offline, still connecting or failed to sign in: otherwise the compose window opens
    // empty or silently stops saving what is typed.

    func loadDraft(_ id: Int64) async -> (message: OutgoingMessage, note: String?)? {
        guard let record = try? store?.draft(id: id), let message = try? OutgoingMessage.decoded(record.payload) else { return nil }
        return (message, record.note)
    }

    /// Returns false when the draft could not be written (the caller must keep trying).
    @discardableResult
    func saveDraft(_ id: Int64, _ message: OutgoingMessage) async -> Bool {
        guard let store, let account = draftAccount(id) else { return false }
        do {
            _ = try store.saveDraft(DraftRecord(id: id, accountID: account, payload: try message.encoded()))
            reloadDrafts()
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// The account's syncer, or one that only queues (no connection) while the account is offline.
    private func draftSyncer(_ accountID: String) -> AccountSyncer? {
        if let syncer = syncer(accountID) { return syncer }
        return store.map { AccountSyncer(accountID: accountID, store: $0, session: OfflineIMAPSession()) }
    }

    /// Deletes the draft here and queues removal of its server copy.
    func deleteDraft(_ id: Int64) {
        guard let account = draftAccount(id), let syncer = draftSyncer(account) else { return }
        Task {
            do {
                try await syncer.discardDraft(id: id)
                reloadDrafts()
                scheduleFlush(account, after: 0)
            } catch {
                report(error)
            }
        }
    }

    /// Puts the draft's current version in the server's Drafts folder (when the server allows
    /// doing that without leaving stale copies behind), so other devices see it.
    func mirrorDraft(_ id: Int64) {
        guard let account = draftAccount(id), let syncer = syncer(account) else { return }
        Task {
            do {
                if try await syncer.mirrorDraft(id: id) { scheduleFlush(account, after: 0) }
            } catch {
                status = "Draft kept on this Mac; could not save it to the server"
            }
        }
    }

    /// Queues the message (Undo Send window) and closes the draft. Returns false if it was refused.
    func send(draftID: Int64, _ message: OutgoingMessage) async -> Bool {
        guard let account = draftAccount(draftID) else { return false }
        guard let syncer = syncer(account) else {
            await saveDraft(draftID, message)
            lastError = "\(account) is not connected, so this cannot be sent yet. It is saved as a draft."
            return false
        }
        do {
            let ticket = try await syncer.queueSend(message, fromDraft: draftID)
            reloadDrafts()
            undoOffer = UndoOffer(label: "Sending \"\(message.subject.isEmpty ? "(no subject)" : message.subject)\"",
                                  target: .send(ticket, accountID: account))
            scheduleSendFlush(account, after: AccountSyncer.defaultUndoSendDelay + 0.5)
            return true
        } catch {
            report(error)
            return false
        }
    }

    private func undoSend(_ ticket: SendTicket, accountID: String) {
        guard let syncer = syncer(accountID) else { return }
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

    private func scheduleSendFlush(_ accountID: String, after delay: TimeInterval) {
        guard syncer(accountID) != nil else { return }
        Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard let syncer = self?.syncer(accountID) else { return }  // see scheduleFlush
            do {
                let result = try await syncer.flushSends()
                guard let self else { return }
                if result.sent > 0 {
                    self.status = result.sent == 1 ? "Message sent" : "\(result.sent) messages sent"
                    // Pick up the Sent copy (ours, or the one the provider filed) so the reply
                    // shows in its conversation right away.
                    Task { [weak self] in
                        try? await Task.sleep(for: .seconds(2))
                        if (try? await syncer.syncFolders(withRoles: [.sent]))?.contains(where: { $0.added > 0 }) == true {
                            self?.reloadMessages()
                        }
                    }
                }
                var problems = result.returnedToDrafts.map { "\"\($0.subject)\" is back in Drafts. \($0.note)" }
                problems += result.sentCopyFailures
                if !problems.isEmpty { self.lastError = problems.joined(separator: "\n\n") }
                if let retry = result.retries.first {
                    // Never quiet: say that it did not go, why, and when the next try is.
                    let wait = max(1, Int(retry.nextAttempt.timeIntervalSinceNow.rounded()))
                    let when = wait < 90 ? "\(wait) s" : "\(Int((Double(wait) / 60).rounded())) min"
                    let subject = retry.subject.isEmpty ? "(no subject)" : retry.subject
                    self.status = "Not sent yet: \"\(subject)\". \(retry.reason) Trying again in \(when)."
                    self.debugLog("send retry: \(retry.reason) next in \(wait) s")
                    self.scheduleSendFlush(accountID, after: Double(wait) + 1)
                }
                self.reloadDrafts()
            } catch {
                self?.report(error)
            }
        }
    }

    private func reloadDrafts() {
        guard let store else { drafts = []; return }
        drafts = accounts.flatMap { account in
            ((try? store.drafts(accountID: account.id)) ?? []).compactMap { record -> DraftSummary? in
                guard let id = record.id else { return nil }
                let subject = (try? OutgoingMessage.decoded(record.payload).subject) ?? ""
                return DraftSummary(id: id, accountEmail: account.email, subject: subject.isEmpty ? "(no subject)" : subject, note: record.note)
            }
        }
        // Send Later: queued messages more than a minute out (the 10-second Undo Send ones are not listed).
        scheduled = accounts.flatMap { account in
            ((try? store.outgoing(accountID: account.id)) ?? []).compactMap { record -> ScheduledSummary? in
                // A send that failed and waits for its next try is listed however soon that is.
                let retrying = record.attempts > 0
                guard let id = record.id, record.state == .queued, retrying || record.notBefore.timeIntervalSinceNow > 60,
                      let message = try? OutgoingMessage.decoded(record.payload) else { return nil }
                return ScheduledSummary(id: id, accountID: account.id, subject: message.subject.isEmpty ? "(no subject)" : message.subject,
                                        to: MailAddress.formatList(message.to), at: record.notBefore,
                                        retryReason: retrying ? (record.lastError ?? "The last try failed.") : nil)
            }
        }.sorted { $0.at < $1.at }
    }

    func dismissError() { lastError = nil }

    /// Debug builds echo state changes and errors to stderr (never credentials), so a run from
    /// the terminal shows why the app is where it is. Release builds stay silent.
    private func debugLog(_ message: @autoclosure () -> String) {
        #if DEBUG
        FileHandle.standardError.write(Data("[spider-mail] \(Date().formatted(.dateTime.hour().minute().second().secondFraction(.fractional(2)))) \(message())\n".utf8))
        #endif
    }

    private func report(_ error: Error, account: String? = nil) {
        debugLog("error\(account.map { " (\($0))" } ?? ""): \(error)")
        lastError = account.map { "\($0): \(error)" } ?? String(describing: error)
        status = "Error"
    }
}

#if DEBUG
/// Development shortcut: launch with SPIDER_DEV_IMAP_HOST/PORT/SECURITY/USER/PASS set to add
/// that account without the sign-in sheet (e.g. the local GreenMail server). Debug builds only.
struct DevAccount {
    var config: AccountConfig
    var password: String

    /// The account from SPIDER_DEV_IMAP_USER/PASS, plus a second one from SPIDER_DEV_IMAP_USER2/PASS2
    /// (same server settings), for multi-account testing.
    static func allFromEnvironment() -> [DevAccount] {
        [fromEnvironment(suffix: ""), fromEnvironment(suffix: "2")].compactMap { $0 }
    }

    static func fromEnvironment(suffix: String = "") -> DevAccount? {
        let env = ProcessInfo.processInfo.environment
        guard let host = env["SPIDER_DEV_IMAP_HOST"], let user = env["SPIDER_DEV_IMAP_USER" + suffix],
              let password = env["SPIDER_DEV_IMAP_PASS" + suffix] else { return nil }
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
