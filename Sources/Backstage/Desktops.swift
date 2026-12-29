import CoreGraphics
import Foundation

/// Lets an app open its window on a desktop the person isn't looking at, so it is never seen at all.
/// macOS has no public way to do this. If a future version drops these functions, `sendAway` says no and windows are hidden as they open.
enum Desktops {
    private typealias Connection = @convention(c) () -> Int32
    private typealias CopyDisplays = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias Assign = @convention(c) (Int32, pid_t, UInt64) -> Int32
    private typealias IsOrderedIn = @convention(c) (Int32, UInt32, UnsafeMutablePointer<UInt8>) -> Int32

    private static let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static let connection = find("SLSMainConnectionID", as: Connection.self)
    private static let copyDisplays = find("SLSCopyManagedDisplaySpaces", as: CopyDisplays.self)
    private static let assign = find("SLSProcessAssignToSpace", as: Assign.self)
    private static let isOrderedIn = find("SLSWindowIsOrderedIn", as: IsOrderedIn.self)

    private static func find<Function>(_ name: String, as type: Function.Type) -> Function? {
        library.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: type) }
    }

    /// Sends an app to a desktop that isn't showing on any display. False if there isn't one, or macOS won't.
    static func sendAway(_ process: pid_t) -> Bool {
        guard isOrderedIn != nil, let elsewhere = outOfSight(among: all(), lastSeen: lastSeen) else { return false }
        return move(process, to: elsewhere)
    }

    /// Brings an app to the desktop the person is on, or from a full-screen app, the one they came from.
    static func bringHere(_ process: pid_t) {
        if let here = all().first(where: \.isShowing)?.id ?? lastSeen { _ = move(process, to: here) }
    }

    /// The desktop the person was last on. They usually go back to it from a full-screen app.
    private static var lastSeen: UInt64?

    /// Call whenever the desktop in view changes.
    static func noteInView() {
        if let here = all().first(where: \.isShowing)?.id { lastSeen = here }
    }

    /// The desktop the person is least likely to go to next.
    static func outOfSight(among desktops: [(id: UInt64, isShowing: Bool)], lastSeen: UInt64?) -> UInt64? {
        let hidden = desktops.filter { !$0.isShowing }.map(\.id)
        return hidden.last { $0 != lastSeen } ?? hidden.last
    }

    /// Whether an app has a window up on any desktop, seen or not.
    static func hasWindowUp(_ process: pid_t) -> Bool {
        guard let isOrderedIn, let connection else { return false }
        return Windows.numbers(of: process).contains { number in
            var isUp: UInt8 = 0
            return isOrderedIn(connection(), number, &isUp) == 0 && isUp != 0
        }
    }

    private static func move(_ process: pid_t, to desktop: UInt64) -> Bool {
        guard let assign, let connection else { return false }
        return assign(connection(), process, desktop) == 0
    }

    /// Ordinary desktops on every display, leaving out full-screen apps.
    private static func all() -> [(id: UInt64, isShowing: Bool)] {
        guard let copyDisplays, let connection,
              let displays = copyDisplays(connection())?.takeRetainedValue() as? [[String: Any]] else { return [] }
        func id(_ space: Any?) -> UInt64? { ((space as? [String: Any])?["id64"] as? NSNumber)?.uint64Value }
        return displays.flatMap { display -> [(id: UInt64, isShowing: Bool)] in
            let showing = id(display["Current Space"])
            return (display["Spaces"] as? [[String: Any]] ?? []).compactMap { space in
                guard (space["type"] as? NSNumber)?.intValue == 0, let desktop = id(space) else { return nil }
                return (desktop, desktop == showing)
            }
        }
    }
}
