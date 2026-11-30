import Foundation

/// Splits a plain-text reply into what the sender wrote and the quoted history below it,
/// so a conversation view can show each message's own words and fold the rest away.
public enum QuotedText {
    public struct Split: Equatable, Sendable {
        /// The new text, trimmed. Never empty if the message had any text.
        public var body: String
        /// The quoted history (attribution line included), or nil if there was none.
        public var quoted: String?

        public init(body: String, quoted: String?) {
            self.body = body
            self.quoted = quoted
        }
    }

    // Attribution lines that introduce a quote. Matched case-insensitively on one line, or two
    // lines joined (clients often wrap "On …, X <x@y>\nwrote:").
    nonisolated(unsafe) static let attribution = try! Regex(
        #"(?i)^\s*(on\s.+\swrote:|am\s.+\sschrieb.*:|le\s.+\sa\s+écrit\s*:|el\s.+\sescribió\s*:|op\s.+\sschreef.*:)\s*$"#)
    nonisolated(unsafe) static let outlookHeader = try! Regex(#"(?i)^\s*(-{2,}\s*original message\s*-{2,}|from:\s.+)$"#)
    nonisolated(unsafe) static let forwarded = try! Regex(#"(?i)^\s*-{2,}\s*(forwarded message|begin forwarded message)"#)

    public static func split(_ text: String) -> Split {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var cut: Int?
        for (i, line) in lines.enumerated() {
            if line.firstMatch(of: forwarded) != nil { break }  // forwards keep everything
            let joined = i + 1 < lines.count ? line + " " + lines[i + 1] : line
            if line.firstMatch(of: attribution) != nil || (line.lowercased().hasPrefix("on ") && joined.firstMatch(of: attribution) != nil) {
                cut = i; break
            }
            if line.firstMatch(of: outlookHeader) != nil, Self.looksLikeOutlookBlock(lines, from: i) { cut = i; break }
            // A run of ">" lines that continues to the end (ignoring blanks) is a bottom quote.
            if line.hasPrefix(">"), lines[i...].allSatisfy({ $0.hasPrefix(">") || $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                cut = i; break
            }
        }
        guard let cut else { return Split(body: text.trimmingCharacters(in: .whitespacesAndNewlines), quoted: nil) }
        let body = lines[..<cut].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let quoted = lines[cut...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        // Top-quoting with nothing above it: show the whole thing rather than an empty bubble.
        if body.isEmpty { return Split(body: text.trimmingCharacters(in: .whitespacesAndNewlines), quoted: nil) }
        return Split(body: body, quoted: quoted.isEmpty ? nil : quoted)
    }

    /// "From:" alone is too common in prose; require Sent/Date and Subject within a few lines.
    static func looksLikeOutlookBlock(_ lines: [String], from i: Int) -> Bool {
        if lines[i].lowercased().contains("original message") { return true }
        let window = lines[i..<min(i + 6, lines.count)].map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        return window.contains { $0.hasPrefix("sent:") || $0.hasPrefix("date:") } && window.contains { $0.hasPrefix("subject:") }
    }
}
