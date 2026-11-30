import Darwin
import Foundation

/// The controlling terminal: raw mode, alternate screen, size, input. Always restores the
/// terminal on `stop()`, on Ctrl-C (SIGINT), SIGTERM and SIGHUP.
public final class Terminal: @unchecked Sendable {
    private var original = termios()
    private var active = false
    private let input = FileHandle.standardInput
    private let parser = KeyParser()
    private var resizeSource: DispatchSourceSignal?
    nonisolated(unsafe) private static var current: Terminal?

    public init() {}

    /// Why raw mode could not be set (nil when it was).
    public private(set) var rawModeError: String?

    public static var isInteractive: Bool { isatty(STDIN_FILENO) == 1 && isatty(STDOUT_FILENO) == 1 }

    public var size: (width: Int, height: Int) {
        var ws = winsize()
        if ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == 0, ws.ws_col > 0, ws.ws_row > 0 { return (Int(ws.ws_col), Int(ws.ws_row)) }
        return (100, 30)
    }

    /// Raw mode + alternate screen + hidden cursor.
    ///
    /// A sandboxed app may not change terminal settings (tcsetattr fails with EPERM). Then the
    /// terminal must already be raw, set up by the `spider` launcher script with `stty raw -echo`;
    /// `isRaw` says whether keys arrive one by one. The launcher restores the terminal afterwards.
    public func start() {
        guard !active else { return }
        let got = tcgetattr(STDIN_FILENO, &original) == 0
        var raw = original
        raw.c_lflag &= ~tcflag_t(ECHO | ICANON | IEXTEN | ISIG)
        raw.c_iflag &= ~tcflag_t(IXON | ICRNL | BRKINT | INPCK | ISTRIP)
        raw.c_oflag &= ~tcflag_t(OPOST)
        raw.c_cflag |= tcflag_t(CS8)
        withUnsafeMutablePointer(to: &raw.c_cc) { ptr in
            ptr.withMemoryRebound(to: cc_t.self, capacity: Int(NCCS)) { cc in
                cc[Int(VMIN)] = 1
                cc[Int(VTIME)] = 0
            }
        }
        ownsMode = got && tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw) == 0
        rawModeError = ownsMode ? nil : String(cString: strerror(errno))
        var now = termios()
        isRaw = ownsMode || (tcgetattr(STDIN_FILENO, &now) == 0 && (now.c_lflag & tcflag_t(ICANON)) == 0)
        write("\u{1B}[?1049h\u{1B}[?25l\u{1B}[2J")
        active = true
        Terminal.current = self
        for sig in [SIGINT, SIGTERM, SIGHUP] {
            signal(sig) { s in
                Terminal.current?.stop()
                signal(s, SIG_DFL)
                raise(s)
            }
        }
    }

    /// Whether raw mode is in effect (set by us, or by the launcher before we started).
    public private(set) var isRaw = false
    private var ownsMode = false

    /// Back to the user's screen and normal mode.
    public func stop() {
        guard active else { return }
        write("\u{1B}[0m\u{1B}[?25h\u{1B}[?1049l")
        if ownsMode { tcsetattr(STDIN_FILENO, TCSAFLUSH, &original) }
        active = false
    }

    /// Draws a frame; with `cursor`, shows the text cursor there (for typing), else hides it.
    public func draw(_ canvas: Canvas, cursor: (x: Int, y: Int)? = nil) {
        var out = "\u{1B}[?25l" + canvas.ansi
        if let cursor { out += "\u{1B}[\(cursor.y + 1);\(cursor.x + 1)H\u{1B}[?25h" }
        write(out)
    }

    public func write(_ s: String) {
        let data = Data(s.utf8)
        data.withUnsafeBytes { buf in
            var offset = 0
            while offset < buf.count {
                let n = Darwin.write(STDOUT_FILENO, buf.baseAddress! + offset, buf.count - offset)
                if n <= 0 { break }
                offset += n
            }
        }
    }

    /// Calls `onKeys` for each batch of key presses, on a background thread, until `onKeys`
    /// returns false or input ends.
    public func readKeys(_ onKeys: @escaping @Sendable ([Key]) -> Bool) {
        Thread.detachNewThread { [parser] in
            var buffer = [UInt8](repeating: 0, count: 1024)
            while true {
                let n = read(STDIN_FILENO, &buffer, buffer.count)
                if n <= 0 { break }
                if !onKeys(parser.parse(Array(buffer[0..<n]))) { break }
            }
        }
    }

    /// Calls `handler` on the main queue when the window is resized.
    public func onResize(_ handler: @escaping @Sendable () -> Void) {
        signal(SIGWINCH, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGWINCH, queue: .main)
        source.setEventHandler(handler: handler)
        source.resume()
        resizeSource = source
    }
}
