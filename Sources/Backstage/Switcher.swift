import AppKit

/// Brings an app to the front, or hides one. macOS may refuse, and doesn't say so reliably, so the watcher checks what happened.
struct Switcher {
    enum Way: String {
        /// Ask macOS nicely. Needs no permission.
        case ask
        /// Open the app again, as a click in the Dock would. Needs no permission.
        case reopen
        /// Tell the app to come forward. Needs the permission macOS 27 calls Device Control and Data Access.
        case control
    }

    var isPermitted: () -> Bool = { AXIsProcessTrusted() }
    var bring: (NSRunningApplication, Way) -> Void = { bringForward($0, $1) }
    /// The same as choosing Hide in the app's menu. It keeps running, and needs no permission.
    var hide: (NSRunningApplication) -> Void = { $0.hide() }
    /// Only apps with a Dock icon, so the person can always get the window back.
    var canHide: (NSRunningApplication) -> Bool = { $0.activationPolicy == .regular }
    var windowOwners: () -> Set<pid_t> = { Windows.owners() }
    /// Every window each app has made, even ones not drawn yet.
    var windowNumbers: () -> [pid_t: Set<CGWindowID>] = { Windows.numbers() }
    /// Opens an app's windows on a desktop the person isn't on. False if that can't be done.
    var sendAway: (pid_t) -> Bool = { Desktops.sendAway($0) }
    var bringHere: (pid_t) -> Void = { Desktops.bringHere($0) }
    var hasWindowUp: (pid_t) -> Bool = { Desktops.hasWindowUp($0) }
    var noteDesktopInView: () -> Void = { Desktops.noteInView() }

    var ways: [Way] { isPermitted() ? [.control, .control] : [.ask, .reopen] }

    private static func bringForward(_ app: NSRunningApplication, _ way: Way) {
        switch way {
        case .ask:
            app.unhide()
            app.activate()
        case .reopen:
            guard let url = app.bundleURL else { return }
            let how = NSWorkspace.OpenConfiguration()
            how.activates = true
            how.addsToRecentItems = false
            how.promptsUserIfNeeded = false
            NSWorkspace.shared.openApplication(at: url, configuration: how)
        case .control:
            let element = AXUIElementCreateApplication(app.processIdentifier)
            // An app that is busy must not hold Backstage up.
            AXUIElementSetMessagingTimeout(element, 0.2)
            // Only a reference to the window is read, never its title or contents.
            var window: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXMainWindowAttribute as CFString, &window) == .success,
               let window, CFGetTypeID(window) == AXUIElementGetTypeID() {
                AXUIElementPerformAction(window as! AXUIElement, kAXRaiseAction as CFString)
            }
            AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            app.activate()
        }
    }

    /// Shows macOS's own permission prompt. Only ever called from a click in the menu.
    static func requestPermission() {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        // From macOS 27.3 there is no prompt, so go to the setting.
        let hasNoPrompt = ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 27, minorVersion: 3, patchVersion: 0))
        if hasNoPrompt, let page = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(page)
        }
    }
}
