import Foundation
import Logging

/// Log output policy. SwiftMail logs connection details (server host, folder names) at
/// info/debug level; by default only warnings and errors are written, to stderr, and
/// nothing is ever sent anywhere. Set SPIDER_LOG_LEVEL=debug|info|warning|error to change it.
public enum SpiderLogging {
    /// Configures logging once per process. Safe to touch from several places.
    public static let bootstrap: Void = {
        let raw = ProcessInfo.processInfo.environment["SPIDER_LOG_LEVEL"]?.lowercased() ?? ""
        let level = Logger.Level(rawValue: raw) ?? .warning
        LoggingSystem.bootstrap { label in
            var handler = StreamLogHandler.standardError(label: label)
            handler.logLevel = level
            return handler
        }
    }()
}
