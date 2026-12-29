import ServiceManagement

/// Whether macOS opens Backstage when the person logs in.
/// macOS keeps the setting itself, so the menu always shows what System Settings shows.
struct LoginItem {
    var status: () -> SMAppService.Status = { SMAppService.mainApp.status }
    var turnOn: () throws -> Void = { try SMAppService.mainApp.register() }
    var turnOff: () throws -> Void = { try SMAppService.mainApp.unregister() }
    var openSettings: () -> Void = { SMAppService.openSystemSettingsLoginItems() }

    /// For the install and uninstall scripts: `Backstage --open-at-login on|off|status`.
    /// Prints where things stand and returns the exit code. It can't reach a running Backstage.
    func run(_ request: String?) -> Int32 {
        do {
            switch request {
            case "on":
                // Registering again after a reinstall needs the old registration gone first.
                if status() == .enabled { try turnOff() }
                try turnOn()
            case "off":
                if status() == .enabled || status() == .requiresApproval { try turnOff() }
            case "status":
                break
            default:
                print("Use on, off or status")
                return 2
            }
        } catch {
            print("macOS refused: \(error.localizedDescription)")
            return 1
        }
        switch status() {
        case .enabled: print("on")
        case .requiresApproval: print("blocked in System Settings")
        default: print("off")
        }
        return 0
    }
}
