import Foundation
import SwiftMail

/// An image embedded in the message itself, referenced from HTML as `cid:<content-id>`.
public struct InlineImage: Sendable, Equatable {
    public var mimeType: String
    public var data: Data
}

public enum InlineImages {
    /// Images in the raw message that have a Content-ID, keyed by that ID without angle brackets.
    /// SVG is excluded: it can carry script, and inline raster images cover real-world mail.
    public static func extract(fromRaw raw: Data) -> [String: InlineImage] {
        guard let message = try? EMLParser.parse(raw) else { return [:] }
        var images: [String: InlineImage] = [:]
        for part in message.parts {
            guard let id = part.contentId?.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")), !id.isEmpty else { continue }
            let type = part.contentType.lowercased()
            guard type.hasPrefix("image/"), !type.contains("svg"), let data = part.decodedData() else { continue }
            images[id] = InlineImage(mimeType: type, data: data)
        }
        return images
    }

    /// The Content-ID a `cid:` URL refers to (percent-decoded, per RFC 2392).
    public static func contentID(from url: URL) -> String? {
        guard url.scheme?.lowercased() == "cid" else { return nil }
        let rest = url.absoluteString.dropFirst("cid:".count)
        return String(rest).removingPercentEncoding ?? String(rest)
    }
}
