import Foundation
import SpiderStore

/// What the user asked for. Resolved to a `PendingChange` (and a destination folder) by `perform`.
public enum MailAction: Sendable, Equatable {
    case markRead(Bool)
    case flag(Bool)
    case archive
    case trash
    /// To a folder of the same account, by name.
    case move(to: String)
    /// Only from Trash or Junk. Not undoable: the UI must confirm first.
    case deletePermanently
}

/// Handle for undoing an action.
public struct UndoTicket: Sendable, Equatable {
    public var changeID: Int64
    public var kind: PendingChange.Kind
    public var accountID: String
    public var mailbox: String
    public var uids: [Int64]
}

public struct OutboxResult: Sendable, Equatable {
    public var sent = 0
    /// Human-readable reasons for changes that were dropped and rolled back.
    public var rolledBack: [String] = []
    public var willRetry = 0
}

extension AccountSyncer {
    public enum ActionError: Error, Equatable, CustomStringConvertible {
        case noArchiveFolder
        case noTrashFolder
        case alreadyInFolder(String)
        case nothingSelected
        case onlyFromTrash
        case noSuchFolder(String)

        public var description: String {
            switch self {
            case .noArchiveFolder: "This account has no Archive folder."
            case .noTrashFolder: "This account has no Trash folder."
            case .noSuchFolder(let name): "This account has no folder named \(name)."
            case .alreadyInFolder(let f): "Already in \(f)."
            case .nothingSelected: "No messages selected."
            case .onlyFromTrash: "Messages can only be deleted permanently from Trash or Junk."
            }
        }
    }

    /// How long a move waits before it is sent, so Undo can cancel it without touching the server.
    public static let defaultUndoWindow: TimeInterval = 5

    /// Queues an action and applies it locally at once. No network: call `flushOutbox` to send.
    public func perform(_ action: MailAction, mailbox: String, uids: [Int64], undoWindow: TimeInterval = defaultUndoWindow) throws -> UndoTicket {
        guard !uids.isEmpty else { throw ActionError.nothingSelected }
        let change: PendingChange
        switch action {
        case .markRead(let read):
            change = PendingChange(accountID: accountID, mailbox: mailbox, kind: read ? .markSeen : .markUnseen, uids: uids)
        case .flag(let on):
            change = PendingChange(accountID: accountID, mailbox: mailbox, kind: on ? .flag : .unflag, uids: uids)
        case .archive, .trash, .move:
            let target = try destination(for: action, from: mailbox)
            change = PendingChange(accountID: accountID, mailbox: mailbox, kind: .move, uids: uids, target: target,
                                   notBefore: Date().addingTimeInterval(undoWindow))
        case .deletePermanently:
            let role = try store.folder(accountID: accountID, name: mailbox)?.role
            guard role == FolderRole.trash.rawValue || role == FolderRole.junk.rawValue else { throw ActionError.onlyFromTrash }
            change = PendingChange(accountID: accountID, mailbox: mailbox, kind: .expunge, uids: uids)
        }
        let queued = try store.enqueue(change)
        return UndoTicket(changeID: queued.id!, kind: queued.kind, accountID: accountID, mailbox: mailbox, uids: uids)
    }

    /// Archive: the folder marked \Archive, else Gmail-style \All ("All Mail"). Trash: \Trash.
    func destination(for action: MailAction, from mailbox: String) throws -> String {
        let folders = try store.folders(accountID: accountID).filter(\.selectable)
        let target: String?
        switch action {
        case .archive:
            target = (folders.first { $0.role == FolderRole.archive.rawValue } ?? folders.first { $0.role == FolderRole.all.rawValue })?.name
            guard let target else { throw ActionError.noArchiveFolder }
            guard target != mailbox else { throw ActionError.alreadyInFolder(target) }
            return target
        case .trash:
            target = folders.first { $0.role == FolderRole.trash.rawValue }?.name
            guard let target else { throw ActionError.noTrashFolder }
            guard target != mailbox else { throw ActionError.alreadyInFolder(target) }
            return target
        case .move(let name):
            guard folders.contains(where: { $0.name == name }) else { throw ActionError.noSuchFolder(name) }
            guard name != mailbox else { throw ActionError.alreadyInFolder(name) }
            return name
        case .markRead, .flag, .deletePermanently:
            preconditionFailure("not a move")
        }
    }

