/// Apps Backstage never touches, whoever opened them.
public enum ProtectedApps {
    private static let bundleIDs: Set<String> = [
        // Passwords, Touch ID and permission prompts
        "com.apple.SecurityAgent", "com.apple.LocalAuthentication.UIAgent", "com.apple.LocalAuthenticationRemoteService",
        "com.apple.UserNotificationCenter", "com.apple.coreservices.uiagent", "com.apple.tcc.AuthorizationPromptService",
        "com.apple.accessibility.universalAccessAuthWarn", "com.apple.CoreLocationAgent", "com.apple.NetAuthAgent",
        "com.apple.wifi.WiFiAgent", "com.apple.CaptiveNetworkAssistant", "com.apple.loginwindow",
        "com.apple.systempreferences", "com.apple.Passwords", "com.apple.keychainaccess",
        "com.apple.SoftwareUpdate", "com.apple.installer",
        // Calls, alarms and reminders
        "com.apple.FaceTime", "com.apple.mobilephone", "com.apple.iCal", "com.apple.clock", "com.apple.reminders",
        "com.apple.MobileSMS", "com.apple.ScreenSharing",
        "us.zoom.xos", "com.microsoft.teams", "com.microsoft.teams2", "Cisco-Systems.Spark",
        // Password managers
        "com.1password.1password", "com.bitwarden.desktop", "org.keepassxc.keepassxc",
        // Asks for a signing password when an assistant commits
        "org.gpgtools.pinentry-mac", "org.gpgtools.common.pinentry-mac",
        // Accessibility tools
        "com.apple.VoiceOver", "com.apple.AccessibilityUIServer", "com.apple.DwellControl",
        // Backstage itself
        "com.liamblackshawbrown.Backstage",
    ]

    /// macOS's own prompts and tools live here, including ones not named above.
    private static let systemFolders = ["/System/Library/", "/usr/", "/Library/Apple/"]

    public static func contains(bundleID: String?, path: String) -> Bool {
        if let bundleID, bundleIDs.contains(bundleID) { return true }
        return isInSystemFolder(path)
    }

    /// Whether this is one of macOS's own prompts or screens, which hand focus back when they are done.
    public static func isPrompt(bundleID: String?, path: String) -> Bool {
        isInSystemFolder(path) && bundleID != "com.apple.finder"
    }

    private static func isInSystemFolder(_ path: String) -> Bool {
        systemFolders.contains { path.hasPrefix($0) }
    }
}
