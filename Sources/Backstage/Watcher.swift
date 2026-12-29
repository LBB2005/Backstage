import AppKit
import BackstageCore
import os
import UniformTypeIdentifiers

/// Hides the windows assistants open on top of the person's work, and puts the person back when an assistant's app jumps in front.
final class Watcher: NSObject {
    private struct Known {
        let app: NSRunningApplication
        var origin: Jump.Origin
        let launched: Date
        /// The person has switched to it on purpose, so it is left alone until it quits.
        var isAdopted: Bool
        var isNotedAsUnsure = false
        var hasComeForward = false
        var lastPutBack: Date?
        /// An assistant ran it while Backstage was watching, so its windows can be hidden.
        var isHideable = false
        var hasShownWindow = false
        var isBeingHidden = false
        var wasHidden = false
        /// Sent to another desktop to open its window there.
        var isElsewhere = false
        /// The windows it had once hidden. Any other is new.
        var windowsWhenHidden: Set<CGWindowID> = []
        var path: String?
        /// Hidden, and has now made another window that isn't drawn yet.
        var isOpeningAgain = false
        /// When it launched, or last began to open another window.
        var expectedSince: Date
        /// When its window was first seen.
        var upSince: ContinuousClock.Instant?
        /// Came forward with its window already up, which macOS would follow to another desktop.
        var hasTakenOver = false

        /// Hidden, and nobody has chosen it since.
        var isHidden: Bool { wasHidden && hasShownWindow && !isAdopted && !isBeingHidden }
    }

    let folder: BackstageFolder
    private(set) var journal: Journal
    /// Whether hints from the stand-in `open` can arrive.
    private(set) var canHearHints = false

    private var apps: [pid_t: Known] = [:]
    private var login: Date?
    private var hints = HintBook()
    private var front: NSRunningApplication?
    private var listener: (any DispatchSourceRead)?
    private var appList: NSKeyValueObservation?
    private let idle: () -> Double
    /// The assistant that ran a program itself.
    private let isPasswordFieldActive: () -> Bool
    private let runner: (pid_t) -> Assistant?

    private let switcher: Switcher
    /// Where macOS announces app switches. Tests use their own, so the real screen can't interfere.
    private let announcements: NotificationCenter
    private var limits = ReturnLimits()
    /// Hiding a window that isn't in front takes nothing from the person, so it can happen more often.
    private var hideLimits = ReturnLimits(perApp: 10, overall: 120)
    private var windowWatch: Task<Void, Never>?
    private var habits = OpeningHabits()
    /// Where to put the person back: the app they were in before anything jumped up.
    private var home: NSRunningApplication?
    /// Apps that jumped and were put back, until the person chooses them.
    private var jumpers: Set<pid_t> = []
    /// The switch Backstage is making right now, so it isn't mistaken for a jump.
    private var ownSwitch: (to: pid_t, until: Date)?
    private var lastSentBack: NSRunningApplication?
    /// macOS turned down the last try. Only the bigger permission can fix that.
    private(set) var needsPermission = false
    private let log = Logger(subsystem: "com.liamblackshawbrown.Backstage", category: "switching")

    var isPaused: Bool { folder.isPaused }

    init(
        folder: BackstageFolder, switcher: Switcher = Switcher(),
        announcements: NotificationCenter = NSWorkspace.shared.notificationCenter,
        idle: @escaping () -> Double = { InputState.idle },
        isPasswordFieldActive: @escaping () -> Bool = { InputState.isPasswordFieldActive },
        runner: @escaping (pid_t) -> Assistant? = { ProcessTree.assistant(above: $0) }
    ) {
        self.folder = folder
        self.switcher = switcher
        self.announcements = announcements
        self.idle = idle
        self.isPasswordFieldActive = isPasswordFieldActive
        self.runner = runner
        journal = Journal.load(from: folder.journal, now: .now)
        super.init()
    }

