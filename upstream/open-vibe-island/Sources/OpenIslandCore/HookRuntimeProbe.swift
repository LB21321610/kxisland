import Darwin
import Foundation

/// What every agent's hook payload looks up about the terminal it runs in.
/// Runs on every hook event, while the agent waits for the hook to finish.
enum HookRuntimeProbe {
    /// The terminal of this process, else of its parent. In-process equivalent of
    /// `/usr/bin/tty` followed by `/bin/ps -p <ppid> -o tty=`.
    static func currentTTY() -> String? {
        if let name = ttyname(STDIN_FILENO) {
            return String(cString: name)
        }
        return controllingTTY(of: getppid())
    }

    /// `/dev/…` path of a process's controlling terminal, nil when it has none.
    static func controllingTTY(of pid: pid_t) -> String? {
        guard let info = kernelProcessInfo(of: pid) else { return nil }
        let device = info.kp_eproc.e_tdev
        guard device != -1, let name = devname(device, S_IFCHR) else { return nil }
        let tty = String(cString: name)
        // devname answers "??" for a device it does not know.
        guard !tty.isEmpty, tty != "??" else { return nil }
        return "/dev/\(tty)"
    }

    static func parentPID(of pid: pid_t) -> pid_t? {
        kernelProcessInfo(of: pid)?.kp_eproc.e_ppid
    }

    private static func kernelProcessInfo(of pid: pid_t) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }

    /// Leaves time to answer macOS's Automation permission prompt, but ends well
    /// before the agents give up on the whole hook (45 s for Codex, Grok and Kimi).
    static let osascriptTimeout: TimeInterval = 30

    /// Runs an AppleScript that joins its values with ASCII 31 and splits them again.
    static func osascriptValues(script: String, timeout: TimeInterval = osascriptTimeout) -> [String] {
        guard let raw = SubprocessRunner.output(
            executablePath: "/usr/bin/osascript",
            arguments: ["-e", script],
            timeout: timeout
        ) else {
            return []
        }
        return splitValues(raw)
    }

    static func splitValues(_ raw: String) -> [String] {
        raw
            .components(separatedBy: "\u{1F}")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
}
