import Foundation
import Testing
@testable import BackstageCore

/// A jump by an app Claude started, with nobody touching the Mac. Each test changes one thing.
private func jump(_ change: (inout Jump) -> Void = { _ in }) -> Jump {
    var jump = Jump(origin: .assistant(.claude, .ranDirectly), secondsSinceLaunch: 1, idle: 10)
    change(&jump)
    return jump
}

@Suite struct JudgeTests {
    @Test func `an assistant's app that jumps while nobody touches the Mac would be sent back`() {
        #expect(Judge.decide(jump()) == .wouldSendBack(.nobodyTouchedAnything))
    }

    @Test func `an app that jumps while the person keeps typing would be sent back`() {
        #expect(Judge.decide(jump { $0.idle = 0.1; $0.keyAge = 0.7; $0.keptTyping = true }) == .wouldSendBack(.typingCarriedOn))
    }

    // MARK: the person's own switches always win

    @Test func `a click makes it the person's`() {
        #expect(Judge.decide(jump { $0.idle = 0.2; $0.clickAge = 1.1 }) == .yours)
        #expect(Judge.decide(jump { $0.idle = 0; $0.mouseButtonDown = true }) == .yours)
    }

    @Test func `a late-reported click still counts`() {
        // macOS 27 reports clicks up to half a second late and up to half a second too old.
        #expect(Judge.decide(jump { $0.idle = 1.4; $0.clickAge = 2.5; $0.secondsSinceLaunch = 60 }) == .yours)
    }

    @Test func `command-tab makes it the person's`() {
        #expect(Judge.decide(jump { $0.idle = 0.1; $0.modifierAge = 0.9; $0.keyAge = 0.9 }) == .yours)
        #expect(Judge.decide(jump { $0.idle = 0; $0.shortcutKeyHeld = true }) == .yours)
    }

    @Test func `a click after the jump does not excuse it`() {
        // Nobody had touched anything for 10 s; the click came later, to get back to work.
        #expect(Judge.decide(jump { $0.clickAge = 0.2 }) == .wouldSendBack(.nobodyTouchedAnything))
    }

    @Test func `an app the person already chose is left alone`() {
        #expect(Judge.decide(jump { $0.adopted = true }) == .ignore)
    }

    // MARK: when unsure, do nothing

    @Test func `one key and then nothing could be Return, so it is not sure`() {
        #expect(Judge.decide(jump { $0.idle = 0.2; $0.keyAge = 0.8 }) == .notSure(.maybeReturn))
    }

    @Test func `typing into an app opened a while ago is not sure`() {
        #expect(Judge.decide(jump { $0.idle = 0.1; $0.keyAge = 0.7; $0.keptTyping = true; $0.secondsSinceLaunch = 120 })
            == .notSure(.openedAWhileAgo))
    }

    @Test func `a click from before the app was running is not a click on it`() {
        let clickedElsewhere = jump { $0.idle = 0.3; $0.clickAge = 1.4; $0.secondsSinceLaunch = 0.7 }
        #expect(Judge.decide(clickedElsewhere) == .notSure(.openedWhileYouWorked))
        // Close calls go to the person.
        #expect(Judge.decide(jump { $0.idle = 0.3; $0.clickAge = 1.1; $0.secondsSinceLaunch = 0.7 }) == .yours)
    }

    @Test func `trackpad movement alone is not sure`() {
        #expect(Judge.decide(jump { $0.idle = 0.1 }) == .notSure(.trackpadInUse))
    }

    @Test func `an app nobody can trace is never sent back`() {
        #expect(Judge.decide(jump { $0.origin = .unknown }) == .notSure(.unknownOpener))
        #expect(Judge.decide(jump { $0.origin = .unknown; $0.idle = 0.1; $0.keyAge = 0.7; $0.keptTyping = true }) == .ignore)
        #expect(Judge.decide(jump { $0.origin = .unknown; $0.idle = 0.1; $0.clickAge = 0.7 }) == .yours)
    }

    // MARK: things it must never touch

    @Test func `protected apps are never touched, even with nobody at the Mac`() {
        #expect(Judge.decide(jump { $0.isProtected = true }) == .ignore)
    }

    @Test func `nothing happens while a password field is active`() {
        #expect(Judge.decide(jump { $0.passwordFieldActive = true }) == .ignore)
    }

    @Test func `focus returning after another app quits is not a jump`() {
        #expect(Judge.decide(jump { $0.previousAppLeft = true }) == .ignore)
    }

    @Test func `an app the assistant asked to show is left in front`() {
        #expect(Judge.decide(jump { $0.origin = .assistant(.claude, .askedToShow) }) == .yours)
    }
}

