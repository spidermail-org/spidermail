import Foundation

/// Whether a message really comes from the domain in its From address, as judged by the
/// receiving mail provider.
///
/// Used to decide if "always load images from this sender" may apply: a From line is trivially
/// forged, so without this anyone could get tracking images loaded by pretending to be a sender
/// you trust. Providers (Gmail, Outlook, iCloud, Fastmail, Yahoo) check SPF/DKIM/DMARC on arrival
/// and prepend an Authentication-Results header (RFC 8601). Only the topmost one is read: it is
/// the receiving provider's, while any lower ones came with the message and prove nothing.
///
/// Known limit: a server that adds no Authentication-Results leaves the sender's own (possibly
/// forged) header on top. Mainstream providers all add one.
public enum SenderVerification {
    public static func isAuthenticated(rawMessage: Data, fromAddress: String) -> Bool {
        guard let domain = fromAddress.split(separator: "@").last.map({ $0.lowercased() }), !domain.isEmpty,
              let result = topmostAuthenticationResults(rawMessage)?.lowercased()
        else { return false }
        // DMARC pass for the From domain covers alignment by definition.
        if result.contains("dmarc=pass") {
            if let from = value(of: "header.from", in: result) { return aligned(from, domain) }
            return true
        }
        // Without a DMARC verdict: a passing DKIM signature from the From domain (or its parent).
        for clause in result.components(separatedBy: ";") where clause.contains("dkim=pass") {
            if let d = value(of: "header.d", in: clause) ?? value(of: "header.i", in: clause).map({ String($0.split(separator: "@").last ?? "") }),
               aligned(d, domain) {
                return true
            }
        }
        return false
    }

    /// The first Authentication-Results header of the top-level header block, unfolded.
    static func topmostAuthenticationResults(_ raw: Data) -> String? {
        let text = String(decoding: raw.prefix(256 * 1024), as: UTF8.self)
        var lines: [String] = []
        // Split on "\n" as text (Foundation), not as a Swift Character: "\r\n" is one Character,
        // so a Character split would never separate CRLF lines.
        for line in text.components(separatedBy: "\n") {
            let l = line.hasSuffix("\r") ? String(line.dropLast()) : line
            if l.isEmpty { break }  // end of the header block
            if let first = l.first, first == " " || first == "\t", !lines.isEmpty {
                lines[lines.count - 1] += " " + l.trimmingCharacters(in: .whitespaces)
            } else {
                lines.append(l)
            }
        }
        return lines.first { $0.lowercased().hasPrefix("authentication-results:") }
            .map { String($0.dropFirst("authentication-results:".count)) }
    }

    static func value(of key: String, in text: String) -> String? {
        guard let range = text.range(of: key + "=") else { return nil }
        let rest = text[range.upperBound...]
        let value = rest.prefix { !$0.isWhitespace && $0 != ";" && $0 != ")" }
        return value.isEmpty ? nil : String(value).trimmingCharacters(in: CharacterSet(charactersIn: "\"<>@"))
    }

    /// Relaxed alignment (RFC 7489): same domain, or one is a subdomain of the other.
    static func aligned(_ a: String, _ b: String) -> Bool {
        let a = a.lowercased(), b = b.lowercased()
        guard a.contains("."), b.contains(".") else { return false }  // never a bare TLD
        return a == b || a.hasSuffix("." + b) || b.hasSuffix("." + a)
    }
}
