import Foundation

/// Timing notes from the sync engine, for finding out where time goes between a message reaching
/// the server and showing here. Nothing is recorded unless a sink is set (Debug builds of the app
/// print them); lines name folders and counts, never mail content.
public enum SyncTrace {
    nonisolated(unsafe) public static var sink: (@Sendable (String) -> Void)?
    static func note(_ message: @autoclosure () -> String) { sink?(message()) }
}
