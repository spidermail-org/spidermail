import Foundation
import IMAPCommands
import NIOCore
import NIOIMAP

/// Connection details for one IMAP account. The password comes from the Keychain in the app,
/// from the environment in the spike.
public struct IMAPAccount: Sendable {
    public var host: String
    public var port: UInt16
    public var useTLS: Bool
    public var username: String
    public var password: String

    public init(host: String, port: UInt16, useTLS: Bool, username: String, password: String) {
        self.host = host
        self.port = port
        self.useTLS = useTLS
        self.username = username
        self.password = password
    }
}

/// Envelope-level view of a message: enough for the message list and search index.
public struct EnvelopeSummary: Sendable, Equatable {
    public var uid: UInt32
    public var messageID: String?
    public var subject: String
    public var fromName: String
    public var fromAddress: String
    public var date: Date?
    public var preview: String
}

public enum SpiderIMAPError: Error, CustomStringConvertible {
    case serverRefused(String)

    public var description: String {
        switch self {
        case .serverRefused(let detail): "Server refused: \(detail)"
        }
    }
}

/// M0 spike client: one connection, log in, list mailboxes, fetch the newest envelopes.
/// The real sync engine (actor per account, UID/MODSEQ deltas, IDLE) is M1.
public struct IMAPSpikeClient: Sendable {
    public let account: IMAPAccount

    public init(account: IMAPAccount) { self.account = account }

    public struct Snapshot: Sendable {
        public var mailboxes: [String]
        public var capabilities: [String]
        public var envelopes: [EnvelopeSummary]
    }

    public func snapshot(mailbox: String = "INBOX", newest limit: Int = 20) async throws -> Snapshot {
        let configuration = IMAPConnection.Configuration(
            hostname: account.host, port: account.port, useTLS: account.useTLS, logging: .noLogging
        )
        return try await IMAPConnection.withConnection(configuration: configuration) { _, connection in
            try await connection.send(.login(username: account.username, password: account.password)) { _, responses in
                try check(try await responses.waitForCompletion(), "LOGIN")
            }

            var capabilities: [String] = []
            try await connection.send(.capability) { _, responses in
                try await responses.forEach { response in
                    if case .untagged(.capabilityData(let caps)) = response {
                        capabilities = caps.map { String($0) }
                    }
                }
            }

            var mailboxes: [String] = []
            try await connection.send(.list(nil, reference: MailboxName(ByteBuffer(string: "")), .mailbox(ByteBuffer(string: "*")))) { _, responses in
                try await responses.forEach { response in
                    if case .untagged(.mailboxData(.list(let info))) = response {
                        mailboxes.append(info.path.displayStringComponents().joined(separator: "/"))
                    }
                }
            }

            var exists = 0
            try await connection.send(.examine(MailboxName(ByteBuffer(string: mailbox)))) { _, responses in
                try await responses.forEach { response in
                    if case .untagged(.mailboxData(.exists(let n))) = response { exists = n }
                }
            }

            var envelopes: [EnvelopeSummary] = []
            if exists > 0 {
                let first = SequenceNumber(rawValue: UInt32(max(1, exists - limit + 1)))
                let last = SequenceNumber(rawValue: UInt32(exists))
                let range = MessageIdentifierSetNonEmpty(range: MessageIdentifierRange(first...last))
                var current = EnvelopeBuilder()
                try await connection.send(.fetch(.set(range), [.uid, .envelope], [])) { _, responses in
                    try await responses.forEach { response in
                        guard case .fetch(let part) = response else { return }
                        switch part {
                        case .start, .startUID:
                            current = EnvelopeBuilder()
                        case .simpleAttribute(let attribute):
                            current.apply(attribute)
                        case .finish:
                            if let summary = current.build() { envelopes.append(summary) }
                        default:
                            break
                        }
                    }
                }
            }

            try? await connection.send(.logout) { _, responses in _ = try await responses.waitForCompletion() }
            return Snapshot(
                mailboxes: mailboxes,
                capabilities: capabilities,
                envelopes: envelopes.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            )
        }
    }
}

private func check(_ tagged: TaggedResponse, _ command: String) throws {
    do { try tagged.checkOK() } catch { throw SpiderIMAPError.serverRefused("\(command): \(tagged.state)") }
}

private struct EnvelopeBuilder {
    var uid: UInt32?
    var envelope: Envelope?

    mutating func apply(_ attribute: MessageAttribute) {
        switch attribute {
        case .uid(let value): uid = value.rawValue
        case .envelope(let value): envelope = value
        default: break
        }
    }

    func build() -> EnvelopeSummary? {
        guard let uid else { return nil }
        let from = envelope?.from.first.flatMap { element -> EmailAddress? in
            if case .singleAddress(let address) = element { return address }
            return nil
        }
        let mailbox = from?.mailbox.map { String(buffer: $0) } ?? ""
        let host = from?.host.map { String(buffer: $0) } ?? ""
        return EnvelopeSummary(
            uid: uid,
            messageID: envelope?.messageID.map { String($0) },
            subject: envelope?.subject.map { MIMEHeader.decode(String(buffer: $0)) } ?? "",
            fromName: from?.personName.map { MIMEHeader.decode(String(buffer: $0)) } ?? "",
            fromAddress: host.isEmpty ? mailbox : "\(mailbox)@\(host)",
            date: envelope?.date.flatMap { MIMEHeader.parseDate(String($0)) },
            preview: ""
        )
    }
}
