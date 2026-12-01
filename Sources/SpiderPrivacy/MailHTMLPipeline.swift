import Foundation
import SwiftSoup

/// Turns an email's HTML into HTML that is safe to hand to the renderer.
///
/// Order matters: sanitise first (nothing executable survives), then remove trackers
/// (they never load, even after "Load Images"), then gate the remaining remote content
/// (held back until the user allows it), then clean link tracking parameters.
///
/// The renderer adds a second, independent layer: JavaScript off and a content rule
/// list that blocks network loads. This pipeline must be correct on its own anyway.
public struct MailHTMLPipeline: Sendable {
    public var trackerRules: TrackerRules
    public var linkCleaner: LinkCleaner

    public init(trackerRules: TrackerRules = TrackerRules(), linkCleaner: LinkCleaner = LinkCleaner()) {
        self.trackerRules = trackerRules
        self.linkCleaner = linkCleaner
    }

    /// Attribute that holds a remote URL while it is blocked; the UI restores it on "Load Images".
    public static let blockedAttributePrefix = "data-spider-blocked-"

    public struct RemovedTracker: Equatable, Sendable {
        public var url: String
        public var reason: TrackerRules.Reason
        /// Known tracking service host, when the URL matched the list.
        public var service: String?
    }

    public struct Result: Sendable {
        public var html: String
        public var removedTrackers: [RemovedTracker]
        /// Remote resources held back because remote content is not allowed.
        public var blockedRemoteCount: Int
        /// Links whose tracking parameters were removed.
        public var cleanedLinkCount: Int
        /// Elements or attributes removed for safety (scripts, frames, handlers...).
        public var sanitizedCount: Int
    }

    public func process(html: String, allowRemoteContent: Bool) throws -> Result {
        let doc = try SwiftSoup.parse(html)
        doc.outputSettings().prettyPrint(pretty: false)
        var state = State()

        try sanitize(doc, &state)
        try removeTrackers(doc, &state)
        try gateRemoteContent(doc, allow: allowRemoteContent, &state)
        try cleanLinks(doc, &state)

        return Result(
            html: try doc.outerHtml(),
            removedTrackers: state.trackers,
            blockedRemoteCount: state.blocked,
            cleanedLinkCount: state.cleanedLinks,
            sanitizedCount: state.sanitized
        )
    }

    struct State {
        var trackers: [RemovedTracker] = []
        var blocked = 0
        var cleanedLinks = 0
        var sanitized = 0
    }

    // MARK: - 1. Sanitise

    static let removedElements = [
        "script", "noscript", "iframe", "frame", "frameset", "object", "embed", "applet",
        "base", "portal", "template", "audio", "video", "track",
    ]
    static let urlAttributes = ["href", "src", "action", "formaction", "xlink:href", "background", "poster", "data", "srcset", "lowsrc", "dynsrc"]

    func sanitize(_ doc: Document, _ state: inout State) throws {
        for element in try doc.select(Self.removedElements.joined(separator: ",")).array() {
            try element.remove()
            state.sanitized += 1
        }
        // External stylesheets and preloads load remote content and can carry trackers.
        for link in try doc.select("link").array() {
            try link.remove()
            state.sanitized += 1
        }
        // <meta http-equiv="refresh"> navigates away; other meta tags are harmless.
        for meta in try doc.select("meta[http-equiv]").array() {
            try meta.remove()
            state.sanitized += 1
        }
        // Forms in email are almost always phishing; keep their contents, drop the form.
        for form in try doc.select("form").array() {
            _ = try form.unwrap()
            state.sanitized += 1
        }
        try removeComments(doc)

        for element in try doc.getAllElements().array() {
            guard let attributes = element.getAttributes() else { continue }
            for attribute in attributes.asList() {
                let key = attribute.getKey().lowercased()
                let value = attribute.getValue()
                if key.hasPrefix("on") || key == "formaction" || key == "ping" || key == "http-equiv" {
                    try element.removeAttr(attribute.getKey())
                    state.sanitized += 1
                } else if Self.urlAttributes.contains(key), Self.isDangerousURL(value) {
                    try element.removeAttr(attribute.getKey())
                    state.sanitized += 1
                }
            }
        }
    }

