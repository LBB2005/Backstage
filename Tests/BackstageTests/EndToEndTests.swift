import AppKit
import BackstageCore
import Testing
@testable import Backstage

/// Opens an invisible app through the stand-in, the way an assistant would, with a private copy of the watcher looking on.
@MainActor @Suite(.serialized) struct EndToEndTests {
    private final class Marker {}

    /// Stands in for macOS, so nothing on the real screen moves.
    @MainActor private final class Stage {
        let announcements = NotificationCenter()
        var isRefusing = false
        /// The lock screen counts as asking for one, so the tests can't use the real answer.
        var isAskingForPassword = false
        var brought: [(app: pid_t, way: Switcher.Way, at: Date)] = []
        var hidden: [Date] = []
        /// Apps with a window on the pretend screen.
        var owners: Set<pid_t> = []
        /// Apps sent to a second pretend desktop, and those with a window up there.
        var hasSecondDesktop = true
        var away: Set<pid_t> = []
        var timesSentAway = 0
        var ownersAway: Set<pid_t> = []
        var broughtHere: [pid_t] = []
        /// Every window each app has made, drawn or not.
        var made: [pid_t: Set<CGWindowID>] = [:]

        func open(_ id: pid_t) { if away.contains(id) { ownersAway.insert(id) } else { owners.insert(id) } }

        var switcher: Switcher {
            Switcher(isPermitted: { false }, bring: { app, way in
                self.brought.append((app.processIdentifier, way, .now))
                if !self.isRefusing { self.sayCameForward(app) }
            })
        }

        /// Like `switcher`, but with windows that can be hidden.
        var switcherWithWindows: Switcher {
            var switcher = switcher
            switcher.canHide = { _ in true }
            switcher.windowOwners = { self.owners }
            switcher.hide = { app in
                self.hidden.append(.now)
                self.owners.remove(app.processIdentifier)
                self.ownersAway.remove(app.processIdentifier)
            }
            switcher.sendAway = { id in
                if self.hasSecondDesktop { self.away.insert(id) }
                self.timesSentAway += 1
                return self.hasSecondDesktop
            }
            switcher.bringHere = { id in
                self.away.remove(id)
                self.broughtHere.append(id)
            }
            switcher.hasWindowUp = { self.ownersAway.contains($0) }
            switcher.windowNumbers = { self.made }
            switcher.noteDesktopInView = {}
            return switcher
        }

        func sayShownAgain(_ app: NSRunningApplication) {
            owners.insert(app.processIdentifier)
            announcements.post(
                name: NSWorkspace.didUnhideApplicationNotification, object: NSWorkspace.shared,
                userInfo: [NSWorkspace.applicationUserInfoKey: app])
        }

        func sayCameForward(_ app: NSRunningApplication) {
            announcements.post(
                name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                userInfo: [NSWorkspace.applicationUserInfoKey: app])
        }
    }

    private enum Ending: CaseIterable { case sentBack, refused, closedAtOnce }

