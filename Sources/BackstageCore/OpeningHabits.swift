/// Remembers which programs open their window quietly, without coming to the front.
/// Only those can open on another desktop: macOS follows an app that takes over, and could move the person there.
/// Kept in memory only.
public struct OpeningHabits: Sendable {
    /// How many times in a row a program must open quietly to be trusted.
    static let proof = 2
    /// The same, for one that has taken over from another desktop. That is worse than a flicker, so it must be rare.
    static let proofAfterMistake = 20

    private var quietOpenings: [String: Int] = [:]
    private var mistaken: Set<String> = []

    public init() {}

    public func opensQuietly(_ program: String) -> Bool {
        quietOpenings[program, default: 0] >= (mistaken.contains(program) ? Self.proofAfterMistake : Self.proof)
    }

    /// Call each time a program's first window has opened.
    public mutating func note(_ program: String, tookOver: Bool, wasElsewhere: Bool) {
        quietOpenings[program] = tookOver ? 0 : quietOpenings[program, default: 0] + 1
        if tookOver, wasElsewhere { mistaken.insert(program) }
    }
}