    func start() {
        let workspace = NSWorkspace.shared
        front = workspace.frontmostApplication
        login = LoginTime.current()
        for app in workspace.runningApplications { meet(app, isAlreadyRunning: true) }

        announcements.addObserver(
            self, selector: #selector(appCameForward), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        announcements.addObserver(
            self, selector: #selector(appWasUnhidden), name: NSWorkspace.didUnhideApplicationNotification, object: nil)
        announcements.addObserver(
            self, selector: #selector(desktopChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        switcher.noteDesktopInView()
        // Launch notifications skip menu bar apps, so watch the list itself.
        appList = workspace.observe(\.runningApplications) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.appListChanged() }
        }
        listener = HintSocket.listen(at: folder.socket, queue: .main) { [weak self] hint in
            MainActor.assumeIsolated { self?.hear(hint) }
        }
        canHearHints = listener != nil
    }

    func setPaused(_ paused: Bool) { folder.setPaused(paused) }

    func toggleWrong(_ id: Journal.Entry.ID) {
        journal.toggleWrong(id)
        save()
    }

    func clearList() {
        journal = Journal(since: .now)
        save()
    }

    func save() {
        // Losing the list is not worth interrupting anyone for.
        try? journal.save(to: folder.journal)
    }

    // MARK: Who opened what

    func opener(of process: pid_t) -> Jump.Origin? { apps[process]?.origin }

    private func hear(_ hint: Hint) {
        hints.add(hint, at: .now)
        // On a busy Mac the app can show up just before the hint about it is read, so look back too.
        for (id, known) in apps where known.origin == .unknown && !known.isAdopted {
            if let app = NSRunningApplication(processIdentifier: id) {
                apps[id]?.origin = origin(of: app, launched: known.launched)
            }
        }
    }

    private func appListChanged() {
        let running = NSWorkspace.shared.runningApplications
        let ids = Set(running.map(\.processIdentifier))
        apps = apps.filter { ids.contains($0.key) }
        jumpers.formIntersection(ids)
        for app in running where apps[app.processIdentifier] == nil { meet(app, isAlreadyRunning: false) }
    }

    private func meet(_ app: NSRunningApplication, isAlreadyRunning: Bool) {
        let launched = app.launchDate ?? ProcessTree.startTime(of: app.processIdentifier) ?? .now
        let origin = origin(of: app, launched: launched)
        // Apps that were open before Backstage started, or that logging in opened, are taken to be the person's.
        let isExpected = isAlreadyRunning || LoginTime.explains(launched: launched, login: login)
        var known = Known(app: app, origin: origin, launched: launched, isAdopted: isExpected && origin == .unknown, expectedSince: launched)
        if case .assistant(_, .ranDirectly) = origin { known.isHideable = !isExpected }
        apps[app.processIdentifier] = known
        if known.isHideable { watchWindows() }
    }

