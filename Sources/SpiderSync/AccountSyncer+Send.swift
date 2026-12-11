import Foundation
import SpiderStore

public struct SendTicket: Sendable, Equatable {
    public var outgoingID: Int64
    public init(outgoingID: Int64) { self.outgoingID = outgoingID }
}

public struct SendResult: Sendable, Equatable {
    public var sent = 0
    public var retrying = 0
    /// What is being tried again, so the app can say so instead of going quiet.
    public var retries: [Retry] = []
    /// Messages given up on; each is a draft again, with a note saying why.
    public var returnedToDrafts: [ReturnedDraft] = []
    /// Sent fine, but the copy could not be saved to Sent.
    public var sentCopyFailures: [String] = []

    public struct Retry: Sendable, Equatable {
        public var subject: String
        public var reason: String
        public var nextAttempt: Date
    }

    public struct ReturnedDraft: Sendable, Equatable {
        public var draftID: Int64
        public var subject: String
        public var note: String
    }
}

extension AccountSyncer {
    public enum SendError: Error, Equatable, CustomStringConvertible {
        case noRecipients
        case noSMTP

        public var description: String {
            switch self {
            case .noRecipients: "Add at least one recipient."
            case .noSMTP: "This account has no outgoing (SMTP) server set up."
            }
        }
    }

    /// How long a message waits before it leaves (Undo Send).
    public static let defaultUndoSendDelay: TimeInterval = 10
    /// Retryable failures (nothing was accepted) are tried this many times in total.
    static let maxSendAttempts = 5

    // MARK: Drafts

    @discardableResult
    public func saveDraft(_ message: OutgoingMessage, id: Int64? = nil) throws -> Int64 {
        try store.saveDraft(DraftRecord(id: id, accountID: accountID, payload: message.encoded())).id!
    }

    public func draft(id: Int64) throws -> (message: OutgoingMessage, note: String?)? {
        guard let record = try store.draft(id: id) else { return nil }
        return (try OutgoingMessage.decoded(record.payload), record.note)
    }

    /// Opens a draft that is on the server (made on another device, or by this Mac) for editing.
    /// The local draft takes over that server copy: the next mirror replaces it, sending or
    /// discarding removes it. Opening the same server draft again returns the same local draft.
    public func editServerDraft(mailbox: String, uid: Int64, me: MailAddress) async throws -> Int64 {
        if let existing = try store.draft(accountID: accountID, serverFolder: mailbox, serverUID: uid), let id = existing.id {
            return id
        }
        let stored = try await body(mailbox: mailbox, uid: uid)  // BODY.PEEK, cached in the store
        let message = try ComposeFactory.fromDraft(raw: stored.raw, me: me)
        let id = try saveDraft(message)
        try store.setDraftServerCopy(id: id, folder: mailbox, uid: uid)
        return id
    }

    /// Hands a draft to another account because its From address changed. This account's copy in
    /// its server Drafts folder is queued for removal; the draft will be mirrored and sent by
    /// the new account from now on.
    public func releaseDraft(id: Int64, to newAccountID: String) throws {
        try removeServerCopy(ofDraft: id)
        try store.setDraftAccount(id: id, accountID: newAccountID)
    }

    /// Deletes a draft here and (through the outbox) its copy on the server.
    public func discardDraft(id: Int64) throws {
        try removeServerCopy(ofDraft: id)
        try store.deleteDraft(id: id)
    }

    /// Puts the current version of a draft in the server's Drafts folder and queues removal of
    /// the previous copy, so other devices see it. Skipped when there is no Drafts folder or the
    /// server lacks UIDPLUS (without the new UID the old copy could never be removed, and
    /// copies would pile up). Returns false when skipped.
    @discardableResult
    public func mirrorDraft(id: Int64) async throws -> Bool {
        guard let record = try store.draft(id: id),
              let draftsFolder = try store.folders(accountID: accountID).first(where: { $0.role == FolderRole.drafts.rawValue })?.name,
              await session.supportsUIDPlus()
        else { return false }
        let message = try OutgoingMessage.decoded(record.payload)
        guard let newUID = try await exclusive({ try await session.appendDraft(message, to: draftsFolder) }) else { return false }
        // The upload took a while: the draft may have been sent, discarded, moved to another
        // account or mirrored again meanwhile. Then the copy we just made is nobody's; remove it.
        guard let current = try store.draft(id: id), current.accountID == accountID,
              current.serverUID == record.serverUID, current.serverFolder == record.serverFolder else {
            try store.enqueue(PendingChange(accountID: accountID, mailbox: draftsFolder, kind: .expunge, uids: [Int64(newUID)]))
            return false
        }
        if let oldUID = record.serverUID, let oldFolder = record.serverFolder {
            try store.enqueue(PendingChange(accountID: accountID, mailbox: oldFolder, kind: .expunge, uids: [oldUID]))
        }
        try store.setDraftServerCopy(id: id, folder: draftsFolder, uid: Int64(newUID))
        return true
    }

    /// Queues deletion of a draft's server copy, if it has one.
    func removeServerCopy(ofDraft id: Int64) throws {
        guard let record = try store.draft(id: id), let uid = record.serverUID, let folder = record.serverFolder else { return }
        try store.enqueue(PendingChange(accountID: accountID, mailbox: folder, kind: .expunge, uids: [uid]))
        try store.setDraftServerCopy(id: id, folder: nil, uid: nil)
    }

