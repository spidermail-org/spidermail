import Foundation
import SpiderSync
import SwiftMail

/// `IMAPSession` on top of SwiftMail's `IMAPServer`. The only file in SpiderSync that
/// imports SwiftMail's IMAP types.
public final class SwiftMailIMAPSession: IMAPSession {
    let server: IMAPServer
    let endpoint: ServerEndpoint
    let ledger: NetworkLedger?
    let accountID: String?

    private init(server: IMAPServer, endpoint: ServerEndpoint, ledger: NetworkLedger?, accountID: String?) {
        self.server = server
        self.endpoint = endpoint
        self.ledger = ledger
        self.accountID = accountID
    }

    /// Connects and logs in with a password (or app password). The connection is recorded in
    /// the ledger before it is opened.
    public static func connect(endpoint: ServerEndpoint, username: String, password: String,
                               ledger: NetworkLedger? = nil, accountID: String? = nil) async throws -> SwiftMailIMAPSession {
        try await connect(endpoint: endpoint, username: username, credential: .password(password), ledger: ledger, accountID: accountID)
    }

    public static func connect(endpoint: ServerEndpoint, username: String, credential: MailCredential,
                               ledger: NetworkLedger? = nil, accountID: String? = nil) async throws -> SwiftMailIMAPSession {
        ledger?.record(.imap, endpoint: endpoint, accountID: accountID, detail: "Sign in and sync")
        let server = IMAPServer(host: endpoint.host, port: endpoint.port, transportSecurity: endpoint.security.swiftMail)
        try await server.connect()
        switch credential {
        case .password(let password):
            try await server.login(username: username, password: password)
        case .oauth(let tokens):
            try await server.authenticateXOAUTH2(email: username, accessToken: try await tokens.accessToken())
            // Reconnects (including IDLE) fetch a fresh token instead of reusing an expired one.
            await server.setXOAUTH2AccessTokenProvider(email: username) { try await tokens.accessToken() }
        }
        return SwiftMailIMAPSession(server: server, endpoint: endpoint, ledger: ledger, accountID: accountID)
    }

    public func listFolders() async throws -> [RemoteFolder] {
        try await server.listMailboxes().map { info in
            RemoteFolder(
                name: info.name,
                role: Self.role(for: info),
                selectable: !info.attributes.contains(.noSelect)
            )
        }
    }

    static func role(for info: Mailbox.Info) -> FolderRole? {
        let a = info.attributes
        if a.contains(.inbox) || info.name.uppercased() == "INBOX" { return .inbox }
        if a.contains(.sent) { return .sent }
        if a.contains(.drafts) { return .drafts }
        if a.contains(.trash) { return .trash }
        if a.contains(.junk) { return .junk }
        if a.contains(.archive) { return .archive }
        if a.contains(.flagged) { return .flagged }
        if a.contains(.all) { return .all }
        return FolderRole.guess(fromName: info.name, delimiter: info.hierarchyDelimiter)
    }

    public func select(_ folder: String) async throws -> FolderStatus {
        // SELECT (CONDSTORE) where supported, so the server reports HIGHESTMODSEQ and sync can
        // ask only for what changed since the last checkpoint.
        let hasCondStore = await server.supportsCondStore
        let hasQResync = await server.supportsQResync
        let condStore = hasCondStore || hasQResync
        let s = try await server.selectMailbox(folder, enablingCondStore: condStore)
        return FolderStatus(
            uidValidity: s.uidValidity.value,
            uidNext: s.uidNext.value,
            messageCount: s.messageCount,
            highestModSeq: s.highestModificationSequenceValue
        )
    }

    static let headerFields = ["List-Unsubscribe", "List-Unsubscribe-Post", "In-Reply-To", "References",
                               "List-Id", "Precedence", "Auto-Submitted"]
    /// Envelope, flags, size, plus BODYSTRUCTURE: a few hundred bytes more per message, and it
    /// says exactly which messages have attachments before any body is downloaded.
    static let headerOptions: FetchMessageInfoOptions = FetchMessageInfoOptions.slim.union(.bodyStructure)