    private func origin(of app: NSRunningApplication, launched: Date) -> Jump.Origin {
        if let assistant = runner(app.processIdentifier) {
            return .assistant(assistant, .ranDirectly)
        }
        let hint = hints.take(for: identity(of: app), launchedAt: launched) { fileExtension in
            UTType(filenameExtension: fileExtension).flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0)?.path }
        }
        guard let hint else { return .unknown }
        return .assistant(hint.assistant, hint.foreground ? .askedToShow : .usedOpen)
    }

    private func identity(of app: NSRunningApplication) -> AppIdentity {
        let path = (app.bundleURL ?? app.executableURL)?.path ?? ""
        return AppIdentity(name: app.localizedName ?? "An app", bundleID: app.bundleIdentifier, path: path)
    }

    /// Asked for often while waiting, and slow to look up, so it is kept once the app has finished opening.
    private func path(of known: Known) -> String {
        if let path = known.path { return path }
        let path = identity(of: known.app).path
        if known.app.isFinishedLaunching { apps[known.app.processIdentifier]?.path = path }
        return path
    }

    // MARK: Judging

    @objc private func appCameForward(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        let id = app.processIdentifier
        let previous = front
        front = app
        guard previous?.processIdentifier != id else { return }
        if let previous, !jumpers.contains(previous.processIdentifier) { home = previous }
        if let ownSwitch, ownSwitch.to == id, .now < ownSwitch.until { return self.ownSwitch = nil }
        guard !isPaused else { return }
        journal.countSwitch()

        if apps[id] == nil { meet(app, isAlreadyRunning: false) }
        guard let atFirst = apps[id] else { return }
        apps[id]?.hasComeForward = true
        // Most that take over do so just before their window is drawn. macOS has nowhere to follow them to yet, so
        // bringing them home at once is enough. With a window already up, it would take the person along.
        if atFirst.isHideable, !atFirst.isAdopted, !atFirst.hasShownWindow || atFirst.isBeingHidden,
           isUp(id, among: switcher.windowOwners()) {
            apps[id]?.hasTakenOver = true
            habits.note(identity(of: app).path, tookOver: true, wasElsewhere: atFirst.isElsewhere)
            log.notice("Took over with its window up\(atFirst.isElsewhere ? " on another desktop" : "", privacy: .public)")
        } else if atFirst.isElsewhere {
            log.notice("Took over before its window was up")
        }
        returnFromElsewhere(id)
        // A new window that also comes forward, or gets a click meant for what was under it, is hidden like any other.
        // One that was hidden before may have been chosen, so that gets judged.
        if atFirst.isBeingHidden { return }
        if !atFirst.isOpeningAgain, hideFirstWindow(of: app, isUp: { isUp(id, among: switcher.windowOwners()) }) { return }
        let who = identity(of: app)
        var jump = Jump(origin: atFirst.origin, secondsSinceLaunch: Date.now.timeIntervalSince(atFirst.launched), idle: idle())
        jump.mouseButtonDown = InputState.isMouseButtonDown
        jump.shortcutKeyHeld = InputState.isShortcutKeyHeld
        jump.passwordFieldActive = isPasswordFieldActive()
        jump.isProtected = ProtectedApps.contains(bundleID: who.bundleID, path: who.path)
        jump.clickAge = InputState.clickAge
        jump.modifierAge = InputState.modifierAge
        jump.adopted = atFirst.isAdopted
        jump.wasHidden = atFirst.wasHidden
        jump.previousAppLeft = hasLeft(previous)
        // Nobody can see a window vanish, find it and click it this quickly.
        let isStraightBack = atFirst.lastPutBack.map { Date.now.timeIntervalSince($0) < 0.6 } ?? false
        jump.cameWithLaunch = !atFirst.hasComeForward || isStraightBack

        if let reason = Judge.decideAtOnce(jump) { return sendAway(app, named: who.name, atFirst, reason) }
        // Any key already reported was pressed before the jump. Two seconds allows for late reports.
        let typedBefore = InputState.keyAge <= 2

        Task {
            try? await Task.sleep(for: .seconds(Judge.settle))
            jump.secondsSinceLaunch = Date.now.timeIntervalSince(atFirst.launched)
            jump.clickAge = InputState.clickAge
            jump.modifierAge = InputState.modifierAge
            jump.keyAge = InputState.keyAge
            jump.previousAppLeft = hasLeft(previous)

            // Keys from before the jump have all been counted by now, so any more came after it.
            let keys = InputState.keyCount
            if typedBefore {
                try? await Task.sleep(for: .seconds(Judge.settle))
                jump.keptTyping = InputState.keyCount != keys
            }
            // Read these last, as a hint may only just have arrived. Test windows often close within
            // a second. They still jumped, so fall back on what was known when they did.
            let known = apps[id] ?? atFirst
            jump.origin = known.origin
            jump.adopted = known.isAdopted
            let verdict = Judge.decide(jump)
            let isStillInFront = front?.processIdentifier == id
            if case .wouldSendBack(let reason) = verdict, isStillInFront {
                sendAway(app, named: who.name, known, reason)
            } else if verdict == .yours, known.wasHidden, !isStillInFront {
                // The click was to get away from it, not to choose it.
            } else {
                note(verdict, about: id, named: who.name, known)
            }
        }
    }

    // MARK: Hiding windows

    /// Test windows usually open on top without their app coming forward. macOS announces nothing then, so look.
    private func watchWindows() {
        guard windowWatch == nil else { return }
        windowWatch = Task { [weak self] in
            // macOS slows down apps nobody is looking at, which would leave a window up for longer.
            var hurry: (any NSObjectProtocol)?
            while let pause = self?.checkWindows() {
                if pause < .milliseconds(100) {
                    hurry = hurry ?? ProcessInfo.processInfo.beginActivity(
                        options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "A test window is about to open")
                } else if let ended = hurry {
                    ProcessInfo.processInfo.endActivity(ended)
                    hurry = nil
                }
                try? await Task.sleep(for: pause, tolerance: .zero)
            }
            if let hurry { ProcessInfo.processInfo.endActivity(hurry) }
            self?.windowWatch = nil
        }
    }

    /// Hides new windows, and says how long to wait before looking again. Nil when there is nothing to wait for.
    private func checkWindows() -> Duration? {
        if isPaused { bringEveryoneHome() }
        lookForMoreWindows()
        let waiting = apps.filter { $0.value.isHideable && !$0.value.isAdopted && !$0.value.hasShownWindow }
        // Assistants start many small programs that never show a window. Only ordinary apps are worth a proper look.
        let likely = waiting.filter { switcher.canHide($0.value.app) }
        let owners = likely.isEmpty || isPaused ? [] : switcher.windowOwners()
        for (id, known) in likely where !isPaused {
            let isInFront = front?.processIdentifier == id
            if isUp(id, among: owners) {
                if known.isOpeningAgain, isInFront || mayBeChosen(id) { continue }
                hideFirstWindow(of: known.app, isUp: { true })
            } else if !known.isElsewhere, !isInFront, habits.opensQuietly(path(of: known)), canHideFirstWindow(of: known) {
                apps[id]?.isElsewhere = switcher.sendAway(id)
            }
        }
        let paces = waiting.keys.compactMap { apps[$0] }.filter { !$0.hasShownWindow }.map { pace(for: $0) }
        return (paces + [paceForHiddenApps].compactMap(\.self)).min()
    }

    /// Most show a window within a second or two, and each look takes a third of a millisecond.
    private func pace(for known: Known) -> Duration {
        let age = Date.now.timeIntervalSince(known.expectedSince)
        let canShow = switcher.canHide(known.app)
        return switch age {
        case ..<3 where !canShow: .milliseconds(10)
        case ..<5 where canShow && !known.isElsewhere: .milliseconds(2)
        case ..<15 where canShow && !known.isElsewhere: .milliseconds(5)
        case ..<15 where canShow: .milliseconds(20) // Nobody can see it there, so there is less of a hurry.
        case ..<60: .milliseconds(100)
        default: .milliseconds(500)
        }
    }

    /// Hidden apps often open another window, which exists for a moment before it is drawn.
    private func lookForMoreWindows() {
        let hidden = apps.filter { $0.value.isHidden && $0.key != front?.processIdentifier }
        guard !hidden.isEmpty, !isPaused else { return }
        let numbers = switcher.windowNumbers()
        for (id, known) in hidden where !(numbers[id] ?? []).isSubset(of: known.windowsWhenHidden) {
            apps[id]?.isOpeningAgain = true
            apps[id]?.hasShownWindow = false
            apps[id]?.hasTakenOver = false
            apps[id]?.expectedSince = .now
            apps[id]?.upSince = nil
        }
    }

    private var paceForHiddenApps: Duration? {
        guard let newest = apps.values.filter(\.isHidden).compactMap(\.lastPutBack).max() else { return nil }
        return switch Date.now.timeIntervalSince(newest) {
        case ..<600: .milliseconds(20)
        default: .milliseconds(200)
        }
    }

    /// Someone who wants a hidden app back chooses it, so it comes forward too, and that gets judged separately.
    /// If they are busy, wait a moment for that before hiding it again.
    private func mayBeChosen(_ id: pid_t) -> Bool {
        let since = apps[id]?.upSince ?? .now
        apps[id]?.upSince = since
        return idle() < 0.3 && since.duration(to: .now) < .milliseconds(40)
    }

    /// True if this app's first window has just appeared and is being hidden.
    @discardableResult
    private func hideFirstWindow(of app: NSRunningApplication, isUp: () -> Bool) -> Bool {
        let id = app.processIdentifier
        guard let known = apps[id], known.isHideable, !known.hasShownWindow, switcher.canHide(app), isUp() else { return false }
        apps[id]?.hasShownWindow = true
        apps[id]?.isOpeningAgain = false
        guard canHideFirstWindow(of: known) else {
            returnFromElsewhere(id)
            return false
        }
        hide(app, named: identity(of: app).name, known, .openedOnTop, isFirstWindow: true)
        return true
    }

    private func canHideFirstWindow(of known: Known) -> Bool {
        let who = identity(of: known.app)
        return switcher.canHide(known.app) && !isAssisted && Judge.hidesFirstWindow(
            of: known.origin, adopted: known.isAdopted,
            isProtected: ProtectedApps.contains(bundleID: who.bundleID, path: who.path),
            isAskingForPassword: front?.processIdentifier == known.app.processIdentifier && isPasswordFieldActive())
    }

    /// Whether an app has a window up, on any desktop. One opened while the person is in a full-screen app
    /// would otherwise be waiting for them when they leave it.
    private func isUp(_ id: pid_t, among owners: Set<pid_t>) -> Bool {
        owners.contains(id) || switcher.hasWindowUp(id)
    }

    /// If the person goes to the desktop an app was sent to, send it to one they can't see.
    @objc private func desktopChanged(_ notification: Notification) {
        switcher.noteDesktopInView()
        for (id, known) in apps where known.isElsewhere { apps[id]?.isElsewhere = switcher.sendAway(id) }
    }

    /// For when Backstage is paused or quits, so that no window opens where the person can't see it.
    func bringEveryoneHome() {
        for id in Array(apps.keys) { returnFromElsewhere(id) }
    }

    /// Once hidden, or chosen, an app belongs on the person's desktop, so that showing it never moves them to another.
    private func returnFromElsewhere(_ id: pid_t) {
        guard apps[id]?.isElsewhere == true else { return }
        switcher.bringHere(id)
        apps[id]?.isElsewhere = false
    }

    /// A hidden app shows itself again when it opens another window.
    @objc private func appWasUnhidden(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let known = apps[app.processIdentifier], known.isHidden, !isPaused else { return }
        let id = app.processIdentifier
        Task {
            // Someone who wants it back chooses it, so it comes forward too, and that gets judged separately.
            // This timer is exact, so if nothing has been touched there is nobody to wait for.
            if idle() < 0.3 { try? await Task.sleep(for: .milliseconds(40), tolerance: .zero) }
            guard front?.processIdentifier != id, let known = apps[id], known.isHidden,
                  switcher.windowOwners().contains(id) else { return }
            hide(app, named: identity(of: app).name, known, .openedOnTop)
        }
    }

    private func hide(
        _ app: NSRunningApplication, named name: String, _ known: Known, _ reason: Verdict.Reason, isFirstWindow: Bool = false
    ) {
        let id = app.processIdentifier
        guard !isAssisted else { return note(.wouldSendBack(reason), about: id, named: name, known) }
        guard hideLimits.allow(id, at: .now) else { return note(.notSure(.keptComingBack), about: id, named: name, known) }
        // Straight away, before anything slower.
        switcher.hide(app)
        let asked = ContinuousClock.now
        jumpers.insert(id)
        apps[id]?.isBeingHidden = true
        apps[id]?.lastPutBack = .now
        Task {
            let isOutOfTheWay = await finishHiding(app, asked: asked)
            // If it closed too soon to be sure, that doesn't count.
            let hasShownWindow = apps[id]?.hasShownWindow == true
            if isFirstWindow, apps[id]?.hasTakenOver == false {
                habits.note(identity(of: app).path, tookOver: false, wasElsewhere: known.isElsewhere)
            }
            if isOutOfTheWay {
                apps[id]?.windowsWhenHidden = switcher.windowNumbers()[id] ?? []
                // Still about to open its window, so leave it there.
                if hasShownWindow { returnFromElsewhere(id) }
            }
            apps[id]?.isBeingHidden = false
            apps[id]?.wasHidden = isOutOfTheWay
            if isOutOfTheWay { lastSentBack = app } else { jumpers.remove(id) }
            watchWindows()
            record(isOutOfTheWay ? .sentBack(reason) : .notSure(.couldNotReturn), named: name, known)
        }
    }

    /// Checks that hiding worked, and asks again if not, as an app that is still opening can come straight back.
    private func finishHiding(_ app: NSRunningApplication, asked: ContinuousClock.Instant) async -> Bool {
        let id = app.processIdentifier
        var wasInFront = false
        var clearLooks = 0
        for look in 1...120 {
            let isInFront = front?.processIdentifier == id
            wasInFront = wasInFront || isInFront
            if isInFront || isUp(id, among: switcher.windowOwners()) {
                clearLooks = 0
                // Asking too often makes macOS ignore it.
                if look % 10 == 0 { switcher.hide(app) }
            } else {
                clearLooks += 1
                if clearLooks == 1 {
                    let isStillOpen = kill(id, 0) == 0
                    let place = apps[id]?.isElsewhere == true ? " on another desktop" : ""
                    log.notice("\(isStillOpen ? "Hidden" : "Closed by itself", privacy: .public)\(place, privacy: .public) in \((ContinuousClock.now - asked).description, privacy: .public)")
                }
                if clearLooks == 10 { break }
            }
            try? await Task.sleep(for: .milliseconds(5), tolerance: .zero)
        }
        guard clearLooks > 0 else {
            log.notice("macOS did not hide it")
            return false
        }
        // macOS picks the next app itself. That is nearly always the right one.
        if wasInFront, let home, let front, front.processIdentifier != home.processIdentifier, canReturn(to: home),
           InputState.clickAge > 0.5 {
            await bring(home, inPlaceOf: front.processIdentifier)
        }
        return true
    }

    // MARK: Putting the person back

    private func sendAway(_ app: NSRunningApplication, named name: String, _ known: Known, _ reason: Verdict.Reason) {
        if known.isHideable, switcher.canHide(app) {
            hide(app, named: name, known, reason)
        } else {
            putBack(from: app, named: name, known, reason)
        }
    }

    /// Someone relying on VoiceOver or Switch Control must not be moved without warning.
    private var isAssisted: Bool {
        NSWorkspace.shared.isVoiceOverEnabled || NSWorkspace.shared.isSwitchControlEnabled
    }

    private func putBack(from app: NSRunningApplication, named name: String, _ known: Known, _ reason: Verdict.Reason) {
        let id = app.processIdentifier
        guard !isAssisted, let home, home.processIdentifier != id, canReturn(to: home) else {
            return note(.wouldSendBack(reason), about: id, named: name, known)
        }
        guard limits.allow(id, at: .now) else {
            jumpers.remove(id)
            return note(.notSure(.keptComingBack), about: id, named: name, known)
        }
        jumpers.insert(id)
        apps[id]?.lastPutBack = .now
        Task {
            var hasSwitched = await bring(home, inPlaceOf: id)
            if !hasSwitched, switcher.canHide(app) {
                switcher.hide(app)
                hasSwitched = await finishHiding(app, asked: .now)
            }
            if hasSwitched { lastSentBack = app } else { jumpers.remove(id) }
            needsPermission = !hasSwitched && !switcher.isPermitted()
            record(hasSwitched ? .sentBack(reason) : .notSure(.couldNotReturn), named: name, known)
        }
    }

    /// Shows the last app that was hidden or sent back, and leaves it alone until it quits.
    func bringBack() {
        guard let app = appToBringBack else { return }
        lastSentBack = nil
        let id = app.processIdentifier
        apps[id]?.isAdopted = true
        returnFromElsewhere(id)
        jumpers.remove(id)
        let current = front?.processIdentifier
        Task { await bring(app, inPlaceOf: current) }
    }

    var appToBringBack: NSRunningApplication? {
        lastSentBack.flatMap { $0.isTerminated || $0.processIdentifier == front?.processIdentifier ? nil : $0 }
    }

    /// Tries each way until the app in front is no longer `intruder`. False if macOS wouldn't switch.
    @discardableResult
    private func bring(_ app: NSRunningApplication, inPlaceOf intruder: pid_t?) async -> Bool {
        let started = ContinuousClock.now
        for way in switcher.ways {
            // Anything else in front by now is the person's own choice, or the app has closed.
            guard front?.processIdentifier == intruder else { return true }
            ownSwitch = (app.processIdentifier, .now + 1)
            switcher.bring(app, way)
            for _ in 0..<25 where front?.processIdentifier == intruder { try? await Task.sleep(for: .milliseconds(10)) }
            if front?.processIdentifier != intruder {
                // If the app closed by itself, macOS did the switching, so say so.
                let isStillOpen = intruder.map { kill($0, 0) == 0 } ?? true
                log.notice("Switched by \(isStillOpen ? way.rawValue : "itself", privacy: .public) in \((ContinuousClock.now - started).description, privacy: .public)")
                return true
            }
            if InputState.isMouseButtonDown || InputState.clickAge < 0.25 { break }
        }
        ownSwitch = nil
        log.notice("macOS did not switch")
        return false
    }

    /// Only a normal app that is still there to go back to.
    private func canReturn(to app: NSRunningApplication) -> Bool {
        app.activationPolicy == .regular && !app.isTerminated && !app.isHidden && kill(app.processIdentifier, 0) == 0
    }

    /// Whether the app that was in front quit, hid, or was a macOS prompt, so something else had to come forward.
    private func hasLeft(_ app: NSRunningApplication?) -> Bool {
        guard let app else { return true }
        let who = identity(of: app)
        return app.isTerminated || app.isHidden || kill(app.processIdentifier, 0) != 0 || ProtectedApps.isPrompt(bundleID: who.bundleID, path: who.path)
    }

    private func note(_ verdict: Verdict, about id: pid_t, named name: String, _ known: Known) {
        let outcome: Journal.Entry.Outcome
        switch verdict {
        case .ignore:
            return
        case .yours:
            apps[id]?.isAdopted = true
            returnFromElsewhere(id)
            jumpers.remove(id)
            return
        case .notSure(let doubt):
            // Once per run is enough to learn from.
            guard !known.isNotedAsUnsure else { return }
            apps[id]?.isNotedAsUnsure = true
            outcome = .notSure(doubt)
        case .wouldSendBack(let reason):
            outcome = .wouldSendBack(reason)
        }
        record(outcome, named: name, known)
    }

    private func record(_ outcome: Journal.Entry.Outcome, named name: String, _ known: Known) {
        var assistant: Assistant?
        if case .assistant(let opener, _) = known.origin { assistant = opener }
        journal.add(app: name, assistant: assistant, outcome: outcome, at: .now)
        save()
    }
}
