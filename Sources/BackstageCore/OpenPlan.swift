import Foundation

/// What an `open` command is about to open.
public enum OpenTarget: Codable, Equatable, Sendable {
    /// An app's name ("Safari") or full path.
    case app(String)
    case bundleID(String)
    /// A file, kept only as its type. Backstage never learns file names.
    case document(fileExtension: String)
}

/// What the stand-in `open` should do: whether to add `-g` in front of the arguments, and what to tell Backstage.
public struct OpenPlan: Equatable, Sendable {
    /// Open in the background. The arguments themselves are never changed.
    public let isQuiet: Bool
    /// Assistant markers to drop, so an app opened by an assistant doesn't look like the assistant itself.
    public let removedVariables: [String]
    public let hint: Hint?

    /// - Parameter isDirectory: Whether a full path is a folder.
    public init(
        arguments: [String],
        environment: [String: String],
        workingDirectory: String,
        now: Date = .now,
        isDirectory: (String) -> Bool
    ) {
        guard let assistant = Assistant(environment: environment) else {
            isQuiet = false
            removedVariables = []
            hint = nil
            return
        }
        removedVariables = Assistant.markers.map(\.name).filter { environment[$0] != nil }

        let command = OpenCommand(arguments)
        // Sign-in pages, settings panes and other links need the person, so they open as normal.
        guard !command.opensLinkForPerson else {
            isQuiet = false
            hint = nil
            return
        }

        let foreground = environment["BACKSTAGE_FOREGROUND"] == "1"
        isQuiet = !foreground && !arguments.isEmpty
        hint = command.target(workingDirectory: workingDirectory, isDirectory: isDirectory)
            .map { Hint(assistant: assistant, target: $0, foreground: foreground, sent: now) }
    }
}

/// The parts of an `open` command line that matter here. Follows the options in `man open`.
struct OpenCommand {
    private(set) var application: String?
    private(set) var bundleID: String?
    private(set) var link: String?
    private(set) var files: [String] = []
    private(set) var flags: Set<Character> = []

    private static let lettersWithValue: Set<Character> = ["a", "b", "s", "u"]
    private static let wordsWithValue: Set<String> = ["--arch", "--env", "--stdin", "--stdout", "--stderr"]

    init(_ arguments: [String]) {
        var rest = arguments[...]
        while let argument = rest.popFirst() {
            if argument == "--args" { break }
            if argument.hasPrefix("--") {
                if Self.wordsWithValue.contains(argument) { _ = rest.popFirst() }
                continue
            }
            guard argument.hasPrefix("-"), argument.count > 1 else {
                files.append(argument)
                continue
            }
            // Letters can be joined, and a value can be stuck to its letter: -na Preview, -aPreview.
            var letters = argument.dropFirst()
            while let letter = letters.popFirst() {
                flags.insert(letter)
                guard Self.lettersWithValue.contains(letter) else { continue }
                let value = letters.isEmpty ? rest.popFirst() : String(letters)
                switch letter {
                case "a": application = value
                case "b": bundleID = value
                case "u": link = value
                default: break
                }
                break
            }
        }
    }

    var opensLinkForPerson: Bool {
        (files + [link].compactMap(\.self)).contains { Self.isLinkForPerson($0) }
    }

    func target(workingDirectory: String, isDirectory: (String) -> Bool) -> OpenTarget? {
        if let bundleID { return .bundleID(bundleID) }
        if let application {
            return .app(application.contains("/") ? Self.fullPath(application, in: workingDirectory) : application)
        }
        if flags.contains("h") { return nil }
        guard let file = files.first else { return nil }
        if flags.contains("R") { return .app("Finder") }
        if flags.contains("e") { return .app("TextEdit") }
        if flags.contains("t") || flags.contains("f") { return .document(fileExtension: "txt") }
        guard Self.scheme(of: file) == nil else { return nil }

        let path = Self.fullPath(file, in: workingDirectory)
        if path.hasSuffix(".app") { return .app(path) }
        if isDirectory(path) { return .app("Finder") }
        let name = path.split(separator: "/").last ?? ""
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return nil }
        return .document(fileExtension: name[name.index(after: dot)...].lowercased())
    }

    private static func isLinkForPerson(_ text: String) -> Bool {
        guard let scheme = scheme(of: text) else { return false }
        if scheme == "file" { return false }
        return !(scheme == "http" || scheme == "https") || !isThisMac(text)
    }

    private static func scheme(of text: String) -> String? {
        guard let match = text.prefixMatch(of: /([A-Za-z][A-Za-z0-9+.\-]*):/) else { return nil }
        return match.1.lowercased()
    }

    /// Whether a web link points at a server running on this Mac.
    private static func isThisMac(_ link: String) -> Bool {
        guard let start = link.firstRange(of: "://")?.upperBound else { return false }
        var host = link[start...].prefix { !"/?#".contains($0) }.lowercased()
        // "http://localhost@evil.example" goes to evil.example.
        if let at = host.lastIndex(of: "@") { host = String(host[host.index(after: at)...]) }
        if host.hasPrefix("[") { return host.hasPrefix("[::1]") }
        host = String(host.prefix { $0 != ":" })
        return ["localhost", "127.0.0.1", "0.0.0.0"].contains(host) || host.hasSuffix(".localhost")
    }

    private static func fullPath(_ path: String, in directory: String) -> String {
        var full = path.hasPrefix("/") ? path : directory + "/" + (path.hasPrefix("./") ? String(path.dropFirst(2)) : path)
        while full.count > 1, full.hasSuffix("/") { full.removeLast() }
        return full
    }
}
