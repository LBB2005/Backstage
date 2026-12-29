import Foundation

/// Stops Backstage getting into a tug of war. Past these limits it leaves things where they are.
public struct ReturnLimits: Sendable {
    /// One app, in ten seconds.
    public static let perApp = 3
    /// All apps together, in a minute. Test runs can open a new window every couple of seconds.
    public static let overall = 30

    private let perApp: Int
    private let overall: Int

    private var returns: [(process: pid_t, time: Date)] = []

    public init(perApp: Int = Self.perApp, overall: Int = Self.overall) {
        self.perApp = perApp
        self.overall = overall
    }

    /// Whether the person may be put back from this app now. Counts it if so.
    public mutating func allow(_ process: pid_t, at now: Date) -> Bool {
        returns.removeAll { now.timeIntervalSince($0.time) >= 60 }
        let recent = returns.filter { $0.process == process && now.timeIntervalSince($0.time) < 10 }
        guard recent.count < perApp, returns.count < overall else { return false }
        returns.append((process, now))
        return true
    }
}
