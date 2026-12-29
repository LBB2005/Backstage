import Darwin
import Foundation

/// Looks up which programs started which.
public enum ProcessTree {
    /// The assistant that started this process, directly or through a shell, or nil.
    /// Only programs above it count, so an assistant is never its own opener.
    public static func assistant(above process: pid_t) -> Assistant? {
        ancestors(of: process).lazy.compactMap { path(of: $0) }.compactMap { Assistant(executablePath: $0) }.first
    }

    static func ancestors(of process: pid_t) -> [pid_t] {
        var found: [pid_t] = []
        var current = process
        while found.count < 40, let next = parent(of: current), next > 1, !found.contains(next) {
            found.append(next)
            current = next
        }
        return found
    }

    /// macOS gives no launch date for programs that were run directly, so ask the process itself.
    public static func startTime(of process: pid_t) -> Date? {
        details(of: process).map {
            Date(timeIntervalSince1970: Double($0.pbi_start_tvsec) + Double($0.pbi_start_tvusec) / 1_000_000)
        }
    }

    private static func parent(of process: pid_t) -> pid_t? {
        details(of: process).map { pid_t($0.pbi_ppid) }
    }

    private static func details(of process: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(process, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    static func path(of process: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(process, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
    }
}
