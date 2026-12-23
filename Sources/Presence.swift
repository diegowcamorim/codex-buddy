import Cocoa
import Darwin

/// Is Codex running? Codex Buddy shows itself only while it is, and tucks itself away once it quits.
enum CodexPresence {
    /// The `codex` executable, or Node running the @openai/codex package. Not `codex app-server`: the ChatGPT
    /// app and Codex's own daemon keep one running all the time, and that isn't you using Codex.
    static func isRunning() -> Bool {
        if let pid = lastFound, isCodexProcess(pid) { return true }   // still the same one: no need to look again
        lastFound = nil
        // One call lists every process with its short name; only likely names get a closer look.
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return false }
        let stride = MemoryLayout<kinfo_proc>.stride
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32)
        size = procs.count * stride
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return false }
        let me = getpid()
        for p in procs.prefix(size / stride) {
            let pid = p.kp_proc.p_pid
            guard pid > 0, pid != me else { continue }
            let name = withUnsafeBytes(of: p.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard name == "codex" || name == "node" else { continue }
            if isCodexProcess(pid) { lastFound = pid; return true }
        }
        return false
    }

    private static var lastFound: pid_t?

    private static func isCodexProcess(_ pid: pid_t) -> Bool {
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))   // PROC_PIDPATHINFO_MAXSIZE
        guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return false }
        let path = String(cString: buf)
        let args = arguments(pid)
        if args.contains("app-server") || path.contains("/app-server-daemon/") { return false }
        if (path as NSString).lastPathComponent == "codex" { return true }
        return path.hasSuffix("/node") && args.contains { $0.contains("@openai/codex") || $0.hasSuffix("/codex") }
    }

    /// Whether a process with this short name is running (e.g. "TouchBarServer").
    static func processRunning(named target: String) -> Bool {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return false }
        let stride = MemoryLayout<kinfo_proc>.stride
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32)
        size = procs.count * stride
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return false }
        return procs.prefix(size / stride).contains { p in
            withUnsafeBytes(of: p.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } == target
        }
    }

    /// A process's command-line arguments (KERN_PROCARGS2: argc, exec path, padding, then argv).
    private static func arguments(_ pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else { return [] }
        let argc = Int(buf.withUnsafeBytes { $0.load(as: Int32.self) })
        var i = 4
        while i < size, buf[i] != 0 { i += 1 }   // the executable path
        while i < size, buf[i] == 0 { i += 1 }   // padding
        var out: [String] = []
        while out.count < argc, i < size {
            let start = i
            while i < size, buf[i] != 0 { i += 1 }
            out.append(String(decoding: buf[start..<i], as: UTF8.self))
            i += 1
        }
        return out
    }
}
