/// An AI coding assistant that can open apps on this Mac.
public enum Assistant: String, Codable, CaseIterable, Sendable {
    case claude, codex, cursor, gemini, other

    public var name: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .cursor: "Cursor"
        case .gemini: "Gemini"
        case .other: "An assistant"
        }
    }

    /// Variables each assistant sets in the shells it runs commands in, checked in this order.
    /// `CLAUDECODE` is left out on purpose: editors also set it in terminals the person types in.
    static let markers: [(name: String, assistant: Assistant)] = [
        ("CLAUDE_CODE_CHILD_SESSION", .claude),
        ("CODEX_THREAD_ID", .codex),
        ("CODEX_CI", .codex),
        ("CURSOR_AGENT", .cursor),
        ("GEMINI_CLI", .gemini),
        ("AI_AGENT", .other),
    ]

    /// The assistant whose shell has this environment, or nil for a person's own terminal.
    public init?(environment: [String: String]) {
        for marker in Self.markers {
            if let value = environment[marker.name], !["", "0", "false"].contains(value) {
                self = marker.assistant
                return
            }
        }
        return nil
    }

    /// The assistant this program is, or nil. The Claude, ChatGPT and Cursor desktop apps don't count:
    /// the person uses those directly, so what they open may be the person's own click.
    public init?(executablePath path: String) {
        let name = path.split(separator: "/").last.map(String.init) ?? ""
        if name == "claude" || path.contains("/.local/share/claude/versions/") {
            self = .claude
        } else if name == "codex" {
            self = .codex
        } else if name == "cursor-agent" || path.contains("/cursor-agent/versions/") {
            self = .cursor
        } else if name == "gemini" {
            self = .gemini
        } else {
            return nil
        }
    }
}