/// A test window that comes up half a second after Claude runs it, while the person types.
private func launch(_ change: (inout Jump) -> Void = { _ in }) -> Jump {
    jump {
        $0.secondsSinceLaunch = 0.5
        $0.idle = 0.05
        $0.keyAge = 0.05
        $0.cameWithLaunch = true
        change(&$0)
    }
}

@Suite struct JudgeAtOnceTests {
    @Test func `a window that comes up as it opens goes straight back, even mid-typing`() {
        #expect(Judge.decideAtOnce(launch()) == .justOpened)
        #expect(Judge.decideAtOnce(launch { $0.clickAge = 1.2; $0.modifierAge = 30 }) == .justOpened)
    }

    @Test func `with nobody at the Mac there is nothing to wait for`() {
        #expect(Judge.decideAtOnce(jump()) == .nobodyTouchedAnything)
        #expect(Judge.decideAtOnce(jump { $0.secondsSinceLaunch = 600 }) == .nobodyTouchedAnything)
    }

    @Test func `any sign of the person's hand means wait`() {
        #expect(Judge.decideAtOnce(launch { $0.clickAge = 0.3 }) == nil)
        #expect(Judge.decideAtOnce(launch { $0.modifierAge = 0.3 }) == nil)
        #expect(Judge.decideAtOnce(launch { $0.mouseButtonDown = true }) == nil)
        #expect(Judge.decideAtOnce(launch { $0.shortcutKeyHeld = true }) == nil)
        // They may have clicked something that opened it.
        #expect(Judge.decideAtOnce(launch { $0.clickAge = 0.9 }) == nil)
    }

    @Test func `an app that has been open for a bit could have been chosen, so wait`() {
        #expect(Judge.decideAtOnce(launch { $0.secondsSinceLaunch = 2.5 }) == nil)
        #expect(Judge.decideAtOnce(launch { $0.cameWithLaunch = false }) == nil)
    }

    @Test func `the things it must never touch are never touched at once either`() {
        for change: (inout Jump) -> Void in [
            { $0.origin = .unknown }, { $0.origin = .assistant(.claude, .askedToShow) }, { $0.adopted = true },
            { $0.isProtected = true }, { $0.passwordFieldActive = true }, { $0.previousAppLeft = true },
        ] {
            #expect(Judge.decideAtOnce(launch(change)) == nil)
            #expect(Judge.decideAtOnce(jump(change)) == nil)
        }
    }
}

@Suite struct ReturnLimitsTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    @Test func `an app that keeps coming back is left alone, so there is no tug of war`() {
        var limits = ReturnLimits()
        let answers = (0..<5).map { limits.allow(7, at: start + Double($0)) }
        #expect(answers == [true, true, true, false, false])
        let later = limits.allow(7, at: start + 20)
        #expect(later)
    }

    @Test func `a run of separate test windows is fine, up to a point`() {
        var limits = ReturnLimits()
        let allowed = (0..<50).filter { limits.allow(pid_t($0 + 100), at: start + Double($0)) }
        #expect(allowed.count == ReturnLimits.overall)
        let later = limits.allow(999, at: start + 120)
        #expect(later)
    }
}

@Suite struct ProtectedAppsTests {
    @Test(arguments: [
        "com.apple.SecurityAgent", "com.apple.LocalAuthentication.UIAgent", "com.apple.FaceTime",
        "us.zoom.xos", "com.1password.1password", "com.apple.systempreferences",
    ])
    func `sensitive apps are protected`(bundleID: String) {
        #expect(ProtectedApps.contains(bundleID: bundleID, path: "/Applications/X.app"))
    }

    @Test func `everything built into macOS is protected`() {
        #expect(ProtectedApps.contains(bundleID: "com.apple.something.new", path: "/System/Library/CoreServices/New.app"))
        #expect(ProtectedApps.contains(bundleID: nil, path: "/usr/libexec/thing"))
    }

