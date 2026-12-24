import Darwin

/// Finds an app's process when macOS doesn't report it.
///
/// `NSRunningApplication.processIdentifier` can be -1 for an app that is running. Discord is one:
/// its launcher in /Applications replaces itself with the real app, keeping the same process.
public enum ProcessLookup {
    /// The reported process ID if it's valid, otherwise the process running `executablePath`
    /// that `isSameApp` accepts. Nil when there is none (yet).
    public static func processID(reported: pid_t, executablePath: String?, isSameApp: (pid_t) -> Bool) -> pid_t? {
        if reported > 0 { return reported }
        guard let executablePath else { return nil }
        return runningProcessIDs().first { path(of: $0) == executablePath && isSameApp($0) }
    }

    private static func runningProcessIDs() -> [pid_t] {
        // Leave room for processes that start between the two calls.
        var pids = [pid_t](repeating: 0, count: Int(max(proc_listallpids(nil, 0), 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(Int(max(count, 0))).filter { $0 > 0 }
    }

    static func path(of pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
    }
}
