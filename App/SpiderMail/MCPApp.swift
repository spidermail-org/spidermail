import Foundation
import SpiderMCP
import SpiderStore

/// Agent access settings (Settings > Agents). Both off by default. Stored in the app's own
/// preferences, which the MCP server process (the same app) reads on every tool call.
enum AgentSettings {
    static let readKey = "agentsAllowRead"
    static let changesKey = "agentsAllowChanges"
    /// Account ids agents may not see at all (everything else is visible when reading is on).
    static let hiddenAccountsKey = "agentsHiddenAccounts"

    static var hiddenAccounts: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: hiddenAccountsKey) ?? [])
    }

    static func setHidden(_ hidden: Bool, account: String) {
        var set = hiddenAccounts
        if hidden { set.insert(account) } else { set.remove(account) }
        UserDefaults.standard.set(set.sorted(), forKey: hiddenAccountsKey)
    }

    /// The `spider` commands show mail without the agent rules (they are the user's own). An
    /// agent with a shell could run them too, so without a terminal attached they need this
    /// switch. A speed bump, not a wall: a program can fake a terminal.
    static let scriptsKey = "agentsAllowScripts"
    static var allowsScripts: Bool { UserDefaults.standard.bool(forKey: scriptsKey) }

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
                    accounts: {
                        let hidden = AgentSettings.hiddenAccounts
                        return AccountRegistry.load().filter { !hidden.contains($0.id) }
                            .map { AgentAccount(id: $0.id, email: $0.email, displayName: $0.displayName) }
                    },
                    permissions: { AgentSettings.permissions },
                    engineRunning: { EngineLock.isHeldElsewhere })
                let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
                let server = MCPServer(provider: tools, version: version)
                // readLine splits on line feeds only. `bytes.lines` also splits on U+2028, U+2029 and
                // U+0085, which may appear raw inside a JSON string and would cut a message in two.
                while let line = readLine(strippingNewline: true) {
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

    /// `Spider Mail --cli <command> ...`: the scriptable `spider` commands. The Mac's own user,
    /// so no agent settings apply; like the MCP server it only reads the store and queues changes.
    static func runCLI(_ arguments: [String]) -> Never {
        guard isatty(STDIN_FILENO) == 1 || isatty(STDOUT_FILENO) == 1 || isatty(STDERR_FILENO) == 1 || AgentSettings.allowsScripts else {
            FileHandle.standardError.write(Data("""
                spider: no terminal is attached, so this looks like a script or an agent. To allow that, turn on \
                "Let scripts use the spider command" in Spider Mail > Settings > Agents. (Agents should use the MCP \
                server, which follows the agent settings.)\n
                """.utf8))
            exit(2)
        }
        Task.detached {
            do {
                guard let key = try Keychain.read(service: AccountConfig.storeKeyService, account: "default") else {
                    fail("Spider Mail has no mail yet. Open the app and add an account first.")
                }
                let store = try MailStore(path: AppPaths.storeFile.path, key: key)
                let tools = MailTools(
                    store: store,
                    accounts: { AccountRegistry.load().map { AgentAccount(id: $0.id, email: $0.email, displayName: $0.displayName) } },
                    permissions: { AgentPermissions(read: true, changes: true) },
                    engineRunning: { EngineLock.isHeldElsewhere }, asUser: true)
                let outcome = await MailCLI.run(arguments, tools: tools) {
                    String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
                }
                let handle = outcome.exitCode == 0 ? FileHandle.standardOutput : FileHandle.standardError
                handle.write(Data((outcome.output + "\n").utf8))
                exit(outcome.exitCode)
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
