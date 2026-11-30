import Foundation

/// Minimal header helpers for the M0 spike: RFC 2047 encoded-words and RFC 5322 dates.
/// The full MIME parser (bodies, multipart, charsets) is an open M0 decision.
public enum MIMEHeader {
    // Regex is not Sendable, but these values are never mutated after initialisation.
    nonisolated(unsafe) private static let encodedWord = try! Regex(#"=\?([^?]+)\?([BbQq])\?([^?]*)\?="#)
    nonisolated(unsafe) private static let whitespaceBetweenWords = try! Regex(#"(\?=)\s+(=\?)"#)

    /// Decodes `=?UTF-8?B?...?=` / `=?ISO-8859-1?Q?...?=` words; leaves other text alone.
    public static func decode(_ raw: String) -> String {
        // Whitespace between two adjacent encoded words is not part of the text (RFC 2047 §6.2).
        let joined = raw.replacing(whitespaceBetweenWords) { "\($0.output[1].substring ?? "")\($0.output[2].substring ?? "")" }
        return joined.replacing(encodedWord) { match in
            let charset = String(match.output[1].substring ?? "utf-8")
            let mode = (match.output[2].substring ?? "B").uppercased()
            let text = String(match.output[3].substring ?? "")
            let bytes: Data?
            if mode == "B" {
                bytes = Data(base64Encoded: paddedBase64(text))
            } else {
                bytes = quotedPrintableHeader(text)
            }
            guard let bytes, let string = String(data: bytes, encoding: encoding(for: charset)) else {
                return String(match.output[0].substring ?? "")
            }
            return string
        }
    }

    static func paddedBase64(_ s: String) -> String {
        let r = s.count % 4
        return r == 0 ? s : s + String(repeating: "=", count: 4 - r)
    }

    static func quotedPrintableHeader(_ s: String) -> Data? {
        var out = Data()
        var it = Array(s.utf8)[...]
        while let c = it.popFirst() {
            if c == UInt8(ascii: "_") {
                out.append(0x20)
            } else if c == UInt8(ascii: "="), it.count >= 2,
                      let byte = UInt8(String(decoding: it.prefix(2), as: UTF8.self), radix: 16) {
                out.append(byte)
                it = it.dropFirst(2)
            } else {
                out.append(c)
            }
        }
        return out
    }

    static func encoding(for charset: String) -> String.Encoding {
        let cf = CFStringConvertIANACharSetNameToEncoding(charset.lowercased() as CFString)
        guard cf != kCFStringEncodingInvalidId else { return .utf8 }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }

    private static let dateFormats = [
        "EEE, d MMM yyyy HH:mm:ss Z",
        "d MMM yyyy HH:mm:ss Z",
        "EEE, d MMM yyyy HH:mm Z",
        "EEE, d MMM yyyy HH:mm:ss zzz",
    ]

    /// Parses RFC 5322 dates, ignoring a trailing "(UTC)"-style comment.
    public static func parseDate(_ raw: String) -> Date? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let paren = s.firstIndex(of: "(") { s = String(s[..<paren]).trimmingCharacters(in: .whitespaces) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in dateFormats {
            formatter.dateFormat = format
            if let date = formatter.date(from: s) { return date }
        }
        return nil
    }
}