    @Test(arguments: Ending.allCases)
    private func `an app opened by an assistant is traced and the person is put back`(ending: Ending) async throws {
        let files = FileManager.default
        let home = URL(filePath: "/tmp/bs-\(UUID().uuidString.prefix(8))")
        try files.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: home) }

        // Put together the invisible app.
        let built = Bundle(for: Marker.self).bundleURL.deletingLastPathComponent()
        let bundle = home.appending(path: "Invisible \(UUID().uuidString.prefix(6)).app")
        let programs = bundle.appending(path: "Contents/MacOS")
        try files.createDirectory(at: programs, withIntermediateDirectories: true)
        try files.copyItem(at: built.appending(path: "InvisibleApp"), to: programs.appending(path: "InvisibleApp"))
        let info: [String: Any] = [
            "CFBundleExecutable": "InvisibleApp", "CFBundlePackageType": "APPL", "LSBackgroundOnly": true,
            "CFBundleIdentifier": "test.backstage.\(UUID().uuidString)",
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: bundle.appending(path: "Contents/Info.plist"))

        let folder = BackstageFolder(home: home.path)
        #expect(folder.prepare())
        let stage = Stage()
        stage.isRefusing = ending != .sentBack
        let watcher = Watcher(folder: folder, switcher: stage.switcher, announcements: stage.announcements, idle: { 10 })
        watcher.start()
        #expect(watcher.canHearHints)

        let report = home.appending(path: "report")
        let helper = Process()
        helper.executableURL = built.appending(path: "BackstageOpen")
        helper.arguments = ["-n", bundle.path, "--args", report.path, "two words", "a&b=\"c\"", "-g", ""]
        helper.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin", "CLAUDE_CODE_CHILD_SESSION": "1", "AI_AGENT": "x"]
        try helper.run()

        // Sleeping, not blocking: hints arrive on the main queue, which a blocked test would hold up.
        func wait(until done: () -> Bool) async throws {
            let limit = Date.now + 5
            while !done(), Date.now < limit { try await Task.sleep(for: .milliseconds(50)) }
        }
        func running() -> NSRunningApplication? {
            NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == info["CFBundleIdentifier"] as? String }
        }
        try await wait { running() != nil && files.fileExists(atPath: report.path) }
        let app = try #require(running())
        defer { app.forceTerminate() }

        // Every argument arrives untouched, and the assistant's markers don't.
        #expect(try String(contentsOf: report, encoding: .utf8) == "two words\na&b=\"c\"\n-g\n\nmarkers:0")

        try await wait { ![nil, .unknown].contains(watcher.opener(of: app.processIdentifier)) }
        #expect(watcher.opener(of: app.processIdentifier) == .assistant(.claude, .usedOpen))

        // A held key, a held click or a password field on this Mac would rightly change the answer.
        guard !InputState.isPasswordFieldActive, !InputState.isMouseButtonDown, !InputState.isShortcutKeyHeld else { return }

        // The person is in Finder when the app comes forward. Only this private watcher is told.
        let finder = try #require(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first)
        stage.sayCameForward(finder)
        let jumped = Date.now
        stage.sayCameForward(app)
        if ending == .closedAtOnce { app.forceTerminate() }
        try await wait { !watcher.journal.entries.isEmpty }

        let first = try #require(stage.brought.first)
        #expect(first.app == finder.processIdentifier)
        #expect(first.at.timeIntervalSince(jumped) < 0.1, "acts right away")
        #expect(watcher.journal.entries.map(\.assistant) == [.claude])
        switch ending {
        case .sentBack:
            #expect(stage.brought.map(\.way) == [.ask])
            #expect(watcher.journal.entries.map(\.outcome) == [.sentBack(.nobodyTouchedAnything)])
            // Undo: it comes back, and is then left alone even if it jumps again.
            #expect(watcher.appToBringBack == app)
            watcher.bringBack()
            try await wait { stage.brought.count == 2 }
            #expect(stage.brought.last?.app == app.processIdentifier)
            stage.sayCameForward(finder)
            stage.sayCameForward(app)
            try await Task.sleep(for: .seconds(1.5))
            #expect(stage.brought.count == 2)
            #expect(watcher.journal.entries.count == 1)
        case .refused:
            #expect(stage.brought.map(\.way) == [.ask, .reopen])
            #expect(watcher.journal.entries.map(\.outcome) == [.notSure(.couldNotReturn)])
            #expect(watcher.needsPermission)
            #expect(watcher.appToBringBack == nil)
        case .closedAtOnce:
            #expect(watcher.journal.entries.count == 1)
        }
    }

    @Test func `nothing is put back while paused, or when the person opened the app`() async throws {
        let home = URL(filePath: "/tmp/bs-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = BackstageFolder(home: home.path)
        #expect(folder.prepare())
        let stage = Stage()
        let watcher = Watcher(folder: folder, switcher: stage.switcher, announcements: stage.announcements, idle: { 10 })
        watcher.start()
        let open = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        // Every app that was already open is the person's, however it comes forward, unless an assistant ran it.
        for app in open where watcher.opener(of: app.processIdentifier) == .unknown { stage.sayCameForward(app) }
        watcher.setPaused(true)
        for app in open { stage.sayCameForward(app) }
        try await Task.sleep(for: .seconds(1.5))
        #expect(stage.brought.isEmpty)
        #expect(watcher.journal.entries.isEmpty)
    }

    // MARK: Windows on top

    /// A program run directly, as a test runner does, with a private watcher that takes Claude to have run it.
    private func withTestProgram(
        runBy assistant: Assistant? = .claude, startedFirst: Bool = false,
        _ check: (Stage, Watcher, NSRunningApplication) async throws -> Void
    ) async throws {
        let home = URL(filePath: "/tmp/bs-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = BackstageFolder(home: home.path)
        #expect(folder.prepare())

        let program = Process()
        program.executableURL = Bundle(for: Marker.self).bundleURL.deletingLastPathComponent().appending(path: "InvisibleApp")
        let stage = Stage()
        let watcher = Watcher(
            folder: folder, switcher: stage.switcherWithWindows, announcements: stage.announcements, idle: { 0 },
            isPasswordFieldActive: { stage.isAskingForPassword }, runner: { $0 == program.processIdentifier ? assistant : nil })
        func running() -> NSRunningApplication? {
            NSWorkspace.shared.runningApplications.first { $0.processIdentifier == program.processIdentifier }
        }
        if !startedFirst { watcher.start() }
        try program.run()
        defer { program.terminate() }
        try await wait { running() != nil }
        if startedFirst { watcher.start() }
        try await wait { watcher.opener(of: program.processIdentifier) != nil }
        try await check(stage, watcher, #require(running()))
    }

    private func wait(until done: () -> Bool) async throws {
        let limit = Date.now + 4
        while !done(), Date.now < limit { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func `a window an assistant opens on top is hidden, even while the person is busy`() async throws {
        try await withTestProgram { stage, watcher, app in
            let id = app.processIdentifier
            let opened = Date.now
            stage.owners.insert(id)
            try await wait { !watcher.journal.entries.isEmpty }
            let first = try #require(stage.hidden.first)
            #expect(first.timeIntervalSince(opened) < 0.1, "acts right away")
            #expect(watcher.journal.entries.map(\.outcome) == [.sentBack(.openedOnTop)])
            #expect(stage.brought.isEmpty, "the person's app never lost its place")

            // It opens another window.
            stage.sayShownAgain(app)
            try await wait { watcher.journal.entries.first?.count == 2 }
            #expect(stage.hidden.count == 2)

            // The person asks for it back, and it is then left alone.
            #expect(watcher.appToBringBack == app)
            watcher.bringBack()
            try await wait { stage.brought.count == 1 }
            #expect(stage.brought.first?.app == id)
            stage.sayShownAgain(app)
            try await Task.sleep(for: .milliseconds(400))
            #expect(stage.hidden.count == 2)
        }
    }

    @Test func `a new window that also takes over is hidden, and the person goes back to their app`() async throws {
        try await withTestProgram { stage, watcher, app in
            let finder = try #require(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first)
            stage.sayCameForward(finder)
            stage.owners.insert(app.processIdentifier)
            stage.sayCameForward(app)
            try await wait { !stage.hidden.isEmpty }
            stage.sayCameForward(finder) // macOS picks the next app when one hides
            try await wait { !watcher.journal.entries.isEmpty }
            #expect(watcher.journal.entries.map(\.outcome) == [.sentBack(.openedOnTop)])
        }
    }

    @Test func `an app that comes forward to ask for a password is left alone`() async throws {
        try await withTestProgram { stage, _, app in
            stage.isAskingForPassword = true
            stage.sayCameForward(app)
            stage.owners.insert(app.processIdentifier)
            try await Task.sleep(for: .milliseconds(500))
            #expect(stage.hidden.isEmpty)
        }
    }

    @Test func `nothing is hidden while paused`() async throws {
        try await withTestProgram { stage, watcher, app in
            watcher.setPaused(true)
            stage.owners.insert(app.processIdentifier)
            stage.sayCameForward(app)
            stage.sayShownAgain(app)
            try await Task.sleep(for: .milliseconds(500))
            #expect(stage.hidden.isEmpty)
        }
    }

    @Test func `windows the person opened are never hidden`() async throws {
        try await withTestProgram(runBy: nil) { stage, _, app in
            stage.owners.insert(app.processIdentifier)
            stage.sayShownAgain(app)
            try await Task.sleep(for: .milliseconds(500))
            #expect(stage.hidden.isEmpty)
        }
    }

    @Test func `an app that was open before Backstage may be in use, so it is not hidden`() async throws {
        try await withTestProgram(startedFirst: true) { stage, _, app in
            stage.owners.insert(app.processIdentifier)
            stage.sayShownAgain(app)
            try await Task.sleep(for: .milliseconds(500))
            #expect(stage.hidden.isEmpty)
        }
    }

    // MARK: Another desktop

    /// How a program opens. Most that take over do so just before their window is drawn.
    private enum Opening { case quietly, takingOver, takingOverFirst }

    /// Opens the same program again and again, as a test run does. Says which windows opened on the other desktop.
    private func openAgainAndAgain(
        hasSecondDesktop: Bool = true, _ openings: [Opening], _ check: (Stage, Watcher, [Bool]) throws -> Void
    ) async throws {
        let home = URL(filePath: "/tmp/bs-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = BackstageFolder(home: home.path)
        #expect(folder.prepare())
        let stage = Stage()
        stage.hasSecondDesktop = hasSecondDesktop
        var mine: Set<pid_t> = []
        let watcher = Watcher(
            folder: folder, switcher: stage.switcherWithWindows, announcements: stage.announcements, idle: { 10 },
            isPasswordFieldActive: { stage.isAskingForPassword }, runner: { mine.contains($0) ? .claude : nil })
        watcher.start()
        let finder = try #require(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first)
        stage.sayCameForward(finder)

        var openedAway: [Bool] = []
        var hides = 0
        for opening in openings {
            let program = Process()
            program.executableURL = Bundle(for: Marker.self).bundleURL.deletingLastPathComponent().appending(path: "InvisibleApp")
            try program.run()
            let id = program.processIdentifier
            mine.insert(id)
            defer { program.terminate() }
            try await wait { watcher.opener(of: id) == .assistant(.claude, .ranDirectly) }
            try await Task.sleep(for: .milliseconds(60))
            let app = try #require(NSRunningApplication(processIdentifier: id))
            if opening == .takingOverFirst {
                stage.sayCameForward(app)
                #expect(!stage.away.contains(id), "it is home before macOS could take the person to it")
                stage.sayCameForward(finder) // macOS picks the next app when one hides
                try await Task.sleep(for: .milliseconds(40))
                hides += 1
            }
            openedAway.append(stage.away.contains(id))
            stage.open(id)
            if opening == .takingOver {
                stage.sayCameForward(app)
                #expect(!stage.away.contains(id))
                stage.sayCameForward(finder)
            }
            hides += 1
            try await wait { watcher.journal.entries.reduce(0) { $0 + $1.count } == hides }
            #expect(watcher.journal.entries.reduce(0) { $0 + $1.count } == hides)
        }
        #expect(stage.owners.isEmpty && stage.ownersAway.isEmpty, "every window ended up hidden")
        #expect(stage.away.isEmpty, "every app came home once hidden")
        try check(stage, watcher, openedAway)
    }

    @Test func `a program that always opens quietly soon opens where nobody sees it`() async throws {
        try await openAgainAndAgain([.quietly, .quietly, .quietly, .quietly]) { stage, _, openedAway in
            #expect(openedAway == [false, false, true, true])
            #expect(stage.broughtHere.count == 2)
        }
    }

    @Test func `a program that takes over with its window up is never opened elsewhere, as macOS would drag the person along`() async throws {
        try await openAgainAndAgain([.takingOver, .takingOver, .takingOver]) { _, _, openedAway in
            #expect(openedAway == [false, false, false])
        }
    }

    @Test func `one that takes over from the other desktop comes straight home, and loses that trust`() async throws {
        try await openAgainAndAgain([.quietly, .quietly, .takingOver, .quietly, .quietly, .quietly]) { stage, _, openedAway in
            #expect(openedAway == [false, false, true, false, false, false])
            #expect(stage.broughtHere.count == 1)
        }
    }

    @Test func `with only one desktop, windows are hidden as they open`() async throws {
        try await openAgainAndAgain(hasSecondDesktop: false, [.quietly, .quietly, .quietly]) { stage, _, openedAway in
            #expect(openedAway == [false, false, false])
            #expect(stage.hidden.count == 3)
        }
    }

    @Test func `one that takes over just before its window is drawn still opens where nobody sees it`() async throws {
        try await openAgainAndAgain([.quietly, .quietly, .takingOverFirst, .takingOverFirst, .quietly]) { _, _, openedAway in
            #expect(openedAway == [false, false, true, true, true])
        }
    }

    /// Hides a program's first two windows, so that it is trusted, and then has it make a third.
    private func withAnotherWindow(_ check: (Stage, Watcher, NSRunningApplication) async throws -> Void) async throws {
        try await withTestProgram { stage, watcher, app in
            let id = app.processIdentifier
            let finder = try #require(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first)
            stage.sayCameForward(finder)
            for window in 1...2 {
                stage.made[id] = [CGWindowID(window)]
                try await Task.sleep(for: .milliseconds(60))
                stage.open(id)
                try await wait { watcher.journal.entries.first?.count == window }
                #expect(stage.owners.isEmpty)
            }
            #expect(stage.away.isEmpty && stage.hidden.count == 2)
            try await check(stage, watcher, app)
        }
    }

    @Test func `a hidden app that makes another window opens it where nobody sees it`() async throws {
        try await withAnotherWindow { stage, watcher, app in
            let id = app.processIdentifier
            stage.made[id] = [3]
            try await wait { stage.away.contains(id) }
            #expect(stage.away.contains(id))
            stage.open(id)
            try await wait { watcher.journal.entries.first?.count == 3 }
            #expect(stage.owners.isEmpty && stage.ownersAway.isEmpty && stage.away.isEmpty)
        }
    }

    @Test func `a hidden app the person asks for stays, even if it makes another window`() async throws {
        try await withAnotherWindow { stage, watcher, app in
            let id = app.processIdentifier
            stage.made[id] = [3]
            try await wait { stage.away.contains(id) }
            watcher.bringBack()
            #expect(!stage.away.contains(id), "it opens where the person is")
            stage.made[id] = [3, 4]
            stage.open(id)
            try await Task.sleep(for: .milliseconds(400))
            #expect(stage.owners == [id])
            #expect(stage.hidden.count == 2)
        }
    }

    @Test func `pausing brings an app home, so its window opens where the person can see it`() async throws {
        try await withAnotherWindow { stage, watcher, app in
            let id = app.processIdentifier
            stage.made[id] = [3]
            try await wait { stage.away.contains(id) }
            watcher.setPaused(true)
            try await wait { stage.away.isEmpty }
            stage.open(id)
            try await Task.sleep(for: .milliseconds(200))
            #expect(stage.owners == [id])
        }
    }

    @Test func `a window that opens on a desktop out of view is hidden before the person gets there`() async throws {
        try await withTestProgram { stage, watcher, app in
            stage.ownersAway.insert(app.processIdentifier)
            try await wait { !watcher.journal.entries.isEmpty }
            #expect(stage.ownersAway.isEmpty)
            #expect(watcher.journal.entries.map(\.outcome) == [.sentBack(.openedOnTop)])
        }
    }

    @Test func `an app about to open elsewhere is moved on if the person goes to that desktop`() async throws {
        try await withAnotherWindow { stage, _, app in
            let id = app.processIdentifier
            stage.made[id] = [3]
            try await wait { stage.away.contains(id) }
            let before = stage.timesSentAway
            stage.announcements.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: NSWorkspace.shared)
            #expect(stage.timesSentAway == before + 1)
        }
    }

    @Test func `windows open on the desktop the person is least likely to go to`() {
        typealias Desktop = (id: UInt64, isShowing: Bool)
        let onFirst: [Desktop] = [(1, true), (2, false)], fullScreen: [Desktop] = [(1, false), (2, false)]
        #expect(Desktops.outOfSight(among: onFirst, lastSeen: 1) == 2)
        #expect(Desktops.outOfSight(among: fullScreen, lastSeen: 1) == 2)
        #expect(Desktops.outOfSight(among: fullScreen, lastSeen: 2) == 1)
        #expect(Desktops.outOfSight(among: [(1, true)], lastSeen: 1) == nil)
        #expect(Desktops.outOfSight(among: [(1, false)], lastSeen: 1) == 1)
    }
}
