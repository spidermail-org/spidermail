import Foundation

/// How many terminal columns text takes. Emoji and East Asian wide characters take two,
/// combining marks and zero-width characters none.
public enum TextWidth {
    public static func of(_ c: Character) -> Int {
        let scalars = c.unicodeScalars
        guard let first = scalars.first else { return 0 }
        if first.value < 0x20 || (0x7F..<0xA0).contains(first.value) { return 0 }
        if scalars.contains(where: { $0.properties.isEmojiPresentation }) { return 2 }
        // An emoji made visible by the variation selector U+FE0F.
        if scalars.count > 1, scalars.contains(where: { $0.value == 0xFE0F }), first.properties.isEmoji { return 2 }
        if first.properties.generalCategory == .nonspacingMark || first.properties.generalCategory == .enclosingMark { return 0 }
        if first.value == 0x200B || first.value == 0x200D || first.value == 0xFEFF { return 0 }
        return isWide(first.value) ? 2 : 1
    }

    public static func of(_ s: String) -> Int { s.reduce(0) { $0 + of($1) } }

    /// East Asian Wide and Fullwidth ranges (the common ones).
    static func isWide(_ v: UInt32) -> Bool {
        switch v {
        case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
             0xA000...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF60,
             0xFFE0...0xFFE6, 0x20000...0x2FFFD, 0x30000...0x3FFFD:
            return true
        default:
            return false
        }
    }

    /// Cuts text to at most `width` columns, ending with "…" when something was cut.
    public static func truncate(_ s: String, to width: Int) -> String {
        guard width > 0 else { return "" }
        if of(s) <= width { return s }
        var out = ""
        var used = 0
        for c in s {
            let w = of(c)
            if used + w > width - 1 { break }
            out.append(c)
            used += w
        }
        return out + "…"
    }

    /// Wraps text to lines of at most `width` columns, breaking at spaces where possible.
    /// Existing line breaks are kept.
    public static func wrap(_ s: String, to width: Int) -> [String] {
        guard width > 0 else { return [] }
        var lines: [String] = []
        for paragraph in s.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if paragraph.isEmpty { lines.append(""); continue }
            var line = ""
            var lineWidth = 0
            for word in paragraph.split(separator: " ", omittingEmptySubsequences: false).map(String.init) {
                let w = of(word)
                if lineWidth > 0, lineWidth + 1 + w > width {
                    lines.append(line); line = ""; lineWidth = 0
                }
                if w > width {
                    // A word longer than the line: hard-break it.
                    var rest = word
                    if lineWidth > 0 { line += " "; lineWidth += 1 }
                    while of(rest) + lineWidth > width {
                        var chunk = "", cw = 0
                        while let c = rest.first, lineWidth + cw + of(c) <= width { chunk.append(c); cw += of(c); rest.removeFirst() }
                        if chunk.isEmpty, let c = rest.first { chunk.append(c); rest.removeFirst() }
                        lines.append(line + chunk); line = ""; lineWidth = 0
                    }
                    line = rest; lineWidth = of(rest)
                    continue
                }
                if lineWidth > 0 { line += " "; lineWidth += 1 }
                line += word; lineWidth += w
            }
            lines.append(line)
        }
        return lines
    }
}
