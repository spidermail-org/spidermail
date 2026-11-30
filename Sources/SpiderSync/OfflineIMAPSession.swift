import Foundation

/// An `IMAPSession` that cannot reach a server: every server call throws. It lets code that only
/// needs the store-side half of `AccountSyncer` (queueing outbox changes, saving drafts) reuse
/// that logic in a process that must never open a network connection (the MCP server).
public struct OfflineIMAPSession: IMAPSession {
    public struct Offline: Error, CustomStringConvertible {
        public var description: String { "This process has no connection to the mail server." }
    }

    public init() {}

    public func listFolders() async throws -> [RemoteFolder] { throw Offline() }
    public func select(_ folder: String) async throws -> FolderStatus { throw Offline() }
    public func fetchNewestHeaders(count: Int, messageCount: Int) async throws -> [RemoteHeader] { throw Offline() }
    public func fetchHeaders(uids: ClosedRange<UInt32>) async throws -> [RemoteHeader] { throw Offline() }
    public func fetchHeaders(uidList: [UInt32]) async throws -> [RemoteHeader] { throw Offline() }
    public func search(_ criteria: ServerSearch) async throws -> [UInt32] { throw Offline() }
    public func fetchFlags(uids: ClosedRange<UInt32>) async throws -> [RemoteFlags] { throw Offline() }
    public func fetchFlags(uids: ClosedRange<UInt32>, changedSince: UInt64) async throws -> [RemoteFlags] { throw Offline() }
    public func fetchRawMessage(uid: UInt32) async throws -> Data { throw Offline() }
    public func setFlag(_ flag: MailFlag, to value: Bool, uids: [UInt32]) async throws { throw Offline() }
    public func move(uids: [UInt32], to folder: String) async throws { throw Offline() }
    public func createFolder(_ name: String) async throws { throw Offline() }
    public func supportsUIDPlus() async -> Bool { false }
    public func deletePermanently(uids: [UInt32]) async throws { throw Offline() }
    public func appendDraft(_ message: OutgoingMessage, to folder: String) async throws -> UInt32? { throw Offline() }
    public func appendSentCopy(_ message: OutgoingMessage, to folder: String) async throws { throw Offline() }
    public func watch(folder: String) async throws -> FolderWatch { throw Offline() }
    public func disconnect() async {}
}
