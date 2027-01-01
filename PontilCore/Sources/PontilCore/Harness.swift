import Foundation

/// The two programs that bring their own model and their own login: Claude Code and Codex. Pontil only starts them and lends them its tools.
public enum Harness: String, Codable, Sendable, CaseIterable {
    case claude, codex

    public var name: String { self == .claude ? "Claude Code" : "Codex" }
    public var maker: String { self == .claude ? "Anthropic" : "OpenAI" }
    public var command: String { rawValue }

    /// Who has to have signed the program.
    public var team: String { self == .claude ? "Q6L2SF6YDW" : "2DC432GLL2" }

    /// Where the newest version for Apple silicon is described.
    public var listing: URL { URL(string: "https://registry.npmjs.org/" + (self == .claude ? "@anthropic-ai/claude-code-darwin-arm64/latest" : "@openai/codex/latest"))! }

    /// Codex describes its version for Macs under a number of its own.
    public func macListing(_ version: String) -> URL? {
        self == .claude ? nil : version.wholeMatch(of: /[0-9]+(?:\.[0-9]+)*/) == nil ? nil : URL(string: "https://registry.npmjs.org/@openai/codex/\(version)-darwin-arm64")
    }

    /// The program inside the package.
    public var program: String { self == .claude ? "package/claude" : "package/vendor/aarch64-apple-darwin/bin/codex" }

    /// Places where people install it themselves.
    public func usualPlaces(home: String) -> [String] {
        [home + "/.local/bin/", "/opt/homebrew/bin/", "/usr/local/bin/", home + "/.\(rawValue)/local/", home + "/.\(rawValue)/bin/", home + "/.npm-global/bin/", home + "/.bun/bin/", home + "/.volta/bin/"].map { $0 + command }
    }

    public var loginArguments: [String] { self == .claude ? ["auth", "login"] : ["login"] }
    public var statusArguments: [String] { self == .claude ? ["auth", "status"] : ["login", "status"] }

    /// Whether the answer to `statusArguments` means that someone is signed in, and who.
    public func isLoggedIn(_ output: String, status: Int32) -> Bool {
        if self == .claude, let start = output.firstIndex(of: "{"), let reply = JSONValue(text: String(output[start...])) { return reply["loggedIn"]?.flag ?? false }
        return status == 0 && output.localizedCaseInsensitiveContains("logged in") && !output.localizedCaseInsensitiveContains("not logged in")
    }

    /// What to start it with. Its own tools for files and commands are switched off, and so is everything else it finds on the Mac.
    /// `features` is what Codex itself lists, because it refuses to start over a name it doesn't know.
    public func arguments(model: String, instructions: String, server: URL, session: String?, features: String = "") -> [String] {
        var list: [String]
        switch self {
        case .claude:
            let entry: JSONValue = ["type": "http", "url": .string(server.absoluteString), "headers": ["Authorization": "Bearer ${PONTIL_TOOL_KEY}"]]
            let servers: JSONValue = ["mcpServers": ["pontil": entry]]
            list = ["-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages", "--tools", "", "--strict-mcp-config", "--mcp-config", servers.encoded]
            list += ["--allowedTools", "mcp__pontil__*", "--permission-mode", "dontAsk", "--setting-sources", "", "--disable-slash-commands", "--system-prompt", instructions]
            if !model.isEmpty { list += ["--model", model] }
            if let session { list += ["--resume", session] }
        case .codex:
            let options: [(String, JSONValue)] = [
                ("sandbox_mode", "read-only"), ("approval_policy", "never"), ("web_search", "disabled"), ("project_doc_max_bytes", 0), ("developer_instructions", .string(instructions)),
                ("mcp_servers.pontil.url", .string(server.absoluteString)), ("mcp_servers.pontil.bearer_token_env_var", "PONTIL_TOOL_KEY"), ("mcp_servers.pontil.required", true),
                ("mcp_servers.pontil.tool_timeout_sec", 3600), ("mcp_servers.pontil.default_tools_approval_mode", "approve"),
            ]
            list = session == nil ? ["exec"] : ["exec", "resume"]
            list += ["--json", "--skip-git-repo-check", "--ignore-user-config", "--ignore-rules"]
            for (key, value) in options { list += ["-c", "\(key)=\(value.encoded)"] }
            let known = Set(features.split(separator: "\n").compactMap { $0.split(separator: " ").first.map(String.init) })
            for feature in Self.switchedOff where known.contains(feature) { list += ["--disable", feature] }
            if !model.isEmpty { list += ["--model", model] }
            if let session { list.append(session) }
            list.append("-")
        }
        return list
    }

