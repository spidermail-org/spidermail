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
        /// Hosts the remaining remote content loads from once it is allowed (never trackers,
        /// never links): what "Load Images" will contact.
        public var remoteHosts: [String]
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
            sanitizedCount: state.sanitized,
            remoteHosts: state.hosts.sorted()
        )
    }

    struct State {
        var trackers: [RemovedTracker] = []
        var blocked = 0
        var cleanedLinks = 0
        var sanitized = 0
        var hosts: Set<String> = []
    }

    /// Hosts that HTML which already went through `process` loads from when shown with remote
    /// content allowed. For the network ledger.
    public func remoteHosts(inProcessedHTML html: String) -> [String] {
        guard let doc = try? SwiftSoup.parse(html) else { return [] }
        var state = State()
        try? gateRemoteContent(doc, allow: true, &state)
        return state.hosts.sorted()
    }

    // MARK: - 1. Sanitise

    /// Removed with their contents. Beyond the obvious (script, frames, plugins): `svg` and `math`
    /// switch a browser into foreign-content parsing, which SwiftSoup does not do, so the two
    /// would disagree about what is an element (`<svg><style><img src=...>`); the raw-text
    /// elements (`xmp`, `plaintext`, `noembed`...) are the same kind of trap. Mail does not need them.
    static let removedElements = [
        "script", "noscript", "iframe", "frame", "frameset", "object", "embed", "applet",
        "base", "portal", "template", "audio", "video", "track", "source",
        "svg", "math", "xmp", "plaintext", "listing", "noembed", "noframes", "textarea", "select", "title",
    ]
    static let urlAttributes = ["href", "src", "action", "formaction", "xlink:href", "background", "poster", "data", "srcset", "lowsrc", "dynsrc"]
    /// Attributes whose value is text, never fetched: left alone by the remote-content gate.
    static let textAttributes: Set<String> = [
        "href", "style", "alt", "title", "cite", "name", "id", "class", "value", "placeholder", "abbr", "summary",
        "label", "content", "lang", "dir", "datetime", "width", "height", "align", "valign", "bgcolor", "color", "role",
    ]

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
            let tag = element.tagName().lowercased()
            for attribute in attributes.asList() {
                let key = attribute.getKey().lowercased()
                let value = attribute.getValue()
                if key.hasPrefix("on") || key == "formaction" || key == "ping" || key == "http-equiv" || key == "srcdoc" {
                    try element.removeAttr(attribute.getKey())
                    state.sanitized += 1
                } else if Self.urlAttributes.contains(key), Self.isDangerousURL(value) {
                    try element.removeAttr(attribute.getKey())
                    state.sanitized += 1
                } else if key == "href" || key == "xlink:href", tag != "a", tag != "area" {
                    // Only links navigate on a click. Anywhere else an href is a fetch (or nothing).
                    try element.removeAttr(attribute.getKey())
                    state.sanitized += 1
                } else if !Self.textAttributes.contains(key) || key == "href", value.unicodeScalars.contains(where: Self.isURLNoise) {
                    // A browser drops tabs and line breaks inside a URL ("http://tra\tcker.example").
                    // Store what it will actually request, so every later check sees the same URL.
                    try element.attr(attribute.getKey(), Self.normalizedURL(value))
                }
            }
        }
    }

    static func isURLNoise(_ scalar: Unicode.Scalar) -> Bool { scalar == "\t" || scalar == "\n" || scalar == "\r" }

    /// The URL as a browser reads it: tabs and line breaks dropped everywhere, control characters
    /// and spaces dropped at both ends.
    static func normalizedURL(_ value: String) -> String {
        var scalars = Array(value.unicodeScalars.filter { !isURLNoise($0) })
        while let first = scalars.first, first.value <= 0x20 { scalars.removeFirst() }
        while let last = scalars.last, last.value <= 0x20 { scalars.removeLast() }
        var out = String.UnicodeScalarView()
        out.append(contentsOf: scalars)
        return String(out)
    }

    enum URLKind: Equatable {
        /// No scheme. The page has no base URL, so it resolves to nothing.
        case relative
        /// `cid:` (the message's own parts) or `data:`: never the network.
        case embedded
        /// http, https or scheme-relative: the network, once allowed.
        case web
        /// Any other scheme (ftp, file, custom app schemes): never loaded.
        case other
    }

    static func kind(of url: String) -> URLKind {
        let u = normalizedURL(url).lowercased()
        if u.hasPrefix("//") || u.hasPrefix("\\\\") || u.hasPrefix("/\\") || u.hasPrefix("\\/") { return .web }
        guard let colon = u.firstIndex(of: ":") else { return .relative }
        let scheme = u[..<colon]
        guard let first = scheme.unicodeScalars.first, ("a"..."z").contains(first),
              scheme.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "+" || $0 == "-" || $0 == "." })
        else { return .relative }
        switch scheme {
        case "http", "https": return .web
        case "cid", "data": return .embedded
        default: return .other
        }
    }

    static func host(of url: String) -> String? {
        var u = normalizedURL(url).replacingOccurrences(of: "\\", with: "/")
        if u.hasPrefix("//") { u = "https:" + u }
        return URLComponents(string: u)?.host?.lowercased() ?? URL(string: u)?.host?.lowercased()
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
            let src = Self.normalizedURL(try img.attr("src"))
            guard Self.kind(of: src) == .web else { continue }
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
                let url = String(candidate.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").first ?? "")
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

    /// True for anything a browser could fetch from somewhere else.
    static func isRemote(_ url: String) -> Bool {
        let kind = kind(of: url)
        return kind == .web || kind == .other
    }

    func gateRemoteContent(_ doc: Document, allow: Bool, _ state: inout State) throws {
        for element in try doc.getAllElements().array() {
            guard let attributes = element.getAttributes() else { continue }
            for attribute in attributes.asList() {
                let name = attribute.getKey()
                let key = name.lowercased()
                // Every attribute is checked, not a list of known ones: a new or obscure
                // URL-carrying attribute is then held back like the rest.
                if Self.textAttributes.contains(key) || key.hasPrefix("data-") || key.hasPrefix("aria-") { continue }
                let value = attribute.getValue()
                let urls = key == "srcset" || key == "imagesrcset"
                    ? value.split(separator: ",").map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").first ?? "") }
                    : [value]
                let kinds = urls.map(Self.kind(of:))
                if kinds.contains(.other) {
                    try element.removeAttr(name)
                    state.sanitized += 1
                    continue
                }
                guard kinds.contains(.web) else { continue }
                for url in urls where Self.kind(of: url) == .web {
                    if let host = Self.host(of: url) { state.hosts.insert(host) }
                }
                guard !allow else { continue }
                try element.attr(Self.blockedAttributePrefix + key, value)
                try element.removeAttr(name)
                state.blocked += 1
            }
            if element.hasAttr("style") {
                let css = try element.attr("style")
                let (rewritten, removedTrackers, blocked) = rewriteCSS(css, allowRemote: allow, hosts: &state.hosts)
                state.trackers += removedTrackers
                state.blocked += blocked
                if rewritten != css { try element.attr("style", rewritten) }
            }
        }
        for style in try doc.select("style").array() {
            for node in style.dataNodes() {
                let css = node.getWholeData()
                let (rewritten, removedTrackers, blocked) = rewriteCSS(css, allowRemote: allow, hosts: &state.hosts)
                state.trackers += removedTrackers
                state.blocked += blocked
                if rewritten != css { _ = node.setWholeData(rewritten) }
            }
        }
    }

    // Regex is not Sendable, but these values are never mutated after initialisation.
    nonisolated(unsafe) static let cssComment = try! Regex(#"(?s)/\*.*?(\*/|$)"#)
    nonisolated(unsafe) static let cssImport = try! Regex(#"(?i)@import[^;]*;?"#)
    nonisolated(unsafe) static let cssEscape = try! Regex(#"(?s)\\([0-9a-fA-F]{1,6})[ \t\n\r\f]?|\\(.)"#)
    /// Words that make CSS fetch something. `image(` and `src(` are not implemented by WebKit
    /// today; they are listed so an escape cannot spell them if that changes.
    static let cssLoaders = ["url(", "image-set(", "@import", "image(", "src("]

    /// CSS with its backslash escapes resolved, for inspection only.
    static func decodingCSSEscapes(_ css: String) -> String {
        css.replacing(cssEscape) { match in
            if let hex = match.output[1].substring, let value = UInt32(hex, radix: 16) {
                return Unicode.Scalar(value).map { String(Character($0)) } ?? ""
            }
            return String(match.output[2].substring ?? "")
        }
    }

    static func occurrences(of needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    /// Strips @import and image-set, removes tracker URLs and (unless allowed) remote URLs from CSS.
    func rewriteCSS(_ css: String, allowRemote: Bool) -> (String, [RemovedTracker], Int) {
        var hosts: Set<String> = []
        return rewriteCSS(css, allowRemote: allowRemote, hosts: &hosts)
    }

    func rewriteCSS(_ css: String, allowRemote: Bool, hosts: inout Set<String>) -> (String, [RemovedTracker], Int) {
        var trackers: [RemovedTracker] = []
        var blocked = 0
        // Comments first: they may sit anywhere between tokens.
        var out = css.replacing(Self.cssComment, with: "")
        // An escape can spell any keyword ("\75rl(", "@\69mport"). If resolving escapes changes how
        // many loading keywords there are, the escapes are hiding one: none of this CSS is kept.
        if out.contains("\\") {
            let decoded = Self.decodingCSSEscapes(out).lowercased(), plain = out.lowercased()
            for word in Self.cssLoaders where Self.occurrences(of: word, in: decoded) != Self.occurrences(of: word, in: plain) {
                return ("", [], 1)
            }
        }
        out = out.replacing(Self.cssImport) { _ in
            blocked += 1
            return ""
        }
        // image-set("https://..." 1x) loads from bare strings. Rare in mail; always dropped.
        out = Self.replacingCSSFunction("image-set(", in: out) { _ in
            blocked += 1
            return "none"
        }
        out = Self.replacingCSSFunction("url(", in: out) { inner in
            var url = inner.trimmingCharacters(in: .whitespacesAndNewlines)
            if let quote = url.first, quote == "\"" || quote == "'" {
                url.removeFirst()
                if url.last == quote { url.removeLast() }
            }
            // An escape inside the URL could change its host after our checks.
            if url.contains("\\") || url.contains("\"") || url.contains("'") {
                blocked += 1
                return "none"
            }
            url = Self.normalizedURL(url)
            switch Self.kind(of: url) {
            case .relative, .embedded:
                return Self.isDangerousURL(url) ? "none" : nil
            case .other:
                blocked += 1
                return "none"
            case .web:
                if let service = trackerRules.knownTracker(for: url.hasPrefix("//") ? "https:" + url : url) {
                    trackers.append(RemovedTracker(url: url, reason: .knownTracker, service: service))
                    return "none"
                }
                if let host = Self.host(of: url) { hosts.insert(host) }
                if !allowRemote {
                    blocked += 1
                    return "none"
                }
                return "url(\"\(url)\")"
            }
        }
        return (out, trackers, blocked)
    }

    /// Replaces every `name...)` (name ends with "(", matched without regard to case). `replace`
    /// gets the text between the parentheses and returns the replacement, or nil to keep it.
    /// A function left open at the end of the text counts as closed there, as a browser reads it.
    static func replacingCSSFunction(_ name: String, in css: String, _ replace: (String) -> String?) -> String {
        var out = ""
        var rest = css[...]
        while let start = rest.range(of: name, options: .caseInsensitive) {
            out += rest[..<start.lowerBound]
            var index = start.upperBound
            var depth = 1
            var quote: Character?
            while index < rest.endIndex, depth > 0 {
                let c = rest[index]
                if let q = quote {
                    if c == "\\" { index = rest.index(after: index); if index == rest.endIndex { break } }
                    else if c == q { quote = nil }
                } else if c == "\"" || c == "'" {
                    quote = c
                } else if c == "(" {
                    depth += 1
                } else if c == ")" {
                    depth -= 1
                    if depth == 0 { break }
                }
                index = rest.index(after: index)
            }
            let inner = String(rest[start.upperBound..<index])
            let end = index < rest.endIndex ? rest.index(after: index) : index
            out += replace(inner) ?? String(rest[start.lowerBound..<end])
            rest = rest[end...]
        }
        return out + rest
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
            // The host comes first, on its own line: a long URL, or one with a look-alike name before
            // an "@", cannot push it out of view.
            let host = cleaned.url.host?.lowercased()
            let address = String(cleaned.url.absoluteString.prefix(300))
            try link.attr("title", host.map { "Goes to \($0)\n\(address)" } ?? address)
            // Phishing tells: the link's text names one site and the link goes to another, or the
            // URL carries a user name ("https://bank.example@evil.example/").
            guard link.tagName() == "a", let host else { continue }
            let shown = Self.domains(inLinkText: try link.text())
            let disguised = cleaned.url.user != nil || (!shown.isEmpty && !shown.contains { Self.sameSite($0, host) })
            if disguised {
                let warning = try link.appendElement("span")
                try warning.attr("data-spider-link-warning", host)
                try warning.attr("style", "color:#b3261e;font-size:smaller;text-decoration:none")
                try warning.text(" [goes to \(host)]")
            }
        }
    }

    nonisolated(unsafe) static let domainPattern = try! Regex(#"(?i)^(?:https?://)?(?:[^/@\s]*@)?((?:[a-z0-9-]+\.)+[a-z]{2,24})(?:[:/?#].*)?$"#)
    /// Endings that look like a domain but are file names ("report.pdf", "Node.js").
    static let fileEndings: Set<String> = [
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "zip", "png", "jpg", "jpeg", "gif", "txt", "csv", "html", "htm",
        "js", "ts", "md", "json", "xml", "mp3", "mp4", "mov", "ics", "eml", "swift", "py", "rb", "go", "rs", "sh", "php", "css",
    ]

    /// The domains a link's visible text shows. Every word of a short text is checked, with
    /// invisible characters removed first, so "paypal.com sign in" or a zero-width space inside
    /// the name does not hide the claim.
    static func domains(inLinkText text: String) -> [String] {
        let visible = String(String.UnicodeScalarView(text.unicodeScalars.filter {
            !$0.properties.isDefaultIgnorableCodePoint && $0.properties.generalCategory != .format
        })).lowercased()
        guard !visible.isEmpty, visible.count < 160 else { return [] }
        var found: [String] = []
        for word in visible.split(whereSeparator: \.isWhitespace).prefix(12) {
            let token = word.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?()[]<>\"'«»"))
            guard let match = token.wholeMatch(of: domainPattern), let d = match.output[1].substring else { continue }
            let domain = String(d)
            if let ending = domain.split(separator: ".").last, fileEndings.contains(String(ending)), !token.hasPrefix("http") { continue }
            if !found.contains(domain) { found.append(domain) }
        }
        return found
    }

    /// The first domain a link's visible text shows, if any.
    static func domain(inLinkText text: String) -> String? { domains(inLinkText: text).first }

    /// Same host, or one is a subdomain of the other (www.x.example and x.example).
    static func sameSite(_ a: String, _ b: String) -> Bool {
        func bare(_ s: String) -> String { s.hasPrefix("www.") ? String(s.dropFirst(4)) : s }
        let a = bare(a), b = bare(b)
        return a == b || a.hasSuffix("." + b) || b.hasSuffix("." + a)
    }
}
