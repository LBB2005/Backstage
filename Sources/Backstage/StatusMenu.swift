import AppKit
import BackstageCore
import os

/// The menu bar icon and its menu. Plain menus only, so Backstage never opens a window of its own.
final class StatusMenu: NSObject, NSMenuDelegate {
    private static let shownPerSection = 8

    let menu = NSMenu()
    private let watcher: Watcher
    private let loginItem: LoginItem
    private var loginItemWasRefused = false
    private var statusItem: NSStatusItem?

    init(watcher: Watcher, loginItem: LoginItem = LoginItem()) {
        self.watcher = watcher
        self.loginItem = loginItem
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
    }

    func show() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "theatermasks", accessibilityDescription: "Backstage")
        item.menu = menu
        statusItem = item
        refreshIcon()
        Task {
            try? await Task.sleep(for: .seconds(2))
            // A full menu bar can push icons behind the camera notch, where nobody would find them.
            let isVisible = item.button?.window?.occlusionState.contains(.visible) ?? false
            Logger(subsystem: "com.liamblackshawbrown.Backstage", category: "menu")
                .notice("Menu bar icon visible: \(isVisible), x: \(item.button?.window?.frame.minX ?? -1)")
        }
    }

    private func refreshIcon() {
        statusItem?.button?.appearsDisabled = watcher.isPaused
        statusItem?.button?.toolTip = watcher.isPaused ? "Backstage is paused" : "Backstage is watching"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshIcon()
        menu.removeAllItems()
        let journal = watcher.journal

        addLabel(watcher.isPaused ? "Paused" : "On. Keeps AI windows out of your way.")
        if !watcher.isPaused {
            if watcher.needsPermission {
                let item = addAction("Give Backstage Permission…", #selector(requestPermission))
                item.subtitle = "macOS stopped it putting you back"
            }
            if !watcher.canHearHints { addLabel("Can't hear the helper. Quit and reopen Backstage.") }
            if InputState.isPasswordFieldActive { addLabel("Waiting: a password field is active") }
        }

        if let app = watcher.appToBringBack {
            let item = addAction("Bring Back \(app.localizedName ?? "App")", #selector(bringBack))
            item.keyEquivalent = "b"
            item.keyEquivalentModifierMask = [.control, .option, .command]
        }

        let returns = journal.entries.filter { if case .sentBack = $0.outcome { true } else { false } }
        let missed = journal.entries.filter { if case .wouldSendBack = $0.outcome { true } else { false } }
        let unsure = journal.entries.filter { if case .notSure = $0.outcome { true } else { false } }
        addSection("Sent back", returns, empty: "Nothing yet")
        if !missed.isEmpty { addSection("Jumped up, but not sent back", missed, empty: "") }
        if !unsure.isEmpty { addSection("Not sure, so left alone", unsure, empty: "") }
        if !journal.entries.isEmpty { addLabel("Click one to mark it as wrong") }

        menu.addItem(.separator())
        let start = journal.since.formatted(.dateTime.month(.abbreviated).day())
        addLabel("\(journal.switchesWatched) app switches watched since \(start)")
        addAction(watcher.isPaused ? "Resume" : "Pause", #selector(togglePause))
        addAction("Clear List", #selector(clearList)).isEnabled = !journal.entries.isEmpty
        menu.addItem(.separator())
        addLoginItem()
        addAction("Quit Backstage", #selector(quit))
    }

    private func addSection(_ title: String, _ entries: [Journal.Entry], empty: String) {
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: entries.isEmpty ? title : "\(title) (\(entries.reduce(0) { $0 + $1.count }))"))
        if entries.isEmpty { addLabel(empty) }
        for entry in entries.suffix(Self.shownPerSection).reversed() {
            let opener = entry.assistant.map { " · \($0.name)" } ?? ""
            let time = entry.time.formatted(.dateTime.weekday(.abbreviated).hour().minute())
            let item = addAction("\(entry.app)\(opener) · \(time)", #selector(toggleWrong))
            let times = entry.count > 1 ? " · \(entry.count) times" : ""
            item.subtitle = entry.isMarkedWrong ? "Marked wrong. Click to undo." : entry.explanation + times
            item.representedObject = entry.id
        }
    }

    private func addLoginItem() {
        let item = addAction("Open at Login", #selector(toggleLoginItem))
        let status = loginItem.status()
        item.state = status == .enabled ? .on : .off
        if status == .requiresApproval {
            item.subtitle = "Blocked in System Settings. Click to open it."
        } else if loginItemWasRefused {
            item.subtitle = "macOS refused. Try again."
        }
    }

    private func addLabel(_ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    @discardableResult
    private func addAction(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return item
    }

    @objc private func toggleWrong(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? Journal.Entry.ID else { return }
        watcher.toggleWrong(id)
    }

    @objc private func requestPermission() { Switcher.requestPermission() }
    @objc private func bringBack() { watcher.bringBack() }

    @objc private func togglePause() {
        watcher.setPaused(!watcher.isPaused)
        refreshIcon()
    }

    @objc private func toggleLoginItem() {
        loginItemWasRefused = false
        do {
            switch loginItem.status() {
            case .enabled: try loginItem.turnOff()
            case .requiresApproval: loginItem.openSettings()
            default: try loginItem.turnOn()
            }
        } catch {
            loginItemWasRefused = true
        }
    }

    @objc private func clearList() { watcher.clearList() }
    @objc private func quit() { NSApp.terminate(nil) }
}