    public func fetchNewestHeaders(count: Int, messageCount: Int) async throws -> [RemoteHeader] {
        guard messageCount > 0, count > 0 else { return [] }
        let first = SequenceNumber(max(1, messageCount - count + 1))
        let last = SequenceNumber(messageCount)
        return try await server.fetchMessageInfos(sequenceRange: first...last, options: Self.headerOptions, headerFields: Self.headerFields)
            .compactMap(Self.header)
    }

    public func fetchHeaders(uids: ClosedRange<UInt32>) async throws -> [RemoteHeader] {
        try await server.fetchMessageInfos(uidRange: UID(uids.lowerBound)...UID(uids.upperBound), options: Self.headerOptions, headerFields: Self.headerFields)
            .compactMap(Self.header)
    }

    public func fetchHeaders(uidList: [UInt32]) async throws -> [RemoteHeader] {
        guard !uidList.isEmpty else { return [] }
        return try await server.fetchMessageInfosBulk(using: UIDSet(uidList.map { UID($0) }), options: Self.headerOptions, headerFields: Self.headerFields)
            .compactMap(Self.header)
    }

    public func search(_ s: ServerSearch) async throws -> [UInt32] {
        var criteria: [SearchCriteria] = []
        if let text = s.text, !text.isEmpty { criteria.append(.text(text)) }
        criteria += s.from.map { .from($0) }
        if let unseen = s.unseen { criteria.append(unseen ? .unseen : .seen) }
        if s.flagged { criteria.append(.flagged) }
        guard !criteria.isEmpty else { return [] }
        // Classic SEARCH (every server has it); ESEARCH-based extendedSearch is not universal.
        let found: UIDSet = try await server.search(criteria: criteria)
        return found.toArray().map(\.value)
    }

    /// One of Gmail's own inbox tabs, asked with its search (`X-GM-RAW "category:social"`) on
    /// this same connection. Gmail's label list (X-GM-LABELS) does not carry tabs: checked
    /// against two real accounts on 2026-12-10, it returned only \\Important.
    public func serverTab(_ tab: ServerTab, uids: ClosedRange<UInt32>) async throws -> Set<UInt32>? {
        guard await server.supportsGmailExtensions else { return nil }
        return Set(try await server.gmailRawSearch("category:\(tab.rawValue)", in: uids).toArray().map(\.value))
    }

    public func fetchFlags(uids: ClosedRange<UInt32>) async throws -> [RemoteFlags] {
        try await server.fetchMessageInfos(uidRange: UID(uids.lowerBound)...UID(uids.upperBound), options: .uidFlagsOnly)
            .compactMap { info in
                guard let uid = info.uid else { return nil }
                return RemoteFlags(
                    uid: uid.value,
                    seen: info.flags.contains(.seen),
                    flagged: info.flags.contains(.flagged),
                    answered: info.flags.contains(.answered)
                )
            }
    }

    public func fetchFlags(uids: ClosedRange<UInt32>, changedSince: UInt64) async throws -> [RemoteFlags] {
        try await server.fetchFlagsChangedSince(UIDSet(UID(uids.lowerBound)...UID(uids.upperBound)), modificationSequence: changedSince)
            .map { RemoteFlags(uid: $0.uid.value, seen: $0.flags.contains(.seen),
                               flagged: $0.flags.contains(.flagged), answered: $0.flags.contains(.answered)) }
    }

    public func fetchRawMessage(uid: UInt32) async throws -> Data {
        try await server.fetchRawMessage(identifier: UID(uid), timeoutSeconds: 60)
    }

    public func setFlag(_ flag: MailFlag, to value: Bool, uids: [UInt32]) async throws {
        guard !uids.isEmpty else { return }
        try await server.store(
            flags: [flag == .seen ? .seen : .flagged],
            on: UIDSet(uids.map { UID($0) }),
            operation: value ? .add : .remove
        )
    }

    public func move(uids: [UInt32], to folder: String) async throws {
        guard !uids.isEmpty else { return }
        let set = UIDSet(uids.map { UID($0) })
        if await server.supportsMove {
            // The server's own MOVE: atomic, touches only these messages.
            try await server.move(messages: set, to: folder, fallback: .disabled)
        } else if await server.supportsUIDPlus {
            // COPY, mark \Deleted, then UID EXPUNGE of exactly these UIDs.
            try await server.move(messages: set, to: folder)
        } else {
            // Without MOVE and UIDPLUS the only way is a plain EXPUNGE, which would also remove
            // every message another mail program had marked for deletion in this folder.
            throw NotSupported(description: "This server cannot move messages safely (it has neither MOVE nor UIDPLUS).")
        }
    }