    private static let switchedOff = [
        "shell_tool", "unified_exec", "apps", "plugins", "multi_agent", "multi_agent_v2", "image_generation", "browser_use", "browser_use_external", "in_app_browser", "computer_use",
        "goals", "hooks", "memories", "view_image", "sleep_tool", "skill_mcp_dependency_install", "tool_suggest", "workspace_dependencies", "shell_snapshot",
    ]

    /// What the programs may know about the Mac. A key in the person's settings would be charged instead of their plan.
    public func environment(_ all: [String: String], home: String, toolKey: String) -> [String: String] {
        var kept = all.filter { ["HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG", "LC_ALL", "__CF_USER_TEXT_ENCODING", "HTTPS_PROXY", "HTTP_PROXY", "NO_PROXY", "SSL_CERT_FILE", "NODE_EXTRA_CA_CERTS", "CLAUDE_CONFIG_DIR", "CODEX_HOME"].contains($0.key) }
        kept["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        kept["HOME"] = home
        kept["PONTIL_TOOL_KEY"] = toolKey
        // Questions to the person can take a while, and so can a page.
        kept["MCP_TIMEOUT"] = "30000"
        kept["MCP_TOOL_TIMEOUT"] = "3600000"
        kept["MAX_MCP_OUTPUT_TOKENS"] = "60000"
        kept["DISABLE_AUTOUPDATER"] = "1"
        kept["NO_COLOR"] = "1"
        return kept
    }

    public enum News: Sendable, Equatable {
        case session(String)
        /// More words of the answer.
        case text(String)
        /// Starts a new paragraph after something else came in between.
        case pause
        /// The whole last message, where it doesn't come in pieces.
        case message(String)
        case done
        case failed(String)
    }

    /// Reads one line of what the program prints.
    public func news(_ line: String) -> [News] {
        guard let event = JSONValue(text: line), let type = event["type"]?.text else { return [] }
        switch self {
        case .claude:
            // Helpers of its own would speak here too.
            if let parent = event["parent_tool_use_id"], parent != .null { return [] }
            switch type {
            case "system": return event["subtype"]?.text == "init" ? event["session_id"]?.text.map { [.session($0)] } ?? [] : []
            case "stream_event":
                let inner = event["event"]
                if inner?["type"]?.text == "message_start" { return [.pause] }
                return inner?["delta"]?["type"]?.text == "text_delta" ? inner?["delta"]?["text"]?.text.map { [.text($0)] } ?? [] : []
            case "result":
                if event["is_error"]?.flag == true || event["subtype"]?.text != "success" {
                    return [.failed(event["result"]?.text ?? event["errors"]?[0]?.text ?? "Claude Code stopped without saying why.")]
                }
                return [.done]
            default: return []
            }
        case .codex:
            switch type {
            case "thread.started": return event["thread_id"]?.text.map { [.session($0)] } ?? []
            case "item.completed": return event["item"]?["type"]?.text == "agent_message" ? event["item"]?["text"]?.text.map { [.message($0)] } ?? [] : []
            case "turn.completed": return [.done]
            case "turn.failed": return [.failed(Self.reason(event["error"]?["message"]?.text))]
            default: return []
            }
        }
    }

    /// Codex passes on what its server said, sometimes as JSON inside a sentence.
    private static func reason(_ message: String?) -> String {
        guard let message, !message.isEmpty else { return "Codex stopped without saying why." }
        if let start = message.firstIndex(of: "{"), let inner = JSONValue(text: String(message[start...])) { return inner["error"]?["message"]?.text ?? inner["detail"]?.text ?? message }
        return message
    }
}

/// Cuts what a program prints into lines, however it arrives.
public struct LineBuffer: Sendable {
    private var rest = Data()
    public init() {}

    public mutating func add(_ data: Data) -> [String] {
        // Most pieces belong to one long line, so only the new one is searched.
        guard data.contains(10) else {
            rest.append(data)
            return []
        }
        var parts = (rest + data).split(separator: 10, omittingEmptySubsequences: false)
        rest = Data(parts.removeLast())
        return parts.filter { !$0.isEmpty }.map { String(decoding: $0, as: UTF8.self) }
    }

    /// The last line, if it had no end.
    public mutating func close() -> String? {
        defer { rest = Data() }
        return rest.isEmpty ? nil : String(decoding: rest, as: UTF8.self)
    }
}

extension Harness {
    /// The page for signing in, which the program prints in case the browser doesn't open by itself.
    public func loginPage(in output: String) -> URL? {
        let hosts = self == .claude ? ["claude.ai", "claude.com", "platform.claude.com", "console.anthropic.com"] : ["auth.openai.com"]
        return output.matches(of: /https:\/\/[^\s"'<>]+/).lazy.compactMap { URL(string: String($0.0)) }.first { hosts.contains($0.host() ?? "") }
    }
}
