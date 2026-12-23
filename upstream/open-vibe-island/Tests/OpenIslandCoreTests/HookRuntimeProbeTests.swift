import Foundation
import Testing
@testable import OpenIslandCore

struct HookRuntimeProbeTests {
    private func ps(_ column: String, _ pid: pid_t) -> String? {
        SubprocessRunner.output(executablePath: "/bin/ps", arguments: ["-p", "\(pid)", "-o", "\(column)="], timeout: 10)
    }

    /// The in-process lookups answer what `ps` does, for every process of this user.
    @Test
    func matchesPS() throws {
        let listing = try #require(SubprocessRunner.output(
            executablePath: "/bin/ps", arguments: ["-x", "-o", "pid=,ppid=,tty="], timeout: 10
        ))
        for line in listing.split(separator: "\n").prefix(400) {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count == 3, let pid = pid_t(fields[0]), let parent = pid_t(fields[1]) else { continue }
            // Gone or re-parented since the listing: ask `ps` again before failing.
            let tty = fields[2] == "??" ? nil : "/dev/\(fields[2])"
            if HookRuntimeProbe.controllingTTY(of: pid) != tty {
                #expect(ps("tty", pid) != String(fields[2]))
            }
            if HookRuntimeProbe.parentPID(of: pid) != parent {
                #expect(ps("ppid", pid) != String(parent))
            }
        }
    }

    /// An unanswered permission prompt must not outlast the hook itself.
    @Test
    func osascriptEndsBeforeTheHookTimesOut() {
        let shortest = min(CodexHookInstaller.managedTimeout, GrokHookInstaller.managedTimeout, KimiHookInstaller.managedTimeout)
        #expect(HookRuntimeProbe.osascriptTimeout + 10 <= TimeInterval(shortest))
    }

    @Test
    func unknownProcessHasNoAnswers() {
        #expect(HookRuntimeProbe.controllingTTY(of: 99_999_999) == nil)
        #expect(HookRuntimeProbe.parentPID(of: 99_999_999) == nil)
    }
}
