// The stand-in for `open`. For a person it runs the real one unchanged.
// For an AI assistant it adds `-g`, so the app opens without coming to the front.

import BackstageCore
import Darwin
import Foundation

let realOpen = "/usr/bin/open"
let environment = ProcessInfo.processInfo.environment
let folder = BackstageFolder(home: environment["HOME"] ?? NSHomeDirectory())

// The original arguments are handed on byte for byte, never rebuilt from text.
var arguments = Array(UnsafeBufferPointer(start: CommandLine.unsafeArgv, count: Int(CommandLine.argc)))

if !folder.isPaused {
    let plan = OpenPlan(
        arguments: Array(CommandLine.arguments.dropFirst()),
        environment: environment,
        workingDirectory: FileManager.default.currentDirectoryPath,
        isDirectory: { path in
            var info = stat()
            return stat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
        }
    )
    if let hint = plan.hint { HintSocket.send(hint, to: folder.socket) }
    for name in plan.removedVariables { unsetenv(name) }
    if plan.isQuiet { arguments.insert(strdup("-g"), at: min(1, arguments.count)) }
}

arguments.append(nil)
execv(realOpen, arguments)
perror(realOpen)
exit(127)
