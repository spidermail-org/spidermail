import CryptoKit
import Foundation
import Security

/// A sender's brand logo, taken from its Verified Mark Certificate (BIMI). No I/O here: the
/// caller fetches the certificate; this decides whether its logo may be shown.
///
/// The logo is read from inside the certificate, never from the `l=` address of the DNS record:
/// a certificate authority checked that logo against a registered trademark before signing it,
/// while the `l=` file is whatever the domain's owner uploaded. Without this check a look-alike
/// domain could show a bank's logo beside its mail.
public enum MarkCertificate {
    public enum Failure: Error, Equatable {
        case unreadable, untrustedRoot, invalidChain, wrongDomain, noLogo, unsafeLogo
    }

    /// SHA-256 of the root certificates (DER) that mark certificates must chain to. Pinned: the
    /// Mac's own trust store has no mark roots. Certificates from other authorities are refused
    /// until their root is added here.
    /// - DigiCert Verified Mark Root CA: read on 2026-12-11 from the chains published by three
    ///   unrelated senders (duolingo.com, apple.com, linkedin.com); all three carried this root.
    static let trustedRoots: Set<String> = ["504386c9ee8932fecc95fade427f69c3e2534b7310489e300fee448e33c46b42"]

    static let maxCertificateBytes = 200_000
    static let maxLogoBytes = 256_000

