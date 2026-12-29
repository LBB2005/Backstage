import Testing
@testable import BackstageCore

@Suite struct AssistantTests {
    @Test(arguments: [
        ("CLAUDE_CODE_CHILD_SESSION", "1", Assistant.claude),
        ("CODEX_THREAD_ID", "abc", .codex),
        ("CURSOR_AGENT", "1", .cursor),
        ("GEMINI_CLI", "1", .gemini),
        ("AI_AGENT", "newtool_1_agent", .other),
    ])
    func `each assistant is recognised by its marker`(name: String, value: String, expected: Assistant) {
        #expect(Assistant(environment: [name: value]) == expected)
    }

    @Test func `a person's terminal is not an assistant`() {
        #expect(Assistant(environment: ["PATH": "/usr/bin", "TERM": "xterm"]) == nil)
        // Editors set CLAUDECODE in terminals the person types in, so it must not count.
        #expect(Assistant(environment: ["CLAUDECODE": "1"]) == nil)
        #expect(Assistant(environment: ["CURSOR_AGENT": ""]) == nil)
        #expect(Assistant(environment: ["CURSOR_AGENT": "0"]) == nil)
    }

    @Test(arguments: [
        ("/Users/me/Library/Application Support/Claude/claude-code/2.1/claude.app/Contents/MacOS/claude", Assistant.claude),
        ("/Users/me/.local/share/claude/versions/2.1.357", .claude),
        ("/opt/homebrew/bin/codex", .codex),
        ("/Users/me/.local/share/cursor-agent/versions/2026.10.22/node", .cursor),
        ("/opt/homebrew/bin/gemini", .gemini),
    ])
    func `an assistant program is recognised by its path`(path: String, expected: Assistant) {
        #expect(Assistant(executablePath: path) == expected)
    }

    @Test(arguments: [
        "/Applications/Claude.app/Contents/MacOS/Claude",
        "/Applications/Cursor.app/Contents/MacOS/Cursor",
        "/bin/zsh",
        "/Users/me/code/claude-notes/app",
    ])
    func `desktop apps the person uses are not treated as an assistant at work`(path: String) {
        #expect(Assistant(executablePath: path) == nil)
    }
}
