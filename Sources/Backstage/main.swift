import AppKit
import BackstageCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let watcher = Watcher(folder: BackstageFolder(home: NSHomeDirectory()))
    private lazy var statusMenu = StatusMenu(watcher: watcher)
    private var shortcut: Shortcut?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let copies = Bundle.main.bundleIdentifier.map(NSRunningApplication.runningApplications(withBundleIdentifier:)) ?? []
        guard copies.count <= 1, watcher.folder.prepare() else { return NSApp.terminate(nil) }
        watcher.start()
        statusMenu.show()
        shortcut = Shortcut { [watcher] in watcher.bringBack() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // A second copy that never started watching must not overwrite the first one's list.
        if watcher.canHearHints { watcher.save() }
        watcher.bringEveryoneHome()
    }
}

if let flag = CommandLine.arguments.firstIndex(of: "--open-at-login") {
    exit(LoginItem().run(CommandLine.arguments.dropFirst(flag + 1).first))
}

let delegate = AppDelegate()
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()
