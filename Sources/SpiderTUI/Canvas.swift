import Foundation

/// How a cell looks. Colours are the terminal's own 16-colour palette (so the user's theme,
/// light or dark, decides the actual colours) plus "dim".
public struct Style: Equatable, Sendable {
    public var bold = false
    public var dim = false
    public var italic = false
    public var underline = false
    public var reverse = false
    public var foreground: Color?
    public var background: Color?

    public enum Color: Int, Sendable { case black, red, green, yellow, blue, magenta, cyan, white, gray = 8 }

    public init(bold: Bool = false, dim: Bool = false, italic: Bool = false, underline: Bool = false, reverse: Bool = false,
                foreground: Color? = nil, background: Color? = nil) {
        self.bold = bold; self.dim = dim; self.italic = italic; self.underline = underline; self.reverse = reverse
        self.foreground = foreground; self.background = background
    }

    public static let plain = Style()

    var sgr: String {
        var codes = ["0"]
        if bold { codes.append("1") }
        if dim { codes.append("2") }
        if italic { codes.append("3") }
        if underline { codes.append("4") }
        if reverse { codes.append("7") }
        if let f = foreground { codes.append(f == .gray ? "90" : String(30 + f.rawValue)) }
        if let b = background { codes.append(b == .gray ? "100" : String(40 + b.rawValue)) }
        return "\u{1B}[" + codes.joined(separator: ";") + "m"
    }
}

/// A frame being drawn: a grid of cells. A wide character fills its cell and marks the next one
/// as its continuation.
public struct Canvas: Sendable {
    public struct Cell: Equatable, Sendable {
        public var character: Character = " "
        public var style: Style = .plain
        /// The right half of a wide character drawn in the cell before.
        public var continuation = false
    }

    public let width: Int
    public let height: Int
    var cells: [Cell]

    public init(width: Int, height: Int) {
        self.width = max(width, 1); self.height = max(height, 1)
        cells = Array(repeating: Cell(), count: self.width * self.height)
    }

    /// Writes text at (x, y), clipped to `maxWidth` columns (and the canvas). Returns columns used.
    @discardableResult
    public mutating func text(_ s: String, x: Int, y: Int, maxWidth: Int? = nil, style: Style = .plain) -> Int {
        guard y >= 0, y < height, x < width else { return 0 }
        let limit = min(maxWidth ?? (width - x), width - x)
        guard limit > 0 else { return 0 }
        let clipped = TextWidth.truncate(s, to: limit)
        var col = x
        for c in clipped {
            let w = TextWidth.of(c)
            if w == 0 { continue }
            if col + w > x + limit { break }
            if col >= 0 {
                cells[y * width + col] = Cell(character: c, style: style)
                if w == 2, col + 1 < width { cells[y * width + col + 1] = Cell(character: " ", style: style, continuation: true) }
            }
            col += w
        }
        return col - x
    }

    /// Fills a rectangle with spaces in `style` (for selection bars and backgrounds).
    public mutating func fill(x: Int, y: Int, width w: Int, height h: Int = 1, style: Style) {
        for row in max(y, 0)..<min(y + h, height) {
            for col in max(x, 0)..<min(x + w, width) {
                cells[row * width + col] = Cell(character: " ", style: style)
            }
        }
    }

    /// Restyles cells in a row without changing their text (keeps what was drawn, adds the bar).
    public mutating func highlight(x: Int, y: Int, width w: Int, style: Style) {
        guard y >= 0, y < height else { return }
        for col in max(x, 0)..<min(x + w, width) {
            var cell = cells[y * width + col]
            cell.style.reverse = style.reverse
            if let b = style.background { cell.style.background = b }
            if style.bold { cell.style.bold = true }
            cells[y * width + col] = cell
        }
    }

    public mutating func vline(x: Int, y: Int, height h: Int, style: Style = Style(dim: true)) {
        for row in max(y, 0)..<min(y + h, height) where x >= 0 && x < width {
            cells[row * width + x] = Cell(character: "│", style: style)
        }
    }

    public mutating func hline(x: Int, y: Int, width w: Int, style: Style = Style(dim: true)) {
        guard y >= 0, y < height else { return }
        for col in max(x, 0)..<min(x + w, width) { cells[y * width + col] = Cell(character: "─", style: style) }
    }

    public func cell(x: Int, y: Int) -> Cell { cells[y * width + x] }

    /// The frame as plain text, one line per row (for tests and snapshots).
    public var plainText: String {
        (0..<height).map { row in
            String((0..<width).compactMap { col -> Character? in
                let cell = cells[row * width + col]
                return cell.continuation ? nil : cell.character
            }).replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        }.joined(separator: "\n")
    }

    /// The frame as terminal output: cursor home, every row, styles only where they change.
    public var ansi: String {
        var out = "\u{1B}[H"
        var current: Style? = nil
        for row in 0..<height {
            out += "\u{1B}[\(row + 1);1H"
            for col in 0..<width {
                let cell = cells[row * width + col]
                if cell.continuation { continue }
                if cell.style != current { out += cell.style.sgr; current = cell.style }
                out.append(cell.character)
            }
        }
        return out + "\u{1B}[0m"
    }
}
