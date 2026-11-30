import Foundation

/// Decides whether a remote image is an open-tracking pixel.
public struct TrackerRules: Sendable {
    public var knownTrackerHosts: [String]

    public init(knownTrackerHosts: [String] = TrackerRules.seedTrackerHosts) {
        self.knownTrackerHosts = knownTrackerHosts
    }

    /// Seed list of open-tracking hosts (matched as the host or a parent domain).
    /// UNVERIFIED: written from memory in M0; validate against real newsletters.
    /// The size/visibility heuristics catch unknown trackers regardless.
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

    public enum Reason: String, Sendable, Equatable {
        case knownTracker, tinyImage, hiddenImage
    }

    /// The tracking service host this URL belongs to, if it is on the known list.
    public func knownTracker(for url: String) -> String? {
        guard let host = URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased()
        else { return nil }
        return knownTrackerHosts.first { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Classifies an image from its URL and declared size/style. `nil` means "not a tracker".
    public func reason(src: String, width: String?, height: String?, style: String?) -> Reason? {
        if knownTracker(for: src) != nil { return .knownTracker }

        let w = Self.pixels(width), h = Self.pixels(height)
        if let w, let h, w <= 2, h <= 2 { return .tinyImage }
        if let w, w <= 1, h == nil { return .tinyImage }
        if let h, h <= 1, w == nil { return .tinyImage }

        let css = (style ?? "").lowercased().filter { !$0.isWhitespace }
        if css.contains("display:none") || css.contains("visibility:hidden") || css.contains("opacity:0;")
            || css.hasSuffix("opacity:0") {
            return .hiddenImage
        }
        if let cw = Self.cssPixels("width", in: css), let ch = Self.cssPixels("height", in: css), cw <= 2, ch <= 2 {
            return .tinyImage
        }
        return nil
    }

    static func pixels(_ raw: String?) -> Double? {
        guard let raw else { return nil }
        let trimmed = raw.lowercased().replacingOccurrences(of: "px", with: "").trimmingCharacters(in: .whitespaces)
        return Double(trimmed)
    }

    static func cssPixels(_ property: String, in css: String) -> Double? {
        for declaration in css.split(separator: ";") {
            let parts = declaration.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0] == Substring(property) else { continue }
            return pixels(String(parts[1]))
        }
        return nil
    }
}
