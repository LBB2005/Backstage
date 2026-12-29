import Darwin

/// Backstage's private folder, `~/.backstage`. Only the person's own account can open it.
public struct BackstageFolder: Sendable {
    public let path: String

    public init(home: String) { path = home + "/.backstage" }

    public var socket: String { path + "/hints.sock" }
    public var journal: String { path + "/watch-list.json" }
    /// While this file exists, Backstage is paused and the stand-in `open` changes nothing.
    public var pauseFile: String { path + "/paused" }

    public var isPaused: Bool { access(pauseFile, F_OK) == 0 }

    public func setPaused(_ paused: Bool) {
        if paused {
            let file = open(pauseFile, O_CREAT | O_WRONLY, 0o600)
            if file >= 0 { close(file) }
        } else {
            unlink(pauseFile)
        }
    }

    /// Makes the folder if needed and closes it to other accounts. False if that isn't possible.
    public func prepare() -> Bool {
        mkdir(path, 0o700)
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid() else { return false }
        return chmod(path, 0o700) == 0
    }
}
