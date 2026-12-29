import Foundation
import Testing
@testable import BackstageCore

private let now = Date(timeIntervalSinceReferenceDate: 0)
private let claude = ["CLAUDE_CODE_CHILD_SESSION": "1", "HOME": "/Users/me"]

private func plan(_ arguments: [String], _ environment: [String: String] = claude) -> OpenPlan {
    OpenPlan(arguments: arguments, environment: environment, workingDirectory: "/work", now: now, isDirectory: { $0 == "/work/folder" })
}

@Suite struct OpenPlanTests {
    @Test(arguments: [["."], ["-a", "Safari"], ["-n", "App.app", "--args", "-g"], [], ["https://example.com"]])
    func `a person's own open is never changed`(arguments: [String]) {
        let result = plan(arguments, ["HOME": "/Users/me"])
        #expect(!result.isQuiet)
        #expect(result.removedVariables.isEmpty)
        #expect(result.hint == nil)
    }

    @Test func `an assistant's app opens in the background, whatever is passed on to it`() {
        let result = plan(["-n", "My App.app", "--args", "--name", "a b", "https://x.y/?a=1&b=2"])
        #expect(result.isQuiet)
        #expect(result.hint == Hint(assistant: .claude, target: .app("/work/My App.app"), foreground: false, sent: now))
    }

    @Test(arguments: [
        ["https://github.com/login/device"], ["-a", "Google Chrome", "https://accounts.example.com"],
        ["-u", "http://example.com"], ["x-apple.systempreferences:com.apple.preference.security"], ["mailto:a@b.c"],
    ])
    func `web links and settings pages stay visible so sign-ins are not missed`(arguments: [String]) {
        let result = plan(arguments)
        #expect(!result.isQuiet)
        #expect(result.hint == nil)
    }

    @Test(arguments: ["http://localhost:3000", "http://127.0.0.1:8080/x", "http://[::1]:5173", "http://app.localhost:3000", "file:///work/a.html"])
    func `pages the assistant serves from this Mac open quietly`(link: String) {
        #expect(plan([link]).isQuiet)
    }

    @Test func `the assistant can ask for the front on purpose`() {
        let result = plan(["-a", "Xcode"], claude.merging(["BACKSTAGE_FOREGROUND": "1"]) { $1 })
        #expect(!result.isQuiet)
        #expect(result.hint == Hint(assistant: .claude, target: .app("Xcode"), foreground: true, sent: now))
    }

    @Test func `markers are not passed on to the opened app`() {
        // Otherwise a terminal opened by an assistant would make the person's own `open` look like the assistant's.
        let result = plan(["-a", "Terminal"], ["CLAUDE_CODE_CHILD_SESSION": "1", "AI_AGENT": "x", "HOME": "/Users/me"])
        #expect(Set(result.removedVariables) == ["CLAUDE_CODE_CHILD_SESSION", "AI_AGENT"])
    }

    @Test(arguments: [
        (["-a", "Safari"], OpenTarget.app("Safari")),
        (["-na", "Preview", "x.pdf"], .app("Preview")),
        (["-aPreview", "x.pdf"], .app("Preview")),
        (["-b", "com.apple.Safari"], .bundleID("com.apple.Safari")),
        (["-W", "build/Demo.app/"], .app("/work/build/Demo.app")),
        (["/Applications/Demo.app"], .app("/Applications/Demo.app")),
        (["~/x.app"], .app("/work/~/x.app")),
        (["--env", "A=B", "--stdout", "/tmp/o", "Demo.app"], .app("/work/Demo.app")),
        (["report.PDF"], .document(fileExtension: "pdf")),
        (["-e", ".env"], .app("TextEdit")),
        (["-R", "a.txt"], .app("Finder")),
        (["folder"], .app("Finder")),
        (["-t", "a.md"], .document(fileExtension: "txt")),
    ])
    func `the app being opened is worked out from the command`(arguments: [String], expected: OpenTarget) {
        #expect(plan(arguments).hint?.target == expected)
    }

    @Test func `a command that opens nothing sends no hint`() {
        #expect(plan([]).hint == nil)
        #expect(plan(["--help"]).hint == nil)
        #expect(plan(["-h", "NSView.h"]).hint == nil)
    }
}

@Suite struct HintTests {
    @Test func `a hint survives the trip`() throws {
        let hint = Hint(assistant: .codex, target: .app("/work/Demo.app"), foreground: false)
        #expect(Hint(message: try #require(hint.message)) == hint)
    }

    @Test func `junk is dropped`() {
        #expect(Hint(message: Array("hello".utf8)) == nil)
        #expect(Hint(message: []) == nil)
        #expect(Hint(message: Array(repeating: 65, count: Hint.maximumSize + 1)) == nil)
        #expect(Hint(assistant: .claude, target: .app(String(repeating: "a", count: 5000)), foreground: false).message == nil)
    }
}