    /// Undoes an action. A move still inside its undo window is cancelled locally (the server
    /// never sees it). A flag change is reversed by queueing the opposite change.
    /// Returns false when the move has already been sent.
    @discardableResult
    public func undo(_ ticket: UndoTicket) throws -> Bool {
        if ticket.kind.isMove {
            return try store.cancelPendingMove(id: ticket.changeID)
        }
        guard let inverse = ticket.kind.inverse else { return false }
        try store.enqueue(PendingChange(accountID: accountID, mailbox: ticket.mailbox, kind: inverse, uids: ticket.uids))
        return true
    }

    /// Flag changes are retried this many times on errors before being dropped.
    static let maxFlagAttempts = 3
    /// A change whose folder cannot be opened (offline, server down) waits and is tried again
    /// this many times; nothing was sent, so waiting is safe.
    static let maxSelectAttempts = 20

    /// Sends every due change, in order. Flag changes are retried on failure (they are
    /// idempotent); moves are never retried (a failed MOVE may be half done): they are rolled
    /// back locally and the folder is re-synced so the list shows what the server really did.
    @discardableResult
    public func flushOutbox(now: Date = Date()) async throws -> OutboxResult {
        var result = OutboxResult()
        var resync: Set<String> = []
        try await exclusive {
            for change in try store.dueChanges(accountID: accountID, now: now) {
                // Claim it first: if Undo removed it a moment ago, it must not be sent; once
                // claimed, Undo is refused (the store checks the same flag).
                guard try store.claimChange(change) else { continue }
                let uids = change.uids.map { UInt32($0) }
                do {
                    _ = try await selectVerified(change.mailbox)
                } catch is CancellationError {
                    try? store.releaseChange(change)
                    throw CancellationError()
                } catch SyncError.folderRenumbered {
                    // The reset already dropped this folder's queued changes.
                    result.rolledBack.append("\(Self.describe(change)) was not applied: the server reorganised \(change.mailbox).")
                    resync.insert(change.mailbox)
                    continue
                } catch {
                    // Nothing was sent (the folder could not even be opened, e.g. no connection):
                    // keep the change for the next flush instead of rolling it back.
                    let giveUp = change.attempts + 1 >= Self.maxSelectAttempts
                    try store.failChange(change, error: String(describing: error), giveUp: giveUp)
                    if giveUp {
                        try store.forgetModSeq(accountID: accountID, name: change.mailbox)
                        result.rolledBack.append("\(Self.describe(change)) failed: \(error)")
                        resync.insert(change.mailbox)
                        continue
                    }
                    result.willRetry += 1
                    break  // the connection is the problem; the rest waits too
                }
                do {
                    switch change.kind {
                    case .markSeen: try await session.setFlag(.seen, to: true, uids: uids)
                    case .markUnseen: try await session.setFlag(.seen, to: false, uids: uids)
                    case .flag: try await session.setFlag(.flagged, to: true, uids: uids)
                    case .unflag: try await session.setFlag(.flagged, to: false, uids: uids)
                    case .move: try await session.move(uids: uids, to: change.target ?? "")
                    case .expunge: try await session.deletePermanently(uids: uids)
                    }
                    try store.completeChange(change)
                    result.sent += 1
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    // A move may be half done after an error: never retried blindly. Flags and
                    // permanent deletes name exact UIDs and are safe to repeat.
                    let giveUp = change.kind == .move || change.attempts + 1 >= Self.maxFlagAttempts
                    try store.failChange(change, error: String(describing: error), giveUp: giveUp)
                    if giveUp {
                        // The server did not change, so CONDSTORE would not report the rolled-back
                        // messages: check every flag on the re-sync.
                        try store.forgetModSeq(accountID: accountID, name: change.mailbox)
                        result.rolledBack.append("\(Self.describe(change)) failed: \(error)")
                        resync.insert(change.mailbox)
                    } else {
                        result.willRetry += 1
                    }
                }
            }
        }
        for folder in resync {
            _ = try? await syncFolder(folder)
        }
        return result
    }

    static func describe(_ change: PendingChange) -> String {
        let n = change.uids.count
        let what = n == 1 ? "1 message" : "\(n) messages"
        switch change.kind {
        case .markSeen: return "Marking \(what) read"
        case .markUnseen: return "Marking \(what) unread"
        case .flag: return "Flagging \(what)"
        case .unflag: return "Unflagging \(what)"
        case .move: return "Moving \(what) to \(change.target ?? "?")"
        case .expunge: return "Deleting \(what) permanently"
        }
    }
}