    public func supportsUIDPlus() async -> Bool { await server.supportsUIDPlus }

    public func createFolder(_ name: String) async throws {
        try await server.createMailbox(name)
    }

    public struct NotSupported: Error, CustomStringConvertible {
        public let description: String
    }

    public func deletePermanently(uids: [UInt32]) async throws {
        guard !uids.isEmpty else { return }
        // Without UIDPLUS, EXPUNGE would also remove anything another client marked \\Deleted.
        guard await server.supportsUIDPlus else {
            throw NotSupported(description: "This server cannot delete specific messages safely (no UIDPLUS).")
        }
        let set = UIDSet(uids.map { UID($0) })
        try await server.store(flags: [.deleted], on: set, operation: .add)
        try await server.expunge(messages: set)
    }

    public func appendDraft(_ message: OutgoingMessage, to folder: String) async throws -> UInt32? {
        try await server.append(email: message.swiftMailEmail, to: folder, flags: [.draft, .seen]).firstUID?.value
    }

    public func appendSentCopy(_ message: OutgoingMessage, to folder: String) async throws {
        // Same Email model as the SMTP send; SwiftMail keeps the Bcc header in the stored copy.
        try await server.append(email: message.swiftMailEmail, to: folder, flags: [.seen])
    }

    public func watch(folder: String) async throws -> FolderWatch {
        // SwiftMail runs IDLE on its own connection, renews it and reconnects with backoff.
        ledger?.record(.imapPush, endpoint: endpoint, accountID: accountID, detail: "Push for \(folder) (IDLE, reconnects as needed)")
        let idle = try await server.idle(on: folder)
        let (signals, continuation) = FolderWatch.makeSignalStream()
        let pump = Task {
            for await event in idle.events {
                switch event {
                case .exists, .expunge, .vanished, .fetch, .fetchUID:
                    continuation.yield()
                default:
                    break  // \Recent counts, flag lists, alerts: nothing to sync
                }
            }
            continuation.finish()
        }
        return FolderWatch(changes: signals) {
            pump.cancel()
            continuation.finish()
            try? await idle.done()
        }
    }

    public func disconnect() async {
        try? await server.disconnect()
    }

    static func header(_ info: MessageInfo) -> RemoteHeader? {
        guard let uid = info.uid else { return nil }
        var fromName = "", fromAddress = ""
        if case .mailbox(let address)? = info.fromAddresses.first {
            fromName = address.name ?? ""
            fromAddress = address.address
        }
        let fields = info.additionalHeaderFields ?? []
        func field(_ name: String) -> String? {
            fields.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
        }
        return RemoteHeader(
            uid: uid.value,
            messageID: info.messageId.map { "\($0)" },
            inReplyTo: info.inReplyTo.map { "\($0)" } ?? field("In-Reply-To"),
            subject: info.subject ?? "",
            fromName: fromName,
            fromAddress: fromAddress,
            date: info.date ?? info.internalDate,
            seen: info.flags.contains(.seen),
            flagged: info.flags.contains(.flagged),
            answered: info.flags.contains(.answered),
            size: info.size,
            listUnsubscribe: field("List-Unsubscribe"),
            listUnsubscribePost: field("List-Unsubscribe-Post")?.lowercased().contains("one-click") == true,
            references: field("References")
        ).with { h in
            h.listID = field("List-Id")
            h.precedence = field("Precedence")
            h.autoSubmitted = field("Auto-Submitted")
            h.hasAttachment = info.parts.isEmpty ? nil : !Message(header: info, parts: info.parts).attachments.isEmpty
        }
    }
}

extension TransportSecurity {
    var swiftMail: MailTransportSecurity {
        switch self {
        case .implicitTLS: .implicitTLS
        case .startTLS: .startTLS
        case .plainText: .plainText
        }
    }
}