    @Test func `focus coming back from a password prompt or the lock screen is expected`() {
        #expect(ProtectedApps.isPrompt(bundleID: "com.apple.loginwindow", path: "/System/Library/CoreServices/loginwindow.app"))
        #expect(!ProtectedApps.isPrompt(bundleID: "com.apple.finder", path: "/System/Library/CoreServices/Finder.app"))
        #expect(!ProtectedApps.isPrompt(bundleID: "com.apple.Safari", path: "/Applications/Safari.app"))
    }

    @Test func `an app being built is not protected`() {
        #expect(!ProtectedApps.contains(bundleID: "com.me.demo", path: "/Users/me/code/demo/build/Demo.app"))
        #expect(!ProtectedApps.contains(bundleID: "com.apple.iphonesimulator", path: "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app"))
    }
}

@Suite struct HidingTests {
    private func hides(_ origin: Jump.Origin, adopted: Bool = false, isProtected: Bool = false, password: Bool = false) -> Bool {
        Judge.hidesFirstWindow(of: origin, adopted: adopted, isProtected: isProtected, isAskingForPassword: password)
    }

    @Test func `only new windows from programs an assistant ran itself are hidden`() {
        #expect(hides(.assistant(.claude, .ranDirectly)))
        #expect(!hides(.unknown))
        #expect(!hides(.assistant(.claude, .askedToShow)))
        // The stand-in already opened these quietly.
        #expect(!hides(.assistant(.claude, .usedOpen)))
    }

    @Test func `password prompts, protected apps and apps the person chose are never hidden`() {
        #expect(!hides(.assistant(.claude, .ranDirectly), adopted: true))
        #expect(!hides(.assistant(.claude, .ranDirectly), isProtected: true))
        #expect(!hides(.assistant(.claude, .ranDirectly), password: true))
        #expect(ProtectedApps.contains(bundleID: "org.gpgtools.pinentry-mac", path: "/opt/homebrew/pinentry-mac.app"))
    }

    @Test func `a hidden app that comes back with no click or key is hidden again`() {
        // The person is moving the pointer, and last typed two seconds ago.
        let alone = jump { $0.idle = 0.1; $0.clickAge = 5; $0.modifierAge = 9; $0.keyAge = 2.2; $0.secondsSinceLaunch = 26; $0.wasHidden = true }
        #expect(Judge.decide(alone) == .wouldSendBack(.cameBackAlone))
    }

    @Test func `a hidden app the person asks for is theirs`() {
        #expect(Judge.decide(jump { $0.idle = 0.1; $0.clickAge = 0.7; $0.secondsSinceLaunch = 26; $0.wasHidden = true }) == .yours)
        #expect(Judge.decide(jump { $0.idle = 0.1; $0.keyAge = 0.8; $0.secondsSinceLaunch = 26; $0.wasHidden = true }) == .notSure(.maybeReturn))
    }
}

@Suite struct JournalRunTests {
    @Test func `the same thing again and again takes one line`() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var journal = Journal(since: start)
        for minute in 0..<30 {
            journal.add(app: "Electron", assistant: .claude, outcome: .sentBack(.openedOnTop), at: start + Double(minute) * 60)
        }
        #expect(journal.entries.count == 1)
        #expect(journal.entries.first?.count == 30)
        journal.add(app: "Electron", assistant: .codex, outcome: .sentBack(.openedOnTop), at: start + 1800)
        journal.add(app: "Electron", assistant: .codex, outcome: .sentBack(.openedOnTop), at: start + 9000)
        #expect(journal.entries.map(\.count) == [30, 1, 1])
    }
}

@Suite struct OpeningHabitsTests {
    @Test func `two quiet openings in a row earn trust, and one takeover loses it`() {
        var habits = OpeningHabits()
        #expect(!habits.opensQuietly("a"))
        habits.note("a", tookOver: false, wasElsewhere: false)
        #expect(!habits.opensQuietly("a"))
        habits.note("a", tookOver: false, wasElsewhere: false)
        #expect(habits.opensQuietly("a"))
        #expect(!habits.opensQuietly("b"))
        habits.note("a", tookOver: true, wasElsewhere: false)
        #expect(!habits.opensQuietly("a"))
    }

    @Test func `taking over from another desktop takes far longer to win back`() {
        var habits = OpeningHabits()
        habits.note("a", tookOver: true, wasElsewhere: true)
        for _ in 0..<19 { habits.note("a", tookOver: false, wasElsewhere: false) }
        #expect(!habits.opensQuietly("a"))
        habits.note("a", tookOver: false, wasElsewhere: false)
        #expect(habits.opensQuietly("a"))
    }
}
