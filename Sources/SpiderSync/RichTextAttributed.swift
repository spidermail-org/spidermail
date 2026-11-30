#if canImport(AppKit)
import AppKit

extension NSAttributedString.Key {
    /// Marks a list paragraph ("bullet" or "numbered"); its visible "• " / "1. " prefix carries it too.
    public static let spiderList = NSAttributedString.Key("SpiderListItem")
}

/// Converts between the editor's attributed text and `RichText`. Only bold, italic, underline,
/// strikethrough, links and our list marker are read; anything else in the text is ignored, so it
/// can never reach the HTML we send.
public enum RichTextConversion {
    public static var baseFont: NSFont { NSFont.systemFont(ofSize: 14) }
    public static let listIndent: CGFloat = 22
    nonisolated(unsafe) public static let listPrefix = try! Regex(#"^(•\s|\d+\.\s)"#)

    public static func attributed(_ rich: RichText) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var number = 0
        for (index, block) in rich.blocks.enumerated() {
            number = block.kind == .numbered ? number + 1 : 0
            let paragraph = NSMutableAttributedString()
            switch block.kind {
            case .bullet: paragraph.append(NSAttributedString(string: "• ", attributes: baseAttributes(list: "bullet")))
            case .numbered: paragraph.append(NSAttributedString(string: "\(number). ", attributes: baseAttributes(list: "numbered")))
            case .quote: paragraph.append(NSAttributedString(string: block.runs.isEmpty ? ">" : "> ", attributes: baseAttributes()))
            case .paragraph: break
            }
            let list: String? = block.kind == .bullet ? "bullet" : block.kind == .numbered ? "numbered" : nil
            for run in block.runs { paragraph.append(NSAttributedString(string: run.text, attributes: attributes(run, list: list))) }
            if index < rich.blocks.count - 1 { paragraph.append(NSAttributedString(string: "\n", attributes: baseAttributes(list: list))) }
            out.append(paragraph)
        }
        return out
    }

    public static func richText(_ text: NSAttributedString) -> RichText {
        let string = text.string as NSString
        var blocks: [RichText.Block] = []
        var location = 0
        repeat {
            let range = string.paragraphRange(for: NSRange(location: location, length: 0))
            var content = range
            // Drop the paragraph's line break from the content.
            while content.length > 0, let last = string.substring(with: NSRange(location: NSMaxRange(content) - 1, length: 1)).unicodeScalars.first,
                  CharacterSet.newlines.contains(last) {
                content.length -= 1
            }
            let list = content.length > 0 ? text.attribute(.spiderList, at: content.location, effectiveRange: nil) as? String : nil
            let plain = string.substring(with: content)
            var kind: RichText.Kind = list == "bullet" ? .bullet : list == "numbered" ? .numbered : .paragraph
            var skip = 0
            if kind != .paragraph, let match = plain.firstMatch(of: listPrefix) {
                skip = (String(plain[match.range]) as NSString).length
            } else if kind == .paragraph, plain == ">" || plain.hasPrefix("> ") {
                kind = .quote
                skip = min(2, (plain as NSString).length)
            }
            let runRange = NSRange(location: content.location + skip, length: max(0, content.length - skip))
            var runs: [RichText.Run] = []
            text.enumerateAttributes(in: runRange) { attrs, r, _ in
                runs.append(run(string.substring(with: r), attrs))
            }
            blocks.append(RichText.Block(kind, runs))
            location = NSMaxRange(range)
        } while location < string.length
        if string.length > 0, string.hasSuffix("\n") { blocks.append(RichText.Block(.paragraph, [])) }
        return RichText(blocks)
    }

    public static func run(_ text: String, _ attrs: [NSAttributedString.Key: Any]) -> RichText.Run {
        let traits = (attrs[.font] as? NSFont).map { NSFontManager.shared.traits(of: $0) } ?? []
        let link: String? = (attrs[.link] as? URL)?.absoluteString ?? attrs[.link] as? String
        return RichText.Run(text, bold: traits.contains(.boldFontMask), italic: traits.contains(.italicFontMask),
                            underline: ((attrs[.underlineStyle] as? Int) ?? 0) != 0 && link == nil,
                            strikethrough: ((attrs[.strikethroughStyle] as? Int) ?? 0) != 0,
                            link: link.flatMap(RichText.safeLink))
    }

    public static func baseAttributes(list: String? = nil) -> [NSAttributedString.Key: Any] {
        var attrs: [NSAttributedString.Key: Any] = [.font: baseFont, .foregroundColor: NSColor.textColor]
        if let list {
            attrs[.spiderList] = list
            let style = NSMutableParagraphStyle()
            style.headIndent = listIndent
            attrs[.paragraphStyle] = style
        }
        return attrs
    }

    public static func attributes(_ run: RichText.Run, list: String?) -> [NSAttributedString.Key: Any] {
        var attrs = baseAttributes(list: list)
        var font = baseFont
        if run.bold { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
        if run.italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        attrs[.font] = font
        if run.underline { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if run.strikethrough { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let link = run.link.flatMap(RichText.safeLink).flatMap(URL.init(string:)) { attrs[.link] = link }
        return attrs
    }
}
#endif
