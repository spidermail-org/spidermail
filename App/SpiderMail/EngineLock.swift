import Darwin
import Foundation

/// Only one process syncs and sends at a time: the window app or the terminal client. Both
/// would otherwise flush the same queued changes (a move sent twice) and hold two sets of IMAP
/// connections. A lock file in the app's own container decides; the OS releases it when the
/// process ends, crash included.
final class EngineLock {
    private let fd: Int32

    private init(fd: Int32) { self.fd = fd }

    /// nil when another Spider Mail process holds the lock.
    static func acquire() -> EngineLock? {
        let path = AppPaths.directory.appendingPathComponent("engine.lock").path
        let fd = open(path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); return nil }
        return EngineLock(fd: fd)
    }

    deinit { close(fd) }

    /// Whether another Spider Mail process (the window app or the terminal client) is syncing.
    static var isHeldElsewhere: Bool {
        guard let probe = acquire() else { return true }
        _ = probe  // released when it goes out of scope
        return false
    }
}
