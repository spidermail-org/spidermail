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
/// Whether a message's remote images load on their own when it is opened.
public enum ImagePolicy: Equatable, Sendable {
    /// Stay blocked until Load Images.
    case blocked
    /// Load: the sender is on the user's list and the message is authenticated as theirs.
    case loadForSender
    /// Load: the user chose "verified senders" and the message is authenticated.
    case loadVerified
    /// Blocked, and worth saying why: the sender is on the list but this message is not authenticated.
    case senderNotVerified

    /// A message that is not authenticated never loads on its own, whatever the settings.
    public static func decide(senderAllowed: Bool, loadVerified: Bool, authenticated: Bool) -> ImagePolicy {
        if authenticated {
            return senderAllowed ? .loadForSender : (loadVerified ? .loadVerified : .blocked)
        }
        return senderAllowed ? .senderNotVerified : .blocked
    }
}

public enum SenderVerification {
    public static func isAuthenticated(rawMessage: Data, fromAddress: String) -> Bool {
        guard let domain = fromAddress.split(separator: "@").last.map({ $0.lowercased() }), !domain.isEmpty,
              let header = topmostAuthenticationResults(rawMessage)
        else { return false }
        let results = parse(header)
        // DMARC pass, stated for the From domain.
        if results.contains(where: { $0.method == "dmarc" && $0.result == "pass" && $0.properties["header.from"].map { aligned($0, domain) } == true }) {
            return true
        }
        // Without a DMARC verdict: a passing DKIM signature from the From domain (or its parent).
        guard !results.contains(where: { $0.method == "dmarc" }) else { return false }
        return results.contains { r in
            guard r.method == "dkim", r.result == "pass" else { return false }
            let signer = r.properties["header.d"] ?? r.properties["header.i"].map { String($0.split(separator: "@").last ?? "") }
            return signer.map { aligned($0, domain) } == true
        }
    }

    /// What the receiving server recorded about where a message came from, for the reader's
    /// details: the domain it was sent through (SPF pass), the domain that signed it (DKIM
    /// pass) and the server that did the checking. Read from the topmost Authentication-Results
    /// only, with the same parser as `isAuthenticated`; nil where that header gives no pass.
    /// Same limit as there: a server that adds no such header leaves the sender's own on top.
    public struct Origin: Equatable, Sendable {
        public var mailedBy: String?
        public var signedBy: String?
        public var checkedBy: String?
    }

    public static func origin(rawMessage: Data) -> Origin {
        guard let header = topmostAuthenticationResults(rawMessage) else { return Origin() }
        let results = parse(header)
        func domain(_ value: String?) -> String? {
            guard let d = value?.split(separator: "@").last.map(String.init), d.contains(".") else { return nil }
            return d
        }
        let spf = results.first { $0.method == "spf" && $0.result == "pass" }
        let dkim = results.first { $0.method == "dkim" && $0.result == "pass" }
        // The authserv-id: the first token of the first section, through the same reader.
        let checker = parse("x; id=" + (header.split(separator: ";").first.map(String.init) ?? "")).first?.result
        return Origin(mailedBy: domain(spf?.properties["smtp.mailfrom"]),
                      signedBy: domain(dkim?.properties["header.d"] ?? dkim?.properties["header.i"]),
                      checkedBy: checker.flatMap { $0.contains(".") ? $0 : nil })
    }

    struct MethodResult: Equatable {
        var method: String
        var result: String
        var properties: [String: String]
    }

    /// Reads the header the way RFC 8601 defines it: `authserv-id; method=result prop=value ...; ...`,
    /// with comments dropped and quoted strings kept whole. Searching the text for "dmarc=pass"
    /// is not enough: a sender controls text that providers echo into this header (the envelope
    /// address, comments), and could plant the words there.
    static func parse(_ header: String) -> [MethodResult] {
        var sections: [[String]] = [[]]
        var token = ""
        var depth = 0
        var quoted = false
        var escaped = false
        func endToken() {
            if !token.isEmpty { sections[sections.count - 1].append(token); token = "" }
        }
        for c in header {
            if escaped { escaped = false; if depth == 0 { token.append(c) }; continue }
            if c == "\\", quoted || depth > 0 { escaped = true; continue }
            if depth > 0 {
                if c == "(" { depth += 1 } else if c == ")" { depth -= 1 }
                continue
            }
            if quoted {
                if c == "\"" { quoted = false } else { token.append(c) }
                continue
            }
            switch c {
            case "\"": quoted = true
            case "(": endToken(); depth = 1
            case ";": endToken(); sections.append([])
            case " ", "\t", "\r", "\n": endToken()
            case "=": endToken(); sections[sections.count - 1].append("=")
            default: token.append(c)
            }
        }
        endToken()
        // An unclosed comment or quote: the rest was swallowed above, which is the safe reading.
        var out: [MethodResult] = []
        for tokens in sections.dropFirst() {  // the first section is the authserv-id
            // Rebuild "key = value" triples; anything else is not part of the grammar.
            var pairs: [(String, String)] = []
            var i = 0
            while i + 2 < tokens.count {
                if tokens[i + 1] == "=", tokens[i] != "=", tokens[i + 2] != "=" {
                    pairs.append((tokens[i].lowercased(), tokens[i + 2].lowercased()))
                    i += 3
                } else {
                    i += 1
                }
            }
            guard let first = pairs.first, tokens.count >= 3, tokens[0].lowercased() == first.0, tokens[1] == "=" else { continue }
            var properties: [String: String] = [:]
            for (key, value) in pairs.dropFirst() where properties[key] == nil {
                properties[key] = value.trimmingCharacters(in: CharacterSet(charactersIn: "<>@"))
            }
            // "dkim/1" style versions are part of the method name.
            out.append(MethodResult(method: String(first.0.split(separator: "/").first ?? ""), result: first.1, properties: properties))
        }
        return out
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

    /// Relaxed alignment (RFC 7489): same domain, or one is a subdomain of the other.
    static func aligned(_ a: String, _ b: String) -> Bool {
        let a = a.lowercased(), b = b.lowercased()
        guard a.contains("."), b.contains(".") else { return false }  // never a bare TLD
        return a == b || a.hasSuffix("." + b) || b.hasSuffix("." + a)
    }
}