    /// The certificate address (`a=`) of a BIMI record, if it is a usable https address.
    public static func certificateURL(inRecord txt: String) -> URL? {
        var fields: [String: String] = [:]
        for part in txt.split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if pair.count == 2, fields[pair[0].lowercased()] == nil { fields[pair[0].lowercased()] = pair[1] }
        }
        guard fields["v"]?.lowercased() == "bimi1", let a = fields["a"], let url = URL(string: a),
              url.scheme?.lowercased() == "https", let host = url.host, host.contains(".") else { return nil }
        return url
    }

    /// The SVG logo inside a mark certificate, once the chain is valid at `date`, ends in a pinned
    /// root, and the certificate names `domain` (or a parent of it).
    public static func logoSVG(pem: Data, domain: String, at date: Date = Date()) throws -> Data {
        guard pem.count <= maxCertificateBytes else { throw Failure.unreadable }
        let ders = certificates(inPEM: pem)
        let certs = ders.compactMap { SecCertificateCreateWithData(nil, $0 as CFData) }
        guard let leaf = certs.first, certs.count == ders.count, certs.count >= 2 else { throw Failure.unreadable }
        guard let rootIndex = ders.firstIndex(where: { trustedRoots.contains(sha256Hex($0)) }) else { throw Failure.untrustedRoot }

        var trust: SecTrust?
        guard SecTrustCreateWithCertificates(certs as CFArray, SecPolicyCreateBasicX509(), &trust) == errSecSuccess, let trust
        else { throw Failure.invalidChain }
        SecTrustSetAnchorCertificates(trust, [certs[rootIndex]] as CFArray)
        SecTrustSetAnchorCertificatesOnly(trust, true)
        SecTrustSetNetworkFetchAllowed(trust, false)  // never fetch missing certificates or revocation lists
        SecTrustSetVerifyDate(trust, date as CFDate)
        guard SecTrustEvaluateWithError(trust, nil) else { throw Failure.invalidChain }

        let wanted = domain.lowercased()
        guard dnsNames(of: leaf).contains(where: { wanted == $0 || wanted.hasSuffix("." + $0) }) else { throw Failure.wrongDomain }

        guard let svg = embeddedSVG(inDER: ders[0]) else { throw Failure.noLogo }
        guard isSafeSVG(svg) else { throw Failure.unsafeLogo }
        return svg
    }

    // MARK: Pieces

    static func certificates(inPEM pem: Data) -> [Data] {
        let text = String(decoding: pem, as: UTF8.self)
        var out: [Data] = []
        for block in text.components(separatedBy: "-----BEGIN CERTIFICATE-----").dropFirst() {
            guard let body = block.components(separatedBy: "-----END CERTIFICATE-----").first,
                  let der = Data(base64Encoded: body, options: .ignoreUnknownCharacters), !der.isEmpty else { continue }
            out.append(der)
        }
        return out
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func dnsNames(of certificate: SecCertificate) -> [String] {
        guard let values = SecCertificateCopyValues(certificate, [kSecOIDSubjectAltName] as CFArray, nil) as? [CFString: Any],
              let san = values[kSecOIDSubjectAltName] as? [CFString: Any],
              let entries = san[kSecPropertyKeyValue] as? [[CFString: Any]] else { return [] }
        return entries.compactMap { entry in
            guard (entry[kSecPropertyKeyLabel] as? String) == "DNS Name", let name = entry[kSecPropertyKeyValue] as? String,
                  name.contains("."), !name.contains("*") else { return nil }
            return name.lowercased()
        }
    }

    /// The logotype extension holds the image as a `data:` address in one IA5String. Its DER
    /// length (which precedes it) says where it ends; guessing from the characters would run on
    /// into the bytes that follow.
    static func embeddedSVG(inDER der: Data) -> Data? {
        let bytes = [UInt8](der)
        let marker = Array("data:image/svg+xml".utf8)
        guard let start = firstIndex(of: marker, in: bytes), start >= 4 else { return nil }
        let length: Int
        if bytes[start - 4] == 0x16, bytes[start - 3] == 0x82 {
            length = Int(bytes[start - 2]) << 8 | Int(bytes[start - 1])
        } else if bytes[start - 3] == 0x16, bytes[start - 2] == 0x81 {
            length = Int(bytes[start - 1])
        } else if bytes[start - 2] == 0x16, bytes[start - 1] < 0x80 {
            length = Int(bytes[start - 1])
        } else {
            return nil
        }
        guard length > marker.count, start + length <= bytes.count else { return nil }
        let uri = bytes[start..<(start + length)]
        guard let comma = uri.firstIndex(of: UInt8(ascii: ",")),
              String(decoding: uri[..<comma], as: UTF8.self).hasSuffix(";base64"),
              let packed = Data(base64Encoded: Data(uri[(comma + 1)...])) else { return nil }
        let svg = packed.starts(with: [0x1f, 0x8b]) ? gunzip(packed) : packed
        guard let svg, !svg.isEmpty, svg.count <= maxLogoBytes else { return nil }
        return svg
    }

    static func firstIndex(of needle: [UInt8], in haystack: [UInt8]) -> Int? {
        guard !needle.isEmpty, haystack.count >= needle.count else { return nil }
        for i in 0...(haystack.count - needle.count) where haystack[i] == needle[0] {
            if haystack[i..<(i + needle.count)].elementsEqual(needle) { return i }
        }
        return nil
    }

    /// gzip (RFC 1952): a header, raw deflate data, an 8-byte trailer.
    static func gunzip(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count > 18, bytes[2] == 8 else { return nil }
        let flags = bytes[3]
        var i = 10
        if flags & 4 != 0 { guard i + 2 <= bytes.count else { return nil }; i += 2 + Int(bytes[i]) + Int(bytes[i + 1]) << 8 }
        for flag in [UInt8(8), 16] where flags & flag != 0 {  // file name, comment: zero-terminated
            while i < bytes.count, bytes[i] != 0 { i += 1 }
            i += 1
        }
        if flags & 2 != 0 { i += 2 }
        guard i < bytes.count - 8 else { return nil }
        let deflated = Data(bytes[i..<(bytes.count - 8)])
        return try? (deflated as NSData).decompressed(using: .zlib) as Data
    }

    /// Mark certificates carry "SVG Tiny PS", which has no scripts, no outside references and no
    /// animation. The authority checks that; this checks it again before anything is drawn.
    public static func isSafeSVG(_ data: Data) -> Bool {
        guard data.count <= maxLogoBytes, let text = String(data: data, encoding: .utf8)?.lowercased()
                ?? String(data: data, encoding: .isoLatin1)?.lowercased(), text.contains("<svg") else { return false }
        let banned = ["<script", "<foreignobject", "<image", "<iframe", "<!entity", "javascript:", "<animate", "<set",
                      "<audio", "<video", "<a ", "<a>", "@import", "<use", "<feimage", "<link", "<object", "<embed"]
        if banned.contains(where: text.contains) { return false }
        // Any reference must point inside the file ("#id").
        for key in ["href", "src"] {
            var rest = text[...]
            while let found = rest.range(of: key) {
                rest = rest[found.upperBound...]
                let after = rest.drop { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "\r" }
                guard after.first == "=" else { continue }
                let value = after.dropFirst().drop { $0 == " " || $0 == "\"" || $0 == "'" }
                if value.first != "#" { return false }
            }
        }
        var rest = text[...]
        while let found = rest.range(of: "url(") {
            rest = rest[found.upperBound...]
            if rest.drop(while: { $0 == " " || $0 == "\"" || $0 == "'" }).first != "#" { return false }
        }
        // Event handlers: an attribute that starts with "on".
        return text.range(of: #"\son[a-z]+\s*="#, options: .regularExpression) == nil
    }
}
