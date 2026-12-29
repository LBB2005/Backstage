import Foundation
import Testing
@testable import BackstageCore

private let now = Date(timeIntervalSinceReferenceDate: 0)
private let demo = AppIdentity(name: "Demo", bundleID: "com.me.demo", path: "/work/build/Demo.app")

private func opener(_ target: OpenTarget, sent: TimeInterval = 0, heard: TimeInterval = 0, launched: TimeInterval = 1, app: AppIdentity = demo) -> Assistant? {
    var book = HintBook()
    book.add(Hint(assistant: .claude, target: target, foreground: false, sent: now + sent), at: now + heard)
    return book.take(for: app, launchedAt: now + launched) { $0 == "pdf" ? "/System/Applications/Preview.app" : nil }?.assistant
}

@Suite struct HintBookTests {
    @Test(arguments: [OpenTarget.app("/work/build/Demo.app"), .app("Demo"), .app("demo.app"), .bundleID("com.me.Demo")])
    func `a hint finds its app however it was named`(target: OpenTarget) {
        #expect(opener(target) == .claude)
    }

    @Test(arguments: [OpenTarget.app("/other/Demo.app"), .app("Dem"), .bundleID("com.me"), .document(fileExtension: "pdf"), .document(fileExtension: "zzz")])
    func `a hint about something else is not used`(target: OpenTarget) {
        #expect(opener(target) == nil)
    }

    @Test func `a document leads to the app that opens it`() {
        let preview = AppIdentity(name: "Preview", bundleID: "com.apple.Preview", path: "/System/Applications/Preview.app")
        #expect(opener(.document(fileExtension: "pdf"), app: preview) == .claude)
    }

    @Test func `an app that was already running, or started much later, is not blamed on the assistant`() {
        #expect(opener(.app("Demo"), sent: 100, heard: 100, launched: 0) == nil)
        #expect(opener(.app("Demo"), launched: 31) == nil)
    }

    @Test func `a hint read late on a busy Mac still counts`() {
        #expect(opener(.app("Demo"), heard: 5, launched: 0.3) == .claude)
    }

    @Test func `stale hints and ones from the future are dropped`() {
        #expect(opener(.app("Demo"), heard: 31) == nil)
        #expect(opener(.app("Demo"), sent: 10, heard: 0, launched: 11) == nil)
    }

    @Test func `each hint explains one launch`() {
        var book = HintBook()
        book.add(Hint(assistant: .codex, target: .app("Demo"), foreground: false, sent: now), at: now)
        #expect(book.take(for: demo, launchedAt: now) { _ in nil } != nil)
        #expect(book.take(for: demo, launchedAt: now) { _ in nil } == nil)
    }
}

@Suite struct ProcessTreeTests {
    @Test func `a start time is found for a program that was run directly`() throws {
        let started = try #require(ProcessTree.startTime(of: getpid()))
        #expect(started <= .now)
        #expect(started > .now - 3600)
    }

    @Test func `parents are found, and macOS itself has none`() throws {
        #expect(ProcessTree.ancestors(of: getpid()).first == getppid())
        #expect(ProcessTree.path(of: getpid()) != nil)
        #expect(ProcessTree.ancestors(of: 1).isEmpty)
    }
}

@Suite struct JournalTests {
    @Test func `names are kept short and on one line`() {
        var journal = Journal(since: now)
        journal.add(app: "Bad\nname" + String(repeating: "x", count: 99), assistant: .claude, outcome: .notSure(.unknownOpener), at: now)
        #expect(journal.entries[0].app.hasPrefix("Badname"))
        #expect(journal.entries[0].app.count == 40)
    }

    @Test func `old entries are dropped and the list can't grow forever`() {
        var journal = Journal(since: now)
        journal.add(app: "Old", assistant: nil, outcome: .notSure(.unknownOpener), at: now)
        for number in 0..<600 {
            journal.add(app: "New \(number)", assistant: nil, outcome: .notSure(.unknownOpener), at: now + Journal.keptFor + 1)
        }
        #expect(journal.entries.count == 500)
        #expect(!journal.entries.contains { $0.app == "Old" })
    }

    @Test func `the list survives a restart, private to this account`() throws {
        let path = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        var journal = Journal(since: now)
        journal.countSwitch()
        journal.add(app: "Demo", assistant: .cursor, outcome: .wouldSendBack(.typingCarriedOn), at: now)
        journal.toggleWrong(journal.entries[0].id)
        try journal.save(to: path)
        #expect(Journal.load(from: path, now: .now) == journal)
        #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o600)

        try Data("junk".utf8).write(to: URL(filePath: path))
        #expect(Journal.load(from: path, now: now) == Journal(since: now))
    }
}
