import AppKit
import Darwin
import SpiderTUI

/// `Spider Mail --tui`: the terminal client. It runs inside the app's own executable because
/// only the signed, sandboxed app can open the encrypted store and its Keychain key.
@MainActor
enum TerminalApp {
    static func run() -> Never {
        // Snapshot mode for development: render one frame as text after mail loads, then exit.
        #if DEBUG
        let snapshot = ProcessInfo.processInfo.environment["SPIDER_TUI_SNAPSHOT"]
        #else
        let snapshot: String? = nil
        #endif
        if snapshot == nil, !Terminal.isInteractive {
            FileHandle.standardError.write(Data("spider: run this in a terminal.\n".utf8))
            exit(2)
        }
        guard let lock = EngineLock.acquire() else {
            FileHandle.standardError.write(Data("""
                spider: Spider Mail is open in its window. Quit it first: the app and the terminal \
                client cannot both sync at once.\n
                """.utf8))
            exit(1)
        }
        // Everything the app logs goes to a file, not over the screen.
        let log = AppPaths.directory.appendingPathComponent("terminal.log").path
        let fd = open(log, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        if fd >= 0 { dup2(fd, STDERR_FILENO); close(fd) }

        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)  // no Dock icon, no menu bar
        let model = AppModel()
        model.headless = true
        let ui = TerminalUI(model: model)
        Task {
            await model.start()
            if model.license == .expired {
                // The terminal is in raw mode: \r\n, and the launcher script restores it on exit.
                FileHandle.standardOutput.write(Data("The Spider Mail free trial has ended. Open the app to enter a licence key.\r\n".utf8))
                exit(1)
            }
        }
        withExtendedLifetime(lock) {}
        Self.lock = lock

        if let snapshot {
            let parts = snapshot.split(separator: "x").compactMap { Int($0) }
            let (w, h) = parts.count == 2 ? (parts[0], parts[1]) : (140, 40)
            Task {
                for _ in 0..<100 where model.messages.isEmpty || !model.accounts.allSatisfy({ model.isConnected($0.id) }) { try? await Task.sleep(for: .milliseconds(100)) }
                ui.selectFirstIfNeeded()
                for key in KeyParser().parse(Array((ProcessInfo.processInfo.environment["SPIDER_TUI_KEYS"] ?? "").utf8)) {
                    _ = ui.handle(key)
                    try? await Task.sleep(for: .milliseconds(300))
                }
                try? await Task.sleep(for: .seconds(2))  // bodies
                print(ui.draw(width: w, height: h).plainText)
                exit(0)
            }
            dispatchMain()
        }

        let terminal = Terminal()
        Self.terminal = terminal
        Self.ui = ui
        terminal.start()
        guard terminal.isRaw else {
            terminal.stop()
            FileHandle.standardError.write(Data("""
                spider: start the terminal client with the spider launcher, which prepares the terminal:
                  "/Applications/Spider Mail.app/Contents/Resources/spider"
                (The app is sandboxed, so it cannot change terminal settings itself.)\n
                """.utf8))
            exit(2)
        }
        #if DEBUG
        if ProcessInfo.processInfo.environment["SPIDER_TUI_DEBUG_KEYS"] != nil {
            var t = termios()
            let canon = tcgetattr(STDIN_FILENO, &t) == 0 ? ((t.c_lflag & tcflag_t(ICANON)) != 0 ? "on" : "off") : "unknown"
            terminal.write("\u{1B}]0;rawmode \(terminal.rawModeError ?? "ok") icanon \(canon) size \(terminal.size.width)x\(terminal.size.height)\u{07}")
        }
        #endif
        terminal.onResize { DispatchQueue.main.async { MainActor.assumeIsolated { TerminalApp.redraw() } } }
        terminal.readKeys { keys in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let ui = TerminalApp.ui else { return }
                    #if DEBUG
                    FileHandle.standardError.write(Data("[spider-tui] keys \(keys)\n".utf8))
                    if ProcessInfo.processInfo.environment["SPIDER_TUI_DEBUG_KEYS"] != nil {
                        TerminalApp.terminal?.write("\u{1B}]0;keys \(keys) mode \(ui.mode)\u{07}")
                    }
                    #endif
                    for key in keys where !ui.handle(key) {
                        TerminalApp.terminal?.stop()
                        exit(0)
                    }
                    TerminalApp.redraw()
                }
            }
            return true
        }
        // Mail arrives in the background: redraw a few times a second (cheap, one frame write).
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in MainActor.assumeIsolated { TerminalApp.redraw() } }
        redraw()
        RunLoop.main.run()  // serves the main queue and the redraw timer (dispatchMain() does not run timers)
        exit(0)
    }

    static var terminal: Terminal?
    static var ui: TerminalUI?

    static func redraw() {
        guard let terminal, let ui else { return }
        let size = terminal.size
        let frame = ui.draw(width: size.width, height: size.height)
        terminal.draw(frame, cursor: ui.cursor)
    }

    nonisolated(unsafe) static var lock: EngineLock?

}
