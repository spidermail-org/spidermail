import Foundation

/// An email address with an optional display name.
public struct MailAddress: Codable, Sendable, Hashable {
    public var name: String?
    public var address: String

    public init(name: String? = nil, address: String) {
        self.name = name?.isEmpty == true ? nil : name
        self.address = address.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "Elin Lindqvist <elin@x.example>" or the bare address.
    public var display: String { name.map { "\($0) <\(address)>" } ?? address }

    /// Parses a comma/semicolon separated list as people type it: bare addresses or
    /// "Name <address>". Entries without an "@" are dropped.
    public static func parseList(_ text: String) -> [MailAddress] {
        text.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\n" }).compactMap { raw in
            let item = raw.trimmingCharacters(in: .whitespaces)
            if let open = item.lastIndex(of: "<"), let close = item.lastIndex(of: ">"), open < close {
                let address = String(item[item.index(after: open)..<close])
                let name = item[..<open].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
                return address.contains("@") ? MailAddress(name: name, address: address) : nil
            }
            return item.contains("@") ? MailAddress(address: item) : nil
        }
    }

    public static func formatList(_ list: [MailAddress]) -> String { list.map(\.display).joined(separator: ", ") }
}

public struct OutgoingAttachment: Codable, Sendable, Equatable {
    public var filename: String
    public var mimeType: String
    public var data: Data

    public init(filename: String, mimeType: String, data: Data) {
        self.filename = filename
        self.mimeType = mimeType
        self.data = data
    }
}

/// A message being written or waiting to be sent. Persisted as JSON in the encrypted store
/// (drafts and the outgoing queue), so it survives quitting and crashes.
public struct OutgoingMessage: Codable, Sendable, Equatable {
    public var from: MailAddress
    public var to: [MailAddress]
    public var cc: [MailAddress]
    public var bcc: [MailAddress]
    public var subject: String
    public var text: String
    public var attachments: [OutgoingAttachment]
    /// Threading: the Message-ID being replied to, and the chain before it.
    public var inReplyTo: String?
    public var references: [String]
    /// Fixed when the message is created, so a retried send and the Sent copy share it.
    public var messageID: String
    /// Formatting, when there is any. `text` always holds the plain version; HTML is generated
    /// from this alone (`RichText.html`). nil = plain text message (and every draft from before).
    public var rich: RichText?

    /// The HTML part to send, or nil to send plain text only.
    public var htmlBody: String? { rich.flatMap { $0.isPlain ? nil : $0.html } }

    public init(
        from: MailAddress, to: [MailAddress] = [], cc: [MailAddress] = [], bcc: [MailAddress] = [],
        subject: String = "", text: String = "", attachments: [OutgoingAttachment] = [],
        inReplyTo: String? = nil, references: [String] = [], messageID: String? = nil
    ) {
        self.from = from
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.subject = subject
        self.text = text
        self.attachments = attachments
        self.inReplyTo = inReplyTo
        self.references = references
        self.messageID = messageID ?? Self.newMessageID(for: from.address)
    }

    public var allRecipients: [MailAddress] { to + cc + bcc }

    /// `<random@sender-domain>`: no hostname or other machine detail leaks into the header.
    public static func newMessageID(for address: String) -> String {
        let domain = address.split(separator: "@").last.map(String.init) ?? "localhost"
        return "<\(UUID().uuidString.lowercased())@\(domain)>"
    }

    public func encoded() throws -> Data { try JSONEncoder().encode(self) }
    public static func decoded(_ data: Data) throws -> OutgoingMessage { try JSONDecoder().decode(Self.self, from: data) }
}

/// Why a send failed, and whether trying again is safe.
public enum SendFailure: Error, Equatable, Sendable, CustomStringConvertible {
    /// Nothing was accepted; trying again later is safe.
    case retryable(String)
    /// The server refused this message (bad address, too large, sign-in rejected).
    case permanent(String)
    /// The server may or may not have accepted it; sending again could deliver it twice.
    case unsafeToRetry(String)

    public var description: String {
        switch self {
        case .retryable(let s), .permanent(let s), .unsafeToRetry(let s): s
        }
    }
}

/// Sends one message over SMTP. Implementations throw `SendFailure`.
public protocol SMTPTransport: Sendable {
    func send(_ message: OutgoingMessage) async throws
}
