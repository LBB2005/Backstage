import Foundation

/// The watch list: what Backstage sent back, or would have, and what it wasn't sure about.
/// Holds app names and times only.
public struct Journal: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public enum Outcome: Codable, Equatable, Sendable {
            case sentBack(Verdict.Reason)
            /// Backstage couldn't act, or the app closed first.
            case wouldSendBack(Verdict.Reason)
            case notSure(Verdict.Doubt)
        }

        public let id: UUID
        /// The latest time, if it happened more than once.
        public internal(set) var time: Date
        public let app: String
        public let assistant: Assistant?
        public let outcome: Outcome
        /// The person says this guess was wrong.
        public internal(set) var isMarkedWrong = false
        /// How many times it happened in a row, if more than once.
        var repeats: Int?
        public var count: Int { repeats ?? 1 }
    }

    public static let keptFor: TimeInterval = 14 * 24 * 60 * 60
    static let capacity = 500
    /// The same thing again within this many seconds adds to the last entry. Test runs open hundreds of windows.
    static let sameRun: TimeInterval = 10 * 60

    public private(set) var since: Date
    /// Every time any app came to the front, as a plain count.
    public private(set) var switchesWatched = 0
    /// Oldest first.
    public private(set) var entries: [Entry] = []

    public init(since: Date) { self.since = since }

    public mutating func countSwitch() { switchesWatched += 1 }

    public mutating func add(app: String, assistant: Assistant?, outcome: Entry.Outcome, at time: Date) {
        entries.removeAll { time.timeIntervalSince($0.time) > Self.keptFor }
        let app = Self.tidied(app)
        if let last = entries.last, last.app == app, last.assistant == assistant, last.outcome == outcome,
           !last.isMarkedWrong, time.timeIntervalSince(last.time) < Self.sameRun {
            entries[entries.count - 1].time = time
            entries[entries.count - 1].repeats = last.count + 1
            return
        }
        entries.append(Entry(id: UUID(), time: time, app: app, assistant: assistant, outcome: outcome))
        if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
    }

    public mutating func toggleWrong(_ id: Entry.ID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].isMarkedWrong.toggle()
    }

    /// An app picks its own name, so keep it short and on one line.
    private static func tidied(_ name: String) -> String {
        let printable = String(String.UnicodeScalarView(name.unicodeScalars.filter { !CharacterSet.controlCharacters.union(.newlines).contains($0) }))
        return printable.isEmpty ? "An app" : String(printable.prefix(40))
    }

    // MARK: Saving

    /// Reads the saved list. A missing or damaged file gives an empty list.
    public static func load(from path: String, now: Date) -> Journal {
        guard let data = FileManager.default.contents(atPath: path),
              let journal = try? JSONDecoder().decode(Journal.self, from: data) else { return Journal(since: now) }
        return journal
    }

    /// Saves the list so only this account can read it.
    public func save(to path: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: URL(filePath: path), options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
    }
}

extension Journal.Entry {
    /// Why, in plain words.
    public var explanation: String {
        switch outcome {
        case .sentBack(.nobodyTouchedAnything), .wouldSendBack(.nobodyTouchedAnything): "Jumped up while you weren't touching anything"
        case .sentBack(.typingCarriedOn), .wouldSendBack(.typingCarriedOn): "Jumped up while you were typing"
        case .sentBack(.justOpened), .wouldSendBack(.justOpened): "Jumped up as it opened"
        case .sentBack(.openedOnTop), .wouldSendBack(.openedOnTop): "Opened on top of your work"
        case .sentBack(.cameBackAlone), .wouldSendBack(.cameBackAlone): "Came back up by itself"
        case .notSure(.maybeReturn): "You had just pressed a key"
        case .notSure(.openedAWhileAgo): "Came up while you were typing, long after it opened"
        case .notSure(.openedWhileYouWorked): "Opened and came up while you were clicking"
        case .notSure(.trackpadInUse): "Came up while you were moving the pointer"
        case .notSure(.unknownOpener): "Came up by itself, but not sure who opened it"
        case .notSure(.keptComingBack): "Kept coming back up, so left alone"
        case .notSure(.couldNotReturn): "Tried to put you back, but macOS didn't switch"
        }
    }
}
