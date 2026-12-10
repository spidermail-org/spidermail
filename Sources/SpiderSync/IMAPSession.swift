import Foundation

// Our own view of an IMAP account. Sync code and the app only see these types, never
// SwiftMail's, so the library can be forked or replaced and sync logic can be tested
// against a fake session.

public enum TransportSecurity: String, Sendable, Codable {
    case implicitTLS   // e.g. IMAPS 993, SMTPS 465
    case startTLS      // e.g. IMAP 143 / submission 587 upgraded with STARTTLS
    case plainText     // local test servers only
}

public struct ServerEndpoint: Sendable, Equatable, Codable {
    public var host: String
    public var port: Int
    public var security: TransportSecurity

    public init(host: String, port: Int, security: TransportSecurity) {
        self.host = host
        self.port = port
        self.security = security
    }
}

public enum MailFlag: String, Sendable {
    case seen, flagged
}

public enum FolderRole: String, Sendable, Codable, CaseIterable {
    case inbox, sent, drafts, trash, junk, archive, flagged, all

    /// Fallback for servers without SPECIAL-USE: well-known folder names, matched on the last
    /// path component, case-insensitively ("INBOX.Trash", "[Gmail]/Spam", "Deleted Items").
    public static func guess(fromName name: String, delimiter: String? = nil) -> FolderRole? {
        let separators = CharacterSet(charactersIn: (delimiter ?? "") + "/.")
        let leaf = name.components(separatedBy: separators).last?.lowercased() ?? name.lowercased()
        if name.uppercased() == "INBOX" { return .inbox }
        switch leaf {
        case "sent", "sent messages", "sent items", "sent mail": return .sent
        case "drafts", "draft": return .drafts
        case "trash", "deleted messages", "deleted items", "bin": return .trash
        case "junk", "spam", "junk e-mail", "junk email", "bulk mail": return .junk
        case "archive", "archives": return .archive
        case "all mail": return .all
        default: return nil
        }
    }
}

public struct RemoteFolder: Sendable, Equatable {
    public var name: String
    public var role: FolderRole?
    public var selectable: Bool

    public init(name: String, role: FolderRole?, selectable: Bool) {
        self.name = name
        self.role = role
        self.selectable = selectable
    }
}

/// What SELECT tells us about a folder.
public struct FolderStatus: Sendable, Equatable {
    public var uidValidity: UInt32
    public var uidNext: UInt32
    public var messageCount: Int
    public var highestModSeq: UInt64?

    public init(uidValidity: UInt32, uidNext: UInt32, messageCount: Int, highestModSeq: UInt64?) {
        self.uidValidity = uidValidity
        self.uidNext = uidNext
        self.messageCount = messageCount
        self.highestModSeq = highestModSeq
    }
}

public struct RemoteHeader: Sendable, Equatable {
    public var uid: UInt32
    public var messageID: String?
    public var inReplyTo: String?
    public var subject: String
    public var fromName: String
    public var fromAddress: String
    public var date: Date?
    public var seen: Bool
    public var flagged: Bool
    public var answered: Bool
    public var size: Int?
    public var listUnsubscribe: String?
    public var listUnsubscribePost: Bool
    /// Raw References header (for threading).
    public var references: String?
    /// Headers that tell automated and bulk mail apart (for the inbox tabs).
    public var listID: String?
    public var precedence: String?
    public var autoSubmitted: String?
    /// Whether the message has attachments, from its BODYSTRUCTURE (nil if the server sent none).
    public var hasAttachment: Bool?

    public init(
        uid: UInt32, messageID: String? = nil, inReplyTo: String? = nil, subject: String,
        fromName: String, fromAddress: String, date: Date?, seen: Bool = false, flagged: Bool = false,
        answered: Bool = false, size: Int? = nil, listUnsubscribe: String? = nil, listUnsubscribePost: Bool = false,
        references: String? = nil
    ) {
        self.references = references
        self.listUnsubscribePost = listUnsubscribePost
        self.uid = uid
        self.messageID = messageID
        self.inReplyTo = inReplyTo
        self.subject = subject
        self.fromName = fromName
        self.fromAddress = fromAddress
        self.date = date
        self.seen = seen
        self.flagged = flagged
        self.answered = answered
        self.size = size
        self.listUnsubscribe = listUnsubscribe
    }
}

public struct RemoteFlags: Sendable, Equatable {
    public var uid: UInt32
    public var seen: Bool
    public var flagged: Bool
    public var answered: Bool

    public init(uid: UInt32, seen: Bool, flagged: Bool, answered: Bool) {
        self.uid = uid
        self.seen = seen
        self.flagged = flagged
        self.answered = answered
    }
}

/// What IMAP SEARCH can be asked (RFC 3501): text anywhere in the message, sender, read state,
/// flag. "Has attachment" has no IMAP criterion; it is checked locally on the hits.
public struct ServerSearch: Sendable, Equatable {
    public var text: String?
    public var from: [String] = []
    public var unseen: Bool?
    public var flagged = false

    public init(text: String? = nil, from: [String] = [], unseen: Bool? = nil, flagged: Bool = false) {
        self.text = text; self.from = from; self.unseen = unseen; self.flagged = flagged
    }

    /// Text and sender narrow a search; read state or flag alone would list most of a mailbox.
    public var isUseful: Bool { !(text ?? "").isEmpty || !from.isEmpty }
}