    static func isDangerousURL(_ value: String) -> Bool {
        // Browsers ignore whitespace and control characters inside the scheme ("java\tscript:").
        let compact = value.lowercased().unicodeScalars.filter { $0.value > 0x20 }.map(String.init).joined()
        if compact.hasPrefix("javascript:") || compact.hasPrefix("vbscript:") { return true }
        if compact.hasPrefix("data:") { return !compact.hasPrefix("data:image/") || compact.hasPrefix("data:image/svg") }
        return false
    }

    func removeComments(_ node: Node) throws {
        for child in node.getChildNodes() {
            if child is Comment { try child.remove() } else { try removeComments(child) }
        }
    }

    // MARK: - 2. Trackers

    func removeTrackers(_ doc: Document, _ state: inout State) throws {
        for img in try doc.select("img, input[type=image]").array() {
            let src = try img.attr("src")
            guard Self.isRemote(src) else { continue }
            let width = img.hasAttr("width") ? try img.attr("width") : nil
            let height = img.hasAttr("height") ? try img.attr("height") : nil
            let style = img.hasAttr("style") ? try img.attr("style") : nil
            if let reason = trackerRules.reason(src: src, width: width, height: height, style: style) {
                state.trackers.append(RemovedTracker(url: src, reason: reason, service: trackerRules.knownTracker(for: src)))
                try img.remove()
            }
        }
        // Known tracker hosts can also hide in srcset, CSS backgrounds or background="".
        for element in try doc.select("[srcset]").array() {
            let candidates = try element.attr("srcset").split(separator: ",")
            let kept = candidates.filter { candidate in
                let url = String(candidate.trimmingCharacters(in: .whitespaces).split(separator: " ").first ?? "")
                guard let service = trackerRules.knownTracker(for: url) else { return true }
                state.trackers.append(RemovedTracker(url: url, reason: .knownTracker, service: service))
                return false
            }
            if kept.count != candidates.count {
                if kept.isEmpty { try element.removeAttr("srcset") } else { try element.attr("srcset", kept.joined(separator: ",")) }
            }
        }
        for element in try doc.select("[background]").array() {
            let url = try element.attr("background")
            if let service = trackerRules.knownTracker(for: url) {
                state.trackers.append(RemovedTracker(url: url, reason: .knownTracker, service: service))
                try element.removeAttr("background")
            }
        }
    }

    // MARK: - 3. Remote content

    static func isRemote(_ url: String) -> Bool {
        let lower = url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("http:") || lower.hasPrefix("https:") || lower.hasPrefix("//") || lower.hasPrefix("ftp:")
    }

    func gateRemoteContent(_ doc: Document, allow: Bool, _ state: inout State) throws {
        let attributes = ["src", "srcset", "background", "poster", "lowsrc", "dynsrc"]
        for element in try doc.getAllElements().array() {
            for name in attributes where element.hasAttr(name) {
                let value = try element.attr(name)
                let remote = name == "srcset"
                    ? value.split(separator: ",").contains { Self.isRemote(String($0.trimmingCharacters(in: .whitespaces))) }
                    : Self.isRemote(value)
                guard remote, !allow else { continue }
                try element.attr(Self.blockedAttributePrefix + name, value)
                try element.removeAttr(name)
                state.blocked += 1
            }
            if element.hasAttr("style") {
                let css = try element.attr("style")
                let (rewritten, removedTrackers, blocked) = rewriteCSS(css, allowRemote: allow)
                state.trackers += removedTrackers
                state.blocked += blocked
                if rewritten != css { try element.attr("style", rewritten) }
            }
        }
        for style in try doc.select("style").array() {
            for node in style.dataNodes() {
                let css = node.getWholeData()
                let (rewritten, removedTrackers, blocked) = rewriteCSS(css, allowRemote: allow)
                state.trackers += removedTrackers
                state.blocked += blocked
                if rewritten != css { _ = node.setWholeData(rewritten) }
            }
        }
    }

