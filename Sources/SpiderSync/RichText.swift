import Foundation

/// The formatted body of a message being written: a few block types and inline styles, nothing
/// else. It is the draft's source of truth for formatting (stored as JSON in the encrypted
/// store), and the only thing HTML is generated from, so what we send can never carry pasted
/// styles, fonts, scripts or remote images.
public struct RichText: Codable, Sendable, Equatable {
    public struct Run: Codable, Sendable, Equatable {
        public var text: String
        public var bold = false
        public var italic = false
        public var underline = false
        public var strikethrough = false
        /// Only http, https and mailto survive (see `safeLink`).
        public var link: String?

        public init(_ text: String, bold: Bool = false, italic: Bool = false, underline: Bool = false,
                    strikethrough: Bool = false, link: String? = nil) {
            self.text = text; self.bold = bold; self.italic = italic; self.underline = underline
            self.strikethrough = strikethrough; self.link = link
        }

        var isPlain: Bool { !bold && !italic && !underline && !strikethrough && link == nil }
        func sameStyle(as other: Run) -> Bool {
            bold == other.bold && italic == other.italic && underline == other.underline
                && strikethrough == other.strikethrough && link == other.link
        }
    }

    public enum Kind: String, Codable, Sendable { case paragraph, bullet, numbered, quote }

    public struct Block: Codable, Sendable, Equatable {
        public var kind: Kind
        public var runs: [Run]
        public init(_ kind: Kind, _ runs: [Run]) { self.kind = kind; self.runs = runs }
        public var text: String { runs.map(\.text).joined() }
    }

    public var blocks: [Block]
    public init(_ blocks: [Block]) { self.blocks = blocks.map { b in Block(b.kind, Self.merged(b.runs)) } }

    /// No inline formatting and no lists: the message can go out as plain text alone. Quotes do
    /// not count; they come from "> " lines and are plain text already.
    public var isPlain: Bool {
        blocks.allSatisfy { ($0.kind == .paragraph || $0.kind == .quote) && $0.runs.allSatisfy(\.isPlain) }
    }

    // MARK: Plain text

    /// Lines starting with ">" become quote blocks, everything else paragraphs.
    public static func fromPlain(_ text: String) -> RichText {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        return RichText(lines.map { line in
            if line == ">" { return Block(.quote, []) }
            if line.hasPrefix("> ") { return Block(.quote, [Run(String(line.dropFirst(2)))]) }
            return Block(.paragraph, line.isEmpty ? [] : [Run(line)])
        })
    }

    /// The text/plain alternative: lists as "• " and "1. ", quotes as "> ", links as "text <url>".
    public var plainText: String {
        var number = 0
        return blocks.map { block -> String in
            number = block.kind == .numbered ? number + 1 : 0
            let body = block.runs.map { run -> String in
                guard let link = run.link, link != run.text, "mailto:" + run.text != link else { return run.text }
                return "\(run.text) <\(link)>"
            }.joined()
            switch block.kind {
            case .paragraph: return body
            case .bullet: return "• " + body
            case .numbered: return "\(number). " + body
            case .quote: return body.isEmpty ? ">" : "> " + body
            }
        }.joined(separator: "\n")
    }

    // MARK: HTML

    /// A small, fixed HTML document. Every character of text is escaped; only the tags below are
    /// ever written, and only safe links.
    public var html: String {
        var out = ""
        var i = 0
        while i < blocks.count {
            let kind = blocks[i].kind
            var j = i
            while j < blocks.count, blocks[j].kind == kind, kind != .paragraph { j += 1 }
            switch kind {
            case .paragraph:
                let inner = Self.inline(blocks[i].runs)
                out += inner.isEmpty ? "<div><br></div>\n" : "<div>\(inner)</div>\n"
                j = i + 1
            case .bullet, .numbered:
                let tag = kind == .bullet ? "ul" : "ol"
                out += "<\(tag)>" + blocks[i..<j].map { "<li>\(Self.inline($0.runs))</li>" }.joined() + "</\(tag)>\n"
            case .quote:
                let lines = blocks[i..<j].map { Self.inline($0.runs) }
                out += "<blockquote style=\"margin:0 0 0 .8ex;border-left:2px solid #ccc;padding-left:1ex\">"
                    + lines.map { $0.isEmpty ? "<br>" : $0 }.joined(separator: "<br>\n") + "</blockquote>\n"
            }
            i = j
        }
        return "<!DOCTYPE html><html><head><meta charset=\"utf-8\"></head><body>\n\(out)</body></html>"
    }

    static func inline(_ runs: [Run]) -> String {
        runs.map { run in
            var s = escape(run.text)
            if run.strikethrough { s = "<s>\(s)</s>" }
            if run.underline { s = "<u>\(s)</u>" }
            if run.italic { s = "<i>\(s)</i>" }
            if run.bold { s = "<b>\(s)</b>" }
            if let link = run.link.flatMap(safeLink) { s = "<a href=\"\(escape(link))\">\(s)</a>" }
            return s
        }.joined()
    }

    static func escape(_ s: String) -> String {
        var out = ""
        for ch in s {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            default: out.append(ch)
            }
        }
        return out
    }

    /// http, https and mailto only. Anything else (javascript:, data:, file:) is dropped and the
    /// text stays as plain text.
    public static func safeLink(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              ["http", "https", "mailto"].contains(scheme) else { return nil }
        if scheme != "mailto" && (url.host ?? "").isEmpty { return nil }
        return trimmed
    }

    /// Adjacent runs with the same style become one (smaller drafts, cleaner HTML).
    static func merged(_ runs: [Run]) -> [Run] {
        var out: [Run] = []
        for run in runs where !run.text.isEmpty {
            if let last = out.last, last.sameStyle(as: run) { out[out.count - 1].text += run.text } else { out.append(run) }
        }
        return out
    }
}
