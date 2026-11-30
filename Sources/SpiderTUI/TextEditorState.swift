import Foundation

/// A small multi-line text editor: the text, a cursor, and the edits a mail body needs.
/// Rendering wraps long lines by column width; the cursor position follows the wrap.
public struct TextEditorState: Equatable, Sendable {
    public private(set) var lines: [[Character]]
    public private(set) var row = 0
    public private(set) var col = 0
    /// First wrapped row shown (kept so the cursor stays visible).
    public var scroll = 0

    public init(_ text: String = "") {
        lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map { Array($0) }
        if lines.isEmpty { lines = [[]] }
    }

    public var text: String { lines.map { String($0) }.joined(separator: "\n") }

    public mutating func insert(_ c: Character) {
        if c == "\n" || c == "\r" { newline(); return }
        lines[row].insert(c, at: col)
        col += 1
    }

    public mutating func insert(_ s: String) { for c in s { insert(c) } }

    public mutating func newline() {
        let rest = Array(lines[row][col...])
        lines[row].removeSubrange(col...)
        lines.insert(rest, at: row + 1)
        row += 1
        col = 0
    }

    public mutating func backspace() {
        if col > 0 {
            lines[row].remove(at: col - 1)
            col -= 1
        } else if row > 0 {
            col = lines[row - 1].count
            lines[row - 1] += lines[row]
            lines.remove(at: row)
            row -= 1
        }
    }

    public mutating func deleteForward() {
        if col < lines[row].count { lines[row].remove(at: col) }
        else if row + 1 < lines.count { lines[row] += lines[row + 1]; lines.remove(at: row + 1) }
    }

    public mutating func left() {
        if col > 0 { col -= 1 } else if row > 0 { row -= 1; col = lines[row].count }
    }

    public mutating func right() {
        if col < lines[row].count { col += 1 } else if row + 1 < lines.count { row += 1; col = 0 }
    }

    public mutating func up() { if row > 0 { row -= 1; col = min(col, lines[row].count) } else { col = 0 } }
    public mutating func down() {
        if row + 1 < lines.count { row += 1; col = min(col, lines[row].count) } else { col = lines[row].count }
    }
    public mutating func home() { col = 0 }
    public mutating func end() { col = lines[row].count }
    public mutating func moveToStart() { row = 0; col = 0 }

    /// Deletes from the cursor back to the start of the line (Ctrl-U).
    public mutating func deleteToLineStart() { lines[row].removeSubrange(0..<col); col = 0 }

    /// The text wrapped to `width` columns, and where the cursor is in it.
    public func layout(width: Int) -> (rows: [String], cursorRow: Int, cursorCol: Int) {
        let width = max(width, 1)
        var rows: [String] = []
        var cursorRow = 0, cursorCol = 0
        for (r, line) in lines.enumerated() {
            var current = ""
            var used = 0
            var chunkStart = rows.count
            if line.isEmpty { rows.append("") }
            for (i, c) in line.enumerated() {
                let w = TextWidth.of(c)
                if used + w > width { rows.append(current); current = ""; used = 0 }
                if r == row, i == col { cursorRow = rows.count; cursorCol = used }
                current.append(c)
                used += w
                if i == line.count - 1 { rows.append(current) }
            }
            if r == row, col >= line.count {
                // Cursor after the last character: on the last chunk, or the next row if it is full.
                if line.isEmpty { cursorRow = chunkStart; cursorCol = 0 }
                else if used >= width { rows.append(""); cursorRow = rows.count - 1; cursorCol = 0 }
                else { cursorRow = rows.count - 1; cursorCol = used }
            }
            chunkStart = rows.count
        }
        return (rows, cursorRow, cursorCol)
    }

    /// Keeps `scroll` so that the cursor row is inside a window of `height` rows.
    public mutating func scrollToCursor(width: Int, height: Int) {
        let cursor = layout(width: width).cursorRow
        if cursor < scroll { scroll = cursor }
        if cursor >= scroll + height { scroll = cursor - height + 1 }
    }
}
