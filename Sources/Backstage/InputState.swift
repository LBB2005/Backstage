import Carbon.HIToolbox
import CoreGraphics
import IOKit

/// When the person last touched the Mac. Only times and totals: macOS never tells Backstage which key was pressed.
enum InputState {
    /// Seconds since any input at all. Zero, meaning "just now", if macOS won't say, so that nothing is judged a jump.
    static var idle: Double {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { return 0 }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)
        guard let nanoseconds = value?.takeRetainedValue() as? NSNumber else { return 0 }
        return nanoseconds.doubleValue / 1_000_000_000
    }

    static var isMouseButtonDown: Bool {
        [.left, .right, .center].contains { CGEventSource.buttonState(.hidSystemState, button: $0) }
    }

    /// Command, Option or Control is held, as in Command-Tab.
    static var isShortcutKeyHeld: Bool {
        !CGEventSource.flagsState(.hidSystemState).isDisjoint(with: [.maskCommand, .maskAlternate, .maskControl])
    }

    static var clickAge: Double {
        age(of: [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp])
    }

    static var modifierAge: Double { age(of: [.flagsChanged]) }
    static var keyAge: Double { age(of: [.keyDown]) }
    static var keyCount: UInt32 { CGEventSource.counterForEventType(.hidSystemState, eventType: .keyDown) }

    static var isPasswordFieldActive: Bool { IsSecureEventInputEnabled() }

    private static func age(of types: [CGEventType]) -> Double {
        types.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? .infinity
    }
}