    // MARK: Sending

    /// Moves a message (and its draft, if any) into the outgoing queue. Nothing is sent before
    /// `delay` has passed, so `undoSend` can still take it back.
    public func queueSend(_ message: OutgoingMessage, fromDraft draftID: Int64?, delay: TimeInterval = defaultUndoSendDelay) throws -> SendTicket {
        guard smtp != nil else { throw SendError.noSMTP }
        guard !message.allRecipients.isEmpty else { throw SendError.noRecipients }
        if let draftID { try removeServerCopy(ofDraft: draftID) }
        let record = try store.queueOutgoing(accountID: accountID, payload: message.encoded(),
                                             notBefore: Date().addingTimeInterval(delay), replacingDraft: draftID)
        return SendTicket(outgoingID: record.id!)
    }

    /// Send Later: queues the message to go out at `date`. It is sent the first time the app is
    /// running at or after that time. Until then it can be taken back like any queued message.
    public func queueSend(_ message: OutgoingMessage, fromDraft draftID: Int64?, at date: Date) throws -> SendTicket {
        try queueSend(message, fromDraft: draftID, delay: max(date.timeIntervalSinceNow, Self.defaultUndoSendDelay))
    }

    /// Takes a queued message back and makes it a draft again. Returns the draft ID, or nil if
    /// sending has already started.
    public func undoSend(_ ticket: SendTicket) throws -> Int64? {
        guard let record = try store.cancelOutgoing(id: ticket.outgoingID) else { return nil }
        return try store.saveDraft(DraftRecord(accountID: accountID, payload: record.payload)).id
    }

    /// Call once at launch, before any flush: messages a previous run left mid-send may or may
    /// not have gone out, so they are never resent automatically. They come back as drafts.
    @discardableResult
    public func recoverInterruptedSends() throws -> [SendResult.ReturnedDraft] {
        try store.interruptedOutgoing(accountID: accountID).compactMap { record in
            let note = "Spider Mail quit while sending this message. It may have been sent: check your Sent folder before sending it again."
            guard let draft = try store.returnOutgoingToDrafts(id: record.id!, note: note) else { return nil }
            return .init(draftID: draft.id!, subject: (try? OutgoingMessage.decoded(record.payload).subject) ?? "", note: note)
        }
    }

    /// Sends every message whose time has come. Retryable failures are retried with backoff;
    /// anything else goes back to Drafts with an explanation, never resent automatically.
    @discardableResult
    public func flushSends(now: Date = Date()) async throws -> SendResult {
        var result = SendResult()
        guard let smtp else { return result }
        for record in try store.claimDueOutgoing(accountID: accountID, now: now) {
            let id = record.id!
            guard let message = try? OutgoingMessage.decoded(record.payload) else {
                try store.returnOutgoingToDrafts(id: id, note: "This message could not be read back from the outbox.")
                continue
            }
            do {
                try await smtp.send(message)
                try store.completeOutgoing(id: id)
                result.sent += 1
                try? store.recordContacts(message.allRecipients.map { (name: $0.name, address: $0.address) })
                if let failure = await saveCopyToSent(message) { result.sentCopyFailures.append(failure) }
            } catch let failure as SendFailure {
                SyncTrace.note("send failed (attempt \(record.attempts + 1)): \(failure)")
                switch failure {
                case .retryable(let reason) where record.attempts + 1 < Self.maxSendAttempts:
                    let backoff = 30 * pow(2, Double(record.attempts))  // 30 s, 1 min, 2 min, 4 min
                    try store.requeueOutgoing(id: id, error: reason, notBefore: now.addingTimeInterval(backoff))
                    result.retrying += 1
                    result.retries.append(.init(subject: message.subject, reason: reason, nextAttempt: now.addingTimeInterval(backoff)))
                case .retryable(let reason):
                    try returnToDrafts(id, message, "Could not send after \(Self.maxSendAttempts) attempts: \(reason)", &result)
                case .permanent(let reason):
                    try returnToDrafts(id, message, "The server refused this message: \(reason)", &result)
                case .unsafeToRetry(let reason):
                    try returnToDrafts(id, message, "The connection failed while sending, so this message may have been sent. Check your Sent folder before sending it again. (\(reason))", &result)
                }
            } catch {
                // Unknown error type from a transport: treat as possibly sent, never resend blindly.
                try returnToDrafts(id, message, "Sending failed and may have partly succeeded: \(error)", &result)
            }
        }
        return result
    }

    private func returnToDrafts(_ id: Int64, _ message: OutgoingMessage, _ note: String, _ result: inout SendResult) throws {
        if let draft = try store.returnOutgoingToDrafts(id: id, note: note) {
            result.returnedToDrafts.append(.init(draftID: draft.id!, subject: message.subject, note: note))
        }
    }

    /// Appends the sent message to the Sent folder; returns a reason on failure.
    private func saveCopyToSent(_ message: OutgoingMessage) async -> String? {
        guard saveSentCopy else { return nil }
        guard let sent = try? store.folders(accountID: accountID).first(where: { $0.role == FolderRole.sent.rawValue })?.name else {
            return "No Sent folder found, so no copy of \"\(message.subject)\" was saved."
        }
        do {
            try await exclusive { try await session.appendSentCopy(message, to: sent) }
            return nil
        } catch {
            return "Sent, but saving a copy to \(sent) failed: \(error)"
        }
    }
}
