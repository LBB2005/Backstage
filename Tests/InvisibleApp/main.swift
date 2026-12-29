// A test app with no window and no icon. It writes down how it was opened, then quits by itself.
import AppKit

let markers = ["CLAUDE_CODE_CHILD_SESSION", "AI_AGENT"].filter { ProcessInfo.processInfo.environment[$0] != nil }
let arguments = Array(CommandLine.arguments.dropFirst())
if let report = arguments.first {
    try? (Array(arguments.dropFirst()) + ["markers:\(markers.count)"]).joined(separator: "\n")
        .write(toFile: report, atomically: true, encoding: .utf8)
}
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { _ in exit(0) }
app.run()
