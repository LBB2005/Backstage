import CoreGraphics
import Foundation

/// Which apps have a window on the screen. Reads who owns each window and where it sits, never its title or contents.
enum Windows {
    /// Ordinary windows, panels and dialogs. The menu bar, menus and overlays sit above these.
    private static let layers = 0..<20

    static func owners() -> Set<pid_t> {
        Set(list([.optionOnScreenOnly, .excludeDesktopElements]).map(\.owner))
    }

    /// Every window an app has made, on any desktop, even ones it hasn't put up yet.
    static func numbers(of process: pid_t) -> Set<CGWindowID> {
        numbers()[process] ?? []
    }

    /// The same, for every app at once. The full list takes 2.6 ms, so it is only read again when a window has come or gone,
    /// or after a while, as a window can also go from see-through to solid.
    static func numbers() -> [pid_t: Set<CGWindowID>] {
        let present = bareNumbers()
        if let last, let present, last.present == present, last.read.duration(to: .now) < .seconds(1) { return last.numbers }
        let numbers = Dictionary(grouping: list(everything), by: \.owner).mapValues { Set($0.map(\.number)) }
        last = present.map { ($0, numbers, .now) }
        return numbers
    }

    private static let everything: CGWindowListOption = [.optionAll, .excludeDesktopElements]
    private static var last: (present: Set<CGWindowID>, numbers: [pid_t: Set<CGWindowID>], read: ContinuousClock.Instant)?

    /// Every window's number and nothing else, which takes 0.1 ms. The function is public, but Swift hides it as the
    /// list holds bare numbers instead of objects.
    private static func bareNumbers() -> Set<CGWindowID>? {
        guard let list = create?(everything.rawValue, kCGNullWindowID)?.takeRetainedValue() else { return nil }
        return Set((0..<CFArrayGetCount(list)).map { CGWindowID(UInt(bitPattern: CFArrayGetValueAtIndex(list, $0))) })
    }

    private typealias Create = @convention(c) (UInt32, CGWindowID) -> Unmanaged<CFArray>?
    private static let create = dlsym(dlopen(nil, RTLD_LAZY), "CGWindowListCreate").map { unsafeBitCast($0, to: Create.self) }

    private static func list(_ options: CGWindowListOption) -> [(owner: pid_t, number: CGWindowID)] {
        let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[CFString: Any]] ?? []
        return windows.compactMap { window in
            guard let layer = window[kCGWindowLayer] as? Int, layers.contains(layer),
                  let alpha = window[kCGWindowAlpha] as? Double, alpha > 0,
                  let owner = window[kCGWindowOwnerPID] as? Int, let number = window[kCGWindowNumber] as? Int else { return nil }
            return (pid_t(owner), CGWindowID(number))
        }
    }
}
