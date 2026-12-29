/// Everything known about one app coming to the front.
public struct Jump: Equatable, Sendable {
    public enum Origin: Equatable, Sendable {
        case assistant(Assistant, Evidence)
        case unknown
    }

    public enum Evidence: Equatable, Sendable {
        /// The assistant is the app's parent, or a parent's parent.
        case ranDirectly
        /// The stand-in `open` said so.
        case usedOpen
        /// The stand-in `open` said so, and that the app should be shown.
        case askedToShow
    }

    public var origin: Origin

    // Input, as it was when the app came forward.
    /// Seconds since the person touched anything at all. Precise.
    public var idle: Double
    public var mouseButtonDown = false
    public var shortcutKeyHeld = false

    // Read a moment later, because macOS 27 reports clicks and keys up to half a second late.
    public var secondsSinceLaunch: Double
    public var clickAge = Double.infinity
    public var modifierAge = Double.infinity
    public var keyAge = Double.infinity
    /// Keys were pressed both before and after the app came forward.
    public var keptTyping = false

    /// The person has already switched to this app on purpose.
    public var adopted = false
    public var isProtected = false
    public var passwordFieldActive = false
    /// The app that was in front has just quit or hidden itself.
    public var previousAppLeft = false
    /// It came forward as part of opening, or again too soon after being put back for a person to have done it.
    public var cameWithLaunch = false
    /// Backstage has put it out of sight, and the person hasn't asked for it since.
    public var wasHidden = false

    public init(origin: Origin, secondsSinceLaunch: Double, idle: Double) {
        self.origin = origin
        self.secondsSinceLaunch = secondsSinceLaunch
        self.idle = idle
    }
}

public enum Verdict: Equatable, Sendable {
    public enum Reason: String, Codable, Sendable {
        case nobodyTouchedAnything, typingCarriedOn, justOpened
        /// Its window opened on top of the person's work, whether or not the app came forward.
        case openedOnTop
        /// It was hidden, and came back with no click or key to explain it.
        case cameBackAlone
    }

    public enum Doubt: String, Codable, Sendable {
        case maybeReturn, openedAWhileAgo, openedWhileYouWorked, trackpadInUse, unknownOpener
        /// It was put back several times and kept returning, or macOS refused to switch.
        case keptComingBack, couldNotReturn
    }

    /// Not Backstage's business, and not written down.
    case ignore
    /// The person switched to it. Backstage leaves it alone until it quits.
    case yours
    case notSure(Doubt)
    case wouldSendBack(Reason)
}

/// Decides whether an app jumped in front or the person switched to it.
/// Sending back needs both proof that an assistant opened it and no sign of the person's hand.
public enum Judge {
    /// Input this recent, in seconds, means the person probably caused the switch.
    static let handWindow = 1.5
    /// How much too old macOS 27 can report a click or key to be.
    static let blur = 0.5
    /// How long after the jump to wait before reading click and key times.
    public static let settle = 0.6
    /// Typing that carries on only counts as proof soon after the app was opened.
    static let freshLaunch = 30.0
    /// Too soon after opening, in seconds, for a person to have found the app and switched to it.
    static let launchWindow = 2.0
    /// A running app comes forward well within this many seconds of the click or key that chose it.
    static let reach = 1.0

    /// Whether to hide the first window of an app that opened while Backstage was watching.
    /// Only for programs an assistant ran itself. No click can have opened those, or be meant for a window this new.
    public static func hidesFirstWindow(
        of origin: Jump.Origin, adopted: Bool, isProtected: Bool, isAskingForPassword: Bool
    ) -> Bool {
        guard case .assistant(_, .ranDirectly) = origin else { return false }
        return !adopted && !isProtected && !isAskingForPassword
    }

    /// The clear cases, which need no waiting. Test windows can be gone within a second. Nil means wait, then `decide`.
    public static func decideAtOnce(_ jump: Jump) -> Verdict.Reason? {
        guard case .assistant(_, let evidence) = jump.origin, evidence != .askedToShow,
              !jump.isProtected, !jump.passwordFieldActive, !jump.adopted, !jump.previousAppLeft,
              !jump.mouseButtonDown, !jump.shortcutKeyHeld else { return nil }
        if jump.idle >= handWindow { return .nobodyTouchedAnything }
        // Typing doesn't matter here, but a click just before it opened may be what opened it.
        let handAge = min(jump.clickAge, jump.modifierAge)
        let isLaunching = jump.cameWithLaunch && jump.secondsSinceLaunch <= launchWindow
        return isLaunching && handAge > jump.secondsSinceLaunch + blur ? .justOpened : nil
    }

    public static func decide(_ jump: Jump) -> Verdict {
        if jump.isProtected || jump.passwordFieldActive || jump.adopted || jump.previousAppLeft { return .ignore }
        if case .assistant(_, .askedToShow) = jump.origin { return .yours }
        if jump.mouseButtonDown || jump.shortcutKeyHeld { return .yours }

        let openedByAssistant = jump.origin != .unknown
        // The precise timer proves nobody touched anything. Any click seen later came after the jump.
        if jump.idle >= handWindow {
            return openedByAssistant ? .wouldSendBack(.nobodyTouchedAnything) : .notSure(.unknownOpener)
        }

        if openedByAssistant, jump.wasHidden, min(jump.clickAge, jump.modifierAge, jump.keyAge) > reach + settle {
            return .wouldSendBack(.cameBackAlone)
        }

        let recent = handWindow + settle + blur
        let handAge = min(jump.clickAge, jump.modifierAge)
        // A click from before the app was even running can't have been a click on it.
        let handCameFirst = openedByAssistant && handAge > jump.secondsSinceLaunch + blur
        if handAge <= recent, !handCameFirst { return .yours }

        guard openedByAssistant else { return .ignore }
        if jump.keptTyping {
            return jump.secondsSinceLaunch <= freshLaunch ? .wouldSendBack(.typingCarriedOn) : .notSure(.openedAWhileAgo)
        }
        if handAge <= recent { return .notSure(.openedWhileYouWorked) }
        return .notSure(jump.keyAge <= recent ? .maybeReturn : .trackpadInUse)
    }
}