    // Regex is not Sendable, but these values are never mutated after initialisation.
    nonisolated(unsafe) static let cssURL = try! Regex(#"(?i)url\(\s*(['"]?)([^'")]*)\1\s*\)"#)
    nonisolated(unsafe) static let cssImport = try! Regex(#"(?i)@import\s+[^;]+;?"#)

    /// Strips @import, removes tracker URLs and (unless allowed) remote URLs from CSS.
    func rewriteCSS(_ css: String, allowRemote: Bool) -> (String, [RemovedTracker], Int) {
        var trackers: [RemovedTracker] = []
        var blocked = 0
        var out = css.replacing(Self.cssImport) { _ in
            blocked += 1
            return ""
        }
        out = out.replacing(Self.cssURL) { match in
            let url = String(match.output[2].substring ?? "")
            if let service = trackerRules.knownTracker(for: url) {
                trackers.append(RemovedTracker(url: url, reason: .knownTracker, service: service))
                return "none"
            }
            if Self.isRemote(url), !allowRemote {
                blocked += 1
                return "none"
            }
            return String(match.output[0].substring ?? "")
        }
        return (out, trackers, blocked)
    }

    /// Visible text of an HTML body (for previews and search), with scripts and styles ignored.
    public static func plainText(fromHTML html: String) throws -> String {
        let doc = try SwiftSoup.parse(html)
        try doc.select("script, style, head, title").remove()
        // Block boundaries become spaces, so "<p>Notebooks</p><a>Shop</a>" reads "Notebooks Shop".
        for block in try doc.select("p, div, br, li, tr, td, th, h1, h2, h3, h4, h5, h6, blockquote, section, article, header, footer, table").array() {
            try block.appendText(" ")
        }
        return try doc.text()
    }

    // MARK: - 4. Links

    func cleanLinks(_ doc: Document, _ state: inout State) throws {
        for link in try doc.select("a[href], area[href]").array() {
            let href = try link.attr("href")
            guard let url = URL(string: href.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https"
            else { continue }
            let cleaned = linkCleaner.clean(url)
            if cleaned.changed {
                try link.attr("href", cleaned.url.absoluteString)
                state.cleanedLinks += 1
            }
            // Hovering a link shows where it really goes (a native tooltip; the reader runs no script).
            try link.attr("title", String(cleaned.url.absoluteString.prefix(300)))
            // Phishing tell: the link's text names one site, the link goes to another.
            if link.tagName() == "a", let host = cleaned.url.host?.lowercased(),
               let shown = Self.domain(inLinkText: try link.text()), !Self.sameSite(shown, host) {
                let warning = try link.appendElement("span")
                try warning.attr("data-spider-link-warning", host)
                try warning.attr("style", "color:#b3261e;font-size:smaller;text-decoration:none")
                try warning.text(" [goes to \(host)]")
            }
        }
    }

    nonisolated(unsafe) static let domainPattern = try! Regex(#"(?i)\b((?:[a-z0-9-]+\.)+[a-z]{2,24})\b"#)

    /// The domain a link's visible text shows, when the text is (or starts with) a web address.
    static func domain(inLinkText text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !t.isEmpty, t.count < 120, !t.contains(" ") || t.hasPrefix("http") else { return nil }
        let stripped = t.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
        guard let match = stripped.prefixMatch(of: domainPattern), let d = match.output[1].substring else { return nil }
        return String(d)
    }

    /// Same host, or one is a subdomain of the other (www.x.example and x.example).
    static func sameSite(_ a: String, _ b: String) -> Bool {
        func bare(_ s: String) -> String { s.hasPrefix("www.") ? String(s.dropFirst(4)) : s }
        let a = bare(a), b = bare(b)
        return a == b || a.hasSuffix("." + b) || b.hasSuffix("." + a)
    }
}
