import Darwin
import Foundation

/// When the person logged in. macOS opens apps by itself just afterwards, and those aren't jumps.
public enum LoginTime {
    /// How long, in seconds, a Mac can take to finish opening things after login.
    static let settling = 120.0

    /// The latest login to this Mac's screen by this account, or nil if macOS doesn't say.
    public static func current() -> Date? {
        setutxent()
        defer { endutxent() }
        var latest: Date?
        while let entry = getutxent()?.pointee {
            guard Int32(entry.ut_type) == USER_PROCESS,
                  text(entry.ut_line) == "console", text(entry.ut_user) == NSUserName() else { continue }
            let time = Date(timeIntervalSince1970: Double(entry.ut_tv.tv_sec))
            latest = max(latest ?? time, time)
        }
        return latest
    }

    /// Whether an app that opened at `launched` was probably opened by logging in.
    public static func explains(launched: Date, login: Date?) -> Bool {
        guard let login else { return false }
        return (0...settling).contains(launched.timeIntervalSince(login))
    }

    private static func text<Characters>(_ field: Characters) -> String {
        withUnsafeBytes(of: field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
