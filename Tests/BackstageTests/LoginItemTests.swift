import AppKit
import BackstageCore
import ServiceManagement
import Testing
@testable import Backstage

/// Uses a pretend macOS setting, so running the tests never changes the real one.
@MainActor @Suite struct LoginItemTests {
    @MainActor private final class Setting {
        var status = SMAppService.Status.notRegistered
        var isRefusing = false
        var calls: [String] = []

        var item: LoginItem {
            LoginItem(
                status: { self.status },
                turnOn: {
                    self.calls.append("on")
                    if self.isRefusing { throw CocoaError(.featureUnsupported) }
                    self.status = .enabled
                },
                turnOff: {
                    self.calls.append("off")
                    self.status = .notRegistered
                },
                openSettings: { self.calls.append("settings") })
        }
    }

    private let setting = Setting()

    private func makeMenu() -> StatusMenu {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).path
        return StatusMenu(watcher: Watcher(folder: BackstageFolder(home: home)), loginItem: setting.item)
    }

    private func row(in status: StatusMenu) throws -> NSMenuItem {
        status.menuNeedsUpdate(status.menu)
        return try #require(status.menu.items.first { $0.title == "Open at Login" })
    }

    private func click(_ item: NSMenuItem) throws {
        _ = try #require(item.target).perform(item.action, with: item)
    }

    @Test func `clicking turns it on, and clicking again turns it off`() throws {
        let menu = makeMenu()
        #expect(try row(in: menu).state == .off)
        try click(row(in: menu))
        #expect(try row(in: menu).state == .on)
        try click(row(in: menu))
        #expect(try row(in: menu).state == .off)
        #expect(setting.calls == ["on", "off"])
    }

    @Test func `when System Settings blocks it, the menu says so and goes there`() throws {
        setting.status = .requiresApproval
        let menu = makeMenu()
        #expect(try row(in: menu).state == .off)
        #expect(try row(in: menu).subtitle == "Blocked in System Settings. Click to open it.")
        try click(row(in: menu))
        #expect(setting.calls == ["settings"])
    }

    @Test func `a refusal is shown`() throws {
        setting.isRefusing = true
        let menu = makeMenu()
        try click(row(in: menu))
        #expect(try row(in: menu).state == .off)
        #expect(try row(in: menu).subtitle == "macOS refused. Try again.")
    }

    @Test func `the scripts can turn it on, refresh it and turn it off`() {
        #expect(setting.item.run("on") == 0)
        #expect(setting.item.run("on") == 0)
        #expect(setting.item.run("off") == 0)
        #expect(setting.item.run("off") == 0)
        #expect(setting.calls == ["on", "off", "on", "off"])
    }

    @Test func `the scripts hear about problems`() {
        #expect(setting.item.run(nil) == 2)
        setting.isRefusing = true
        #expect(setting.item.run("on") == 1)
    }
}