/// Inbox tabs a mail server keeps itself (Gmail). The raw value is Gmail's name for the tab.
/// A message can be reported under Primary and another tab at once (Gmail shows mail that
/// matches `category:updates` in Primary, and all mail of a tab the user switched off):
/// Primary wins, and mail in no tab is Primary too.
public enum ServerTab: String, Sendable, CaseIterable {
    case primary, social, promotions, updates, forums

    /// The order tabs are asked in: Primary first (it wins), then by how much mail each usually
    /// holds, so that for one new message the first or second question usually settles it.
    public static let askOrder: [ServerTab] = [.primary, .promotions, .updates, .social, .forums]
}

/// One authenticated IMAP connection. Implementations must never mark mail as read
/// as a side effect of fetching (use BODY.PEEK).
public protocol IMAPSession: Sendable {
    func listFolders() async throws -> [RemoteFolder]
    /// Selects a folder (read-write) and reports its state; later calls act on it. Servers
    /// with CONDSTORE report `highestModSeq` (adapters must enable it on the SELECT).
    func select(_ folder: String) async throws -> FolderStatus
    /// Headers for the newest `count` messages of the selected folder.
    func fetchNewestHeaders(count: Int, messageCount: Int) async throws -> [RemoteHeader]
    /// Headers for a UID range of the selected folder (missing UIDs are skipped by the server).
    func fetchHeaders(uids: ClosedRange<UInt32>) async throws -> [RemoteHeader]
    /// Headers for specific UIDs of the selected folder (scattered, e.g. search hits).
    func fetchHeaders(uidList: [UInt32]) async throws -> [RemoteHeader]
    /// Server-side search of the selected folder. All given criteria must match.
    func search(_ criteria: ServerSearch) async throws -> [UInt32]
    /// Flags for every message in a UID range: also tells us which UIDs still exist.
    func fetchFlags(uids: ClosedRange<UInt32>) async throws -> [RemoteFlags]
    /// CONDSTORE (RFC 7162): flags of messages in a UID range whose modification sequence is
    /// above `changedSince`. Expunged messages are not reported. Only call this when `select`
    /// reported a `highestModSeq`.
    func fetchFlags(uids: ClosedRange<UInt32>, changedSince: UInt64) async throws -> [RemoteFlags]
    /// Full RFC 822 source of one message, without setting \Seen.
    func fetchRawMessage(uid: UInt32) async throws -> Data
    /// Sets or clears a flag on messages in the selected folder. Idempotent, safe to retry.
    func setFlag(_ flag: MailFlag, to value: Bool, uids: [UInt32]) async throws
    /// Moves messages from the selected folder. NOT idempotent: a failure may leave the move
    /// partly done, so callers must not retry blindly.
    func move(uids: [UInt32], to folder: String) async throws
    /// Creates a folder on the server (no error if it already exists is not guaranteed).
    func createFolder(_ name: String) async throws
    /// Whether the server supports UIDPLUS: APPEND reports the new UID and UID EXPUNGE can
    /// delete exactly the messages we name. Required for permanent delete and server drafts.
    func supportsUIDPlus() async -> Bool
    /// Marks messages \\Deleted and expunges exactly those UIDs. Permanent. Requires UIDPLUS.
    func deletePermanently(uids: [UInt32]) async throws
    /// Appends a draft (flagged \\Draft and \\Seen) to `folder`; returns its UID.
    func appendDraft(_ message: OutgoingMessage, to folder: String) async throws -> UInt32?
    /// Stores a copy of a sent message (marked read) in `folder`, normally the Sent folder.
    func appendSentCopy(_ message: OutgoingMessage, to folder: String) async throws
    /// Push notifications for one folder (IMAP IDLE on a separate connection). The stream
    /// yields a bare "something changed" signal; the caller re-syncs to find out what.
    func watch(folder: String) async throws -> FolderWatch
    func disconnect() async
    /// One of the server's own inbox tabs, for the selected folder: the UIDs in `uids` it holds.
    /// nil when the server has no such tabs (everything but Gmail), and sorting stays local.
    func serverTab(_ tab: ServerTab, uids: ClosedRange<UInt32>) async throws -> Set<UInt32>?
}

extension IMAPSession {
    public func serverTab(_ tab: ServerTab, uids: ClosedRange<UInt32>) async throws -> Set<UInt32>? { nil }
}

/// A running folder watch. Signals are coalesced: while the consumer is busy, any number of
/// server events collapse into one pending signal.
public struct FolderWatch: Sendable {
    public let changes: AsyncStream<Void>
    private let onStop: @Sendable () async -> Void

    public init(changes: AsyncStream<Void>, onStop: @escaping @Sendable () async -> Void) {
        self.changes = changes
        self.onStop = onStop
    }

    public func stop() async { await onStop() }

    /// A coalescing signal stream (at most one pending signal) and its continuation.
    public static func makeSignalStream() -> (AsyncStream<Void>, AsyncStream<Void>.Continuation) {
        AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    }
}

extension RemoteHeader {
    /// Returns a copy changed by `update` (for optional fields set after construction).
    public func with(_ update: (inout RemoteHeader) -> Void) -> RemoteHeader {
        var copy = self
        update(&copy)
        return copy
    }
}
