import Foundation
import SpiderPrivacy
import dnssd

/// Looks up a sender's verified brand logo (BIMI): one DNS question for the domain's record,
/// then one download of its mark certificate, which carries the logo. Off unless the user turns
/// it on; asked once per sender domain, never per message; both steps go in the ledger.
/// `MarkCertificate` decides whether the logo may be shown.
public struct BrandLogoFetcher: Sendable {
    let ledger: NetworkLedger?
    let http: LedgeredHTTP
    let resolve: @Sendable (String) async -> [String]

    public init(ledger: NetworkLedger?, http: LedgeredHTTP? = nil,
                resolve: @escaping @Sendable (String) async -> [String] = DNSText.records(for:)) {
        self.ledger = ledger
        self.http = http ?? LedgeredHTTP(ledger: ledger, timeout: 15)
        self.resolve = resolve
    }

    /// The names to ask about: the domain itself, then its parents down to two labels
    /// ("mail.shop.example" -> "shop.example"). At most three questions.
    static func candidates(for domain: String) -> [String] {
        var labels = domain.lowercased().split(separator: ".").map(String.init)
        var out: [String] = []
        while labels.count >= 2, out.count < 3 {
            out.append(labels.joined(separator: "."))
            labels.removeFirst()
        }
        return out
    }

    /// The logo as SVG, or nil when the domain publishes none that passes the checks.
    public func logoSVG(for domain: String, at date: Date = Date()) async -> Data? {
        for name in Self.candidates(for: domain) {
            ledger?.record(.logo, host: "dns", port: 53, encrypted: false, accountID: nil,
                           detail: "Logo record of \(name), asked through this Mac's DNS")
            let records = await resolve("default._bimi." + name)
            guard let url = records.lazy.compactMap(MarkCertificate.certificateURL(inRecord:)).first else { continue }
            var request = URLRequest(url: url)
            request.setValue("Spider Mail", forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await http.send(request, kind: .logo, detail: "Mark certificate of \(name)"),
                  response.statusCode == 200 else { return nil }
            return try? MarkCertificate.logoSVG(pem: data, domain: name, at: date)
        }
        return nil
    }
}

/// TXT records through the system resolver (the same one that finds the mail server).
public enum DNSText {
    private final class Query: @unchecked Sendable {
        // Touched only on `queue`.
        var ref: DNSServiceRef?
        var records: [String] = []
        var continuation: CheckedContinuation<[String], Never>?

        func finish() {
            guard let continuation else { return }
            self.continuation = nil
            if let ref { DNSServiceRefDeallocate(ref) }
            ref = nil
            continuation.resume(returning: records)
            Unmanaged.passUnretained(self).release()  // the reference the C callback held
        }
    }

    private static let queue = DispatchQueue(label: "spider-mail.dns-text")

    public static func records(for name: String) async -> [String] {
        await withCheckedContinuation { continuation in
            queue.async {
                let query = Query()
                query.continuation = continuation
                let context = Unmanaged.passRetained(query).toOpaque()
                let callback: DNSServiceQueryRecordReply = { _, flags, _, error, _, _, _, length, data, _, context in
                    guard let context else { return }
                    let query = Unmanaged<Query>.fromOpaque(context).takeUnretainedValue()
                    guard error == kDNSServiceErr_NoError, let data, length > 0 else { query.finish(); return }
                    // One record: length-prefixed strings, to be read as one text.
                    let bytes = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: Int(length))
                    var text = "", i = 0
                    while i < bytes.count {
                        let n = Int(bytes[i])
                        guard i + 1 + n <= bytes.count else { break }
                        text += String(decoding: bytes[(i + 1)..<(i + 1 + n)], as: UTF8.self)
                        i += 1 + n
                    }
                    query.records.append(text)
                    if flags & kDNSServiceFlagsMoreComing == 0 { query.finish() }
                }
                var ref: DNSServiceRef?
                let flags = kDNSServiceFlagsTimeout | kDNSServiceFlagsReturnIntermediates
                let status = DNSServiceQueryRecord(&ref, flags, 0, name, UInt16(kDNSServiceType_TXT), UInt16(kDNSServiceClass_IN),
                                                   callback, context)
                guard status == kDNSServiceErr_NoError, let ref else { query.finish(); return }
                query.ref = ref
                DNSServiceSetDispatchQueue(ref, queue)
                queue.asyncAfter(deadline: .now() + 6) { query.finish() }  // no answer: give up
            }
        }
    }
}
