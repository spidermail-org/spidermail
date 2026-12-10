// Added for spider-mail (not in upstream SwiftMail).
import Foundation
import NIO
import NIOIMAP
import NIOIMAPCore

/// `UID SEARCH [UID <set>] X-GM-RAW "<query>"`: Gmail's own search syntax over IMAP
/// (https://developers.google.com/workspace/gmail/imap/imap-extensions). swift-nio-imap has no
/// search key for it, so it goes out as a custom command; the answer is an ordinary `* SEARCH`.
struct GmailRawSearchCommand: IMAPTaggedCommand, Sendable {
    typealias ResultType = MessageIdentifierSet<UID>
    typealias HandlerType = SearchHandler<UID>

    let query: String
    let range: ClosedRange<UInt32>?
    var timeoutSeconds: Int { 60 }

    func validate() throws {
        guard !query.isEmpty else { throw IMAPError.invalidArgument("Gmail search query cannot be empty") }
        // The query is sent as an IMAP string (quoted or literal), which carries any byte but NUL
        // and, when quoted, no line breaks; refusing all control characters covers both.
        guard !query.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            throw IMAPError.invalidArgument("Gmail search query cannot contain control characters")
        }
    }

    func toTaggedCommand(tag: String) -> TaggedCommand {
        var payloads: [Command.CustomCommandPayload] = []
        if let range {
            payloads.append(.verbatim(ByteBuffer(string: "UID \(range.lowerBound):\(range.upperBound) ")))
        }
        payloads.append(.verbatim(ByteBuffer(string: "X-GM-RAW ")))
        payloads.append(.literal(ByteBuffer(string: query)))
        return TaggedCommand(tag: tag, command: .custom(name: "UID SEARCH", payloads: payloads))
    }
}

extension IMAPServer {
    /// Searches the selected mailbox with Gmail's search syntax (`X-GM-RAW`), optionally only
    /// within a UID range. Requires `X-GM-EXT-1`; gate calls on `supportsGmailExtensions`.
    public func gmailRawSearch(_ query: String, in range: ClosedRange<UInt32>? = nil) async throws -> MessageIdentifierSet<UID> {
        try await executeCommand(GmailRawSearchCommand(query: query, range: range))
    }
}
