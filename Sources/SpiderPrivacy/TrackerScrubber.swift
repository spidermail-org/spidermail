import Foundation

/// Removes tracking pixels from an HTML email body before it is rendered.
///
/// M0 spike: works on `<img>` tags with a regex. That is enough to measure the approach
/// against real mail, but a real HTML parser (decision pending) should replace it before
/// the privacy pipeline ships, because regex HTML handling has edge cases (comments,
/// `>` inside attribute values, `<picture>`/CSS backgrounds).
public struct TrackerScrubber: Sendable {
    public var knownTrackerHosts: [String]

    public init(knownTrackerHosts: [String] = TrackerScrubber.seedTrackerHosts) {
        self.knownTrackerHosts = knownTrackerHosts
    }

    /// Seed list of open-tracking hosts (host suffixes). UNVERIFIED: written from memory in M0,
    /// to be checked against real newsletters in the test corpus. Heuristics below catch
    /// unknown trackers regardless.
    public static let seedTrackerHosts: [String] = [
        "list-manage.com",          // Mailchimp
        "mandrillapp.com",          // Mailchimp transactional
        "ct.sendgrid.net",          // SendGrid
        "hubspotemail.net", "hubspotlinks.com", "hs-analytics.net",
        "mailtrack.io",
        "sparkpostmail.com",
        "track.customer.io",
        "klaviyomail.com",
        "pstmrk.it",                // Postmark
        "awstrack.me",              // Amazon SES
        "mailfoogae.appspot.com",   // Streak
        "t.yesware.com",
        "r.superhuman.com",
        "createsend1.com", "cmail19.com", "cmail20.com",  // Campaign Monitor
        "rs6.net",                  // Constant Contact
        "google-analytics.com",
    ]

    public struct Removal: Equatable, Sendable {
        public enum Reason: String, Sendable { case knownTracker, tinyImage, hiddenImage }
        public var src: String
        public var reason: Reason
    }

    public struct Result: Sendable {
        public var html: String
        public var removed: [Removal]
    }

    // Regex is not Sendable, but this value is never mutated after initialisation.
    nonisolated(unsafe) private static let imgTag = try! Regex(#"<img\b[^>]*>"#).ignoresCase()

    public func scrub(html: String) -> Result {
        var removed: [Removal] = []
        var output = ""
        var cursor = html.startIndex

        for match in html.matches(of: Self.imgTag) {
            let tag = String(html[match.range])
            output += html[cursor..<match.range.lowerBound]
            cursor = match.range.upperBound
            if let reason = trackingReason(tag) {
                removed.append(Removal(src: attribute("src", in: tag) ?? "", reason: reason))
            } else {
                output += tag
            }
        }
        output += html[cursor...]
        return Result(html: output, removed: removed)
    }

    func trackingReason(_ tag: String) -> Removal.Reason? {
        if let src = attribute("src", in: tag), let host = URL(string: src)?.host?.lowercased(),
           knownTrackerHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            return .knownTracker
        }
        let width = dimension("width", in: tag)
        let height = dimension("height", in: tag)
        if let w = width, let h = height, w <= 2, h <= 2 { return .tinyImage }
        if let w = width, w <= 1, height == nil { return .tinyImage }
        if let h = height, h <= 1, width == nil { return .tinyImage }

        let style = (attribute("style", in: tag) ?? "").lowercased().replacingOccurrences(of: " ", with: "")
        if style.contains("display:none") || style.contains("visibility:hidden") { return .hiddenImage }
        if let w = cssPixels("width", in: style), let h = cssPixels("height", in: style), w <= 2, h <= 2 {
            return .tinyImage
        }
        return nil
    }

    func attribute(_ name: String, in tag: String) -> String? {
        let pattern = #"(?i)\b"# + name + #"\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#
        guard let regex = try? Regex(pattern), let m = tag.firstMatch(of: regex) else { return nil }
        for i in 1...3 {
            if let sub = m.output[i].substring { return String(sub) }
        }
        return nil
    }

    func dimension(_ name: String, in tag: String) -> Double? {
        guard let raw = attribute(name, in: tag) else { return nil }
        return Double(raw.lowercased().replacingOccurrences(of: "px", with: "").trimmingCharacters(in: .whitespaces))
    }

    func cssPixels(_ property: String, in style: String) -> Double? {
        guard let regex = try? Regex("(?:^|;)" + property + #":(\d+(?:\.\d+)?)px"#),
              let m = style.firstMatch(of: regex), let sub = m.output[1].substring
        else { return nil }
        return Double(sub)
    }
}
