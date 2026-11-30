import Foundation

/// Removes tracking parameters from URLs before they are opened.
///
/// Only query parameters are touched; path, fragment and every other parameter are kept,
/// so the landing page stays the same.
public struct LinkCleaner: Sendable {
    /// Exact parameter names (lowercased) that only exist to track the click.
    public var trackingParameters: Set<String>
    /// Parameter name prefixes (lowercased), e.g. `utm_` covers utm_source, utm_medium, ...
    public var trackingPrefixes: [String]

    public init(
        trackingParameters: Set<String> = LinkCleaner.defaultParameters,
        trackingPrefixes: [String] = LinkCleaner.defaultPrefixes
    ) {
        self.trackingParameters = trackingParameters
        self.trackingPrefixes = trackingPrefixes
    }

    public static let defaultParameters: Set<String> = [
        "fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "igshid",
        "mc_eid", "mc_cid", "_hsenc", "_hsmi", "__hssc", "__hstc", "__hsfp", "hsctatracking",
        "mkt_tok", "vero_id", "vero_conv", "oly_anon_id", "oly_enc_id", "rb_clickid",
        "s_cid", "ml_subscriber", "ml_subscriber_hash", "_kx", "trk", "trkcampaign",
    ]

    public static let defaultPrefixes: [String] = ["utm_", "pk_", "mtm_"]

    /// Result of cleaning a URL.
    public struct Result: Equatable, Sendable {
        public var url: URL
        public var removed: [String]
        public var changed: Bool { !removed.isEmpty }
    }

    public func clean(_ url: URL) -> Result {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems, !items.isEmpty
        else { return Result(url: url, removed: []) }

        var kept: [URLQueryItem] = []
        var removed: [String] = []
        for item in items {
            if isTracking(item.name) { removed.append(item.name) } else { kept.append(item) }
        }
        guard !removed.isEmpty else { return Result(url: url, removed: []) }

        components.queryItems = kept.isEmpty ? nil : kept
        return Result(url: components.url ?? url, removed: removed)
    }

    public func isTracking(_ name: String) -> Bool {
        let lower = name.lowercased()
        return trackingParameters.contains(lower) || trackingPrefixes.contains { lower.hasPrefix($0) }
    }
}
