import Foundation
import SpiderStore

/// The scriptable `spider` commands (`spider list`, `spider search invoice --json`, ...). They run
/// as the Mac's own user over the same tools the MCP server uses, with nothing hidden.
public enum MailCLI {
    public static let help = """
        spider                      open the terminal mail client
        spider accounts             accounts and folders with unread counts
        spider list [folder]        newest messages (default: inbox; also flagged, sent, drafts, archive, trash, junk, or a folder name)
        spider search <words>       search mail on this Mac (filters: from:x is:unread is:flagged has:attachment)
        spider read <id>            print a message (--thread for the whole conversation)
        spider archive <id>...      archive        spider trash <id>...       move to Trash
        spider flag <id>...         flag           spider unflag <id>...
        spider mark-read <id>...                   spider mark-unread <id>...
        spider draft --to a@x,b@y --subject "..." --body "..."   save a draft (--reply <id> to answer a message; --body - reads stdin)

        Options: --account <email>   --unread   --limit <n>   --json
        Changes are queued; the Spider Mail app sends them (at once if it is open). Nothing is sent as mail by these commands.
        Exit codes: 0 ok, 1 failed, 2 wrong usage.
        """

    public struct Outcome: Equatable, Sendable {
        public var output: String
        public var exitCode: Int32
    }

    public static func run(_ arguments: [String], tools: MailTools, stdin: () -> String = { "" }) async -> Outcome {
        var args = arguments
        guard !args.isEmpty else { return Outcome(output: help, exitCode: 2) }
        let command = args.removeFirst()
        if ["help", "--help", "-h"].contains(command) { return Outcome(output: help, exitCode: 0) }

        // Options.
        var options: [String: String] = [:]
        var flags: Set<String> = []
        var positional: [String] = []
        var i = 0
        let valued: Set<String> = ["--account", "--limit", "--to", "--cc", "--subject", "--body", "--reply"]
        while i < args.count {
            let a = args[i]
            if valued.contains(a) {
                guard i + 1 < args.count else { return Outcome(output: "spider: \(a) needs a value", exitCode: 2) }
                options[a] = args[i + 1]
                i += 2
            } else if a.hasPrefix("--") {
                guard ["--json", "--unread", "--thread"].contains(a) else { return Outcome(output: "spider: unknown option \(a)\n\n\(help)", exitCode: 2) }
                flags.insert(a)
                i += 1
            } else {
                positional.append(a)
                i += 1
            }
        }
        func ids() -> AnyJSON? {
            let numbers = positional.compactMap { Double($0) }
            return numbers.count == positional.count && !numbers.isEmpty ? .array(numbers.map { .number($0) }) : nil
        }
        var call: [String: AnyJSON] = [:]
        if let account = options["--account"] { call["account"] = .string(account) }
        if let limit = options["--limit"] {
            guard let n = Double(limit) else { return Outcome(output: "spider: --limit needs a number", exitCode: 2) }
            call["limit"] = .number(n)
        }
        let tool: String
        switch command {
        case "accounts": tool = "list_accounts"
        case "list":
            tool = "list_mail"
            if let folder = positional.first { call["folder"] = .string(positional.count > 1 ? positional.joined(separator: " ") : folder) }
            if flags.contains("--unread") { call["unread_only"] = true }
        case "search":
            guard !positional.isEmpty else { return Outcome(output: "spider: search needs something to search for", exitCode: 2) }
            tool = "search_mail"
            call["query"] = .string(positional.joined(separator: " "))
        case "read":
            guard positional.count == 1, let id = Double(positional[0]) else { return Outcome(output: "spider: read needs one message id", exitCode: 2) }
            tool = "read_message"
            call["id"] = .number(id)
            if flags.contains("--thread") { call["include_thread"] = true }
        case "archive", "trash", "flag", "unflag", "mark-read", "mark-unread":
            guard let list = ids() else { return Outcome(output: "spider: \(command) needs message ids (numbers from list or search)", exitCode: 2) }
            call["ids"] = list
            switch command {
            case "archive": tool = "archive"
            case "trash": tool = "trash"
            case "flag", "unflag": tool = "set_flag"; call["flagged"] = .bool(command == "flag")
            default: tool = "mark_read"; call["read"] = .bool(command == "mark-read")
            }
        case "draft":
            tool = "create_draft"
            let body = options["--body"] == "-" ? stdin() : (options["--body"] ?? "")
            guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return Outcome(output: "spider: draft needs --body (or --body - with text on stdin)", exitCode: 2) }
            call["body"] = .string(body)
            for key in ["--to", "--cc"] {
                if let value = options[key] { call[String(key.dropFirst(2))] = .array(value.split(separator: ",").map { .string($0.trimmingCharacters(in: .whitespaces)) }) }
            }
            if let subject = options["--subject"] { call["subject"] = .string(subject) }
            if let reply = options["--reply"] {
                guard let id = Double(reply) else { return Outcome(output: "spider: --reply needs a message id", exitCode: 2) }
                call["reply_to_id"] = .number(id)
            }
        default:
            return Outcome(output: "spider: unknown command \(command)\n\n\(help)", exitCode: 2)
        }

        let result = await tools.call(tool, arguments: .object(call), client: "spider")
        if result.isError { return Outcome(output: "spider: \(result.text)", exitCode: 1) }
        if flags.contains("--json") || !["list_mail", "search_mail", "list_accounts"].contains(tool) {
            return Outcome(output: result.text, exitCode: 0)
        }
        return Outcome(output: table(result.text, tool: tool), exitCode: 0)
    }

    /// Lists as aligned text for people: id, date, sender, subject (● unread, ⚑ flagged, + attachment).
    static func table(_ json: String, tool: String) -> String {
        guard let value = extractObject(json) else { return json }
        if tool == "list_accounts" {
            var lines: [String] = []
            for account in value["accounts"]?.array ?? [] {
                lines.append(account["email"]?.string ?? "")
                for folder in account["folders"]?.array ?? [] {
                    var unread = 0
                    if case .number(let n)? = folder["unread"] { unread = Int(n) }
                    lines.append("  \(folder["name"]?.string ?? "")\(unread > 0 ? "  \(unread) unread" : "")")
                }
            }
            return lines.joined(separator: "\n")
        }
        let messages = value["messages"]?.array ?? []
        guard !messages.isEmpty else { return "No messages." }
        return messages.map { m -> String in
            var id = 0
            if case .number(let n)? = m["id"] { id = Int(n) }
            let marks = (m["unread"] == .bool(true) ? "●" : " ") + (m["flagged"] == .bool(true) ? "⚑" : " ") + (m["has_attachment"] == .bool(true) ? "+" : " ")
            // Local time for people; --json keeps the ISO 8601 UTC value.
            let date = (m["date"]?.string).flatMap { try? Date($0, strategy: .iso8601) }
                .map { $0.formatted(Date.VerbatimFormatStyle(format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)", timeZone: .current, calendar: .current)) } ?? "                "
            let from = (m["from"]?.string ?? "").components(separatedBy: " <").first ?? ""
            return "\(String(id).padding(toLength: 7, withPad: " ", startingAt: 0))\(marks) \(date)  \(String(from.prefix(24)).padding(toLength: 25, withPad: " ", startingAt: 0))\(m["subject"]?.string ?? "")"
        }.joined(separator: "\n")
    }

    static func extractObject(_ text: String) -> AnyJSON? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), let data = String(text[start...end]).data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(AnyJSON.self, from: data)
    }
}
