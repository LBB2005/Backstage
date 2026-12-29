import AppKit
import BackstageCore
import Testing
@testable import Backstage

/// Builds the menu without showing it.
@MainActor @Suite struct StatusMenuTests {
    private func titles(paused: Bool, with journal: Journal) throws -> [String] {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).path
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: home) }
        let folder = BackstageFolder(home: home)
        #expect(folder.prepare())
        folder.setPaused(paused)
        try journal.save(to: folder.journal)
        let status = StatusMenu(watcher: Watcher(folder: folder))
        status.menuNeedsUpdate(status.menu)
        return status.menu.items.map { $0.title + ($0.subtitle.map { " | " + $0 } ?? "") }
    }

    @Test func `an empty list says so`() throws {
        let titles = try titles(paused: false, with: Journal(since: .now))
        #expect(titles.contains("On. Keeps AI windows out of your way."))
        #expect(titles.contains("Nothing yet"))
        #expect(titles.contains("Pause"))
    }

    @Test func `jumps show who opened the app and why it counted`() throws {
        var journal = Journal(since: .now)
        journal.add(app: "Demo", assistant: .claude, outcome: .wouldSendBack(.nobodyTouchedAnything), at: .now)
        journal.add(app: "Window", assistant: .codex, outcome: .sentBack(.justOpened), at: .now)
        journal.add(app: "Other", assistant: nil, outcome: .notSure(.unknownOpener), at: .now)
        let titles = try titles(paused: true, with: journal)
        #expect(titles.contains("Jumped up, but not sent back (1)"))
        #expect(titles.contains("Sent back (1)"))
        #expect(titles.contains { $0.hasPrefix("Demo · Claude · ") && $0.hasSuffix("| Jumped up while you weren't touching anything") })
        #expect(titles.contains { $0.hasPrefix("Other · ") })
        #expect(titles.contains("Paused"))
        #expect(titles.contains("Resume"))
    }

    @Test func `input times can be read without any permission`() {
        #expect(InputState.idle >= 0)
        #expect(InputState.clickAge.isFinite)
        #expect(InputState.keyAge.isFinite)
        #expect(InputState.keyCount > 0)
    }
}
