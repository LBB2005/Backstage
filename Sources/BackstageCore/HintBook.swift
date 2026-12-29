import Foundation

/// What Backstage knows about a running app.
public struct AppIdentity: Equatable, Sendable {
    public let name: String
    public let bundleID: String?
    public let path: String

    public init(name: String, bundleID: String?, path: String) {
        self.name = name
        self.bundleID = bundleID
        self.path = path
    }
}

/// Recent hints from the stand-in `open`, waiting for the app they are about to start.
public struct HintBook: Sendable {
    static let lifetime: TimeInterval = 30
    static let capacity = 50

    private var heard: [Hint] = []

    public init() {}

    public mutating func add(_ hint: Hint, at now: Date) {
        // Old hints explain nothing, and one from the future is a fake.
        heard.append(hint)
        heard.removeAll { !(0...Self.lifetime).contains(now.timeIntervalSince($0.sent)) }
        // A flood of forged hints only pushes out older ones.
        if heard.count > Self.capacity { heard.removeFirst(heard.count - Self.capacity) }
    }

    /// Takes the hint about an app that started at `launch`, if there is one. Each hint explains one launch.
    /// - Parameter defaultApp: The path of the app that opens files with a given extension.
    public mutating func take(for app: AppIdentity, launchedAt launch: Date, defaultApp: (String) -> String?) -> Hint? {
        guard let index = heard.lastIndex(where: { hint in
            (0...Self.lifetime).contains(launch.timeIntervalSince(hint.sent)) && hint.target.matches(app, defaultApp: defaultApp)
        }) else { return nil }
        return heard.remove(at: index)
    }
}

extension OpenTarget {
    func matches(_ app: AppIdentity, defaultApp: (String) -> String?) -> Bool {
        switch self {
        case .bundleID(let id):
            id.lowercased() == app.bundleID?.lowercased()
        case .app(let text) where text.contains("/"):
            Self.resolved(text) == Self.resolved(app.path)
        case .app(let text):
            [app.name.lowercased(), Self.fileName(app.path)].contains(Self.fileName(text))
        case .document(let fileExtension):
            defaultApp(fileExtension).map { Self.resolved($0) == Self.resolved(app.path) } ?? false
        }
    }

    private static func resolved(_ path: String) -> String {
        URL(filePath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func fileName(_ path: String) -> String {
        let name = path.split(separator: "/").last.map { $0.lowercased() } ?? ""
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}
