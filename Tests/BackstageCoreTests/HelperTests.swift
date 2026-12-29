import Dispatch
import Foundation
import Synchronization
import Testing
@testable import BackstageCore

/// Runs the built stand-in against the real `open`, only with things that don't exist, so nothing appears on screen.
@Suite struct HelperTests {
    private let home: String
    private let folder: BackstageFolder
    private static let missing = "/nonexistent-backstage/Demo.app"

    init() throws {
        // Socket paths have a short limit, so this can't live in the usual long temporary folder.
        home = "/tmp/bs-\(UUID().uuidString.prefix(8))"
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: false)
        folder = BackstageFolder(home: home)
        #expect(folder.prepare())
    }

    private func run(_ tool: String, _ arguments: [String], _ extra: [String: String]) throws -> (status: Int32, error: String) {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.environment = ["HOME": home, "PATH": "/usr/bin:/bin"].merging(extra) { $1 }
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self))
    }

    private var helper: String {
        Bundle(for: Marker.self).bundleURL.deletingLastPathComponent().appending(path: "BackstageOpen").path
    }
    private final class Marker {}

    @Test func `the result is the same as the real open, with Backstage off`() throws {
        defer { try? FileManager.default.removeItem(atPath: home) }
        let real = try run("/usr/bin/open", [Self.missing], [:])
        let person = try run(helper, [Self.missing], [:])
        let claude = try run(helper, [Self.missing], ["CLAUDE_CODE_CHILD_SESSION": "1"])
        #expect(real.status != 0)
        #expect(person == real)
        #expect(claude == real)
    }

    @Test func `the app hears about assistants, not about the person, and nothing while paused`() async throws {
        defer { try? FileManager.default.removeItem(atPath: home) }
        let heard = Mutex<[Hint]>([])
        let queue = DispatchQueue(label: "test")
        let source = try #require(HintSocket.listen(at: folder.socket, queue: queue) { hint in heard.withLock { $0.append(hint) } })
        defer { source.cancel() }

        _ = try run(helper, [Self.missing], [:])
        _ = try run(helper, [Self.missing], ["CODEX_THREAD_ID": "abc"])
        folder.setPaused(true)
        _ = try run(helper, [Self.missing], ["GEMINI_CLI": "1"])
        folder.setPaused(false)
        _ = try run(helper, ["-a", "No Such App 123"], ["CURSOR_AGENT": "1"])

        try await Task.sleep(for: .milliseconds(200))
        let hints = heard.withLock { $0 }
        #expect(hints.map(\.assistant) == [.codex, .cursor])
        #expect(hints.map(\.target) == [.app(Self.missing), .app("No Such App 123")])
        #expect(hints.allSatisfy { !$0.foreground && abs($0.sent.timeIntervalSinceNow) < 30 })
    }

    @Test func `the folder and socket are closed to other accounts`() throws {
        defer { try? FileManager.default.removeItem(atPath: home) }
        let source = try #require(HintSocket.listen(at: folder.socket, queue: .main) { _ in })
        defer { source.cancel() }
        func mode(_ path: String) throws -> Int? {
            try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
        }
        #expect(try mode(folder.path) == 0o700)
        #expect(try mode(folder.socket) == 0o600)
    }
}
