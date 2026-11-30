import Foundation
import SpiderMCP
import SpiderStore

/// Agent access settings (Settings > Agents). Both off by default. Stored in the app's own
/// preferences, which the MCP server process (the same app) reads on every tool call.
enum AgentSettings {
    static let readKey = "agentsAllowRead"
    static let changesKey = "agentsAllowChanges"

    static var permissions: AgentPermissions {
        #if DEBUG
        // Development only: test the server without changing the saved setting.
        if let dev = ProcessInfo.processInfo.environment["SPIDER_DEV_AGENTS"] {
            return AgentPermissions(read: dev == "read" || dev == "changes", changes: dev == "changes")
        }
        #endif
        let defaults = UserDefaults.standard
        let read = defaults.bool(forKey: readKey)
        return AgentPermissions(read: read, changes: read && defaults.bool(forKey: changesKey))
    }
}

/// `Spider Mail --mcp`: the MCP server for AI agents, over stdin/stdout. It runs inside the app's
/// executable because only the signed, sandboxed app can open the encrypted store. It opens no
/// network connection and is not a sync engine: it reads the store and queues changes for the
/// running app (see `AppModel.watchExternalChanges`).
enum MCPApp {
    static func run() -> Never {
        Task.detached {
            do {
                guard let key = try Keychain.read(service: AccountConfig.storeKeyService, account: "default") else {
                    fail("Spider Mail has no mail yet. Open the app and add an account first.")
                }
                let store = try MailStore(path: AppPaths.storeFile.path, key: key)
                let tools = MailTools(
                    store: store,
                    accounts: { AccountRegistry.load().map { AgentAccount(id: $0.id, email: $0.email, displayName: $0.displayName) } },
                    permissions: { AgentSettings.permissions },
                    engineRunning: { EngineLock.isHeldElsewhere })
                let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
                let server = MCPServer(provider: tools, version: version)
                for try await line in FileHandle.standardInput.bytes.lines {
                    if let response = await server.handle(line: line) {
                        FileHandle.standardOutput.write(Data((response + "\n").utf8))
                    }
                }
                exit(0)  // the client closed stdin
            } catch {
                fail("\(error)")
            }
        }
        dispatchMain()
    }

    static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("spider-mail mcp: \(message)\n".utf8))
        exit(1)
    }
}
