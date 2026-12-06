//
//  ClaudeLoginRenewer.swift
//  boringNotch
//
//  kxisland: renews Claude Code's login when its access token has expired, so
//  the usage gauge recovers without the user opening a terminal.
//
//  kxisland never touches the refresh token. Instead it starts `claude` in the
//  background for a few seconds (in a pseudo-terminal nobody sees), presses
//  Return and sends `/status`, which makes Claude Code renew its own login.
//  Success means the Keychain item "Claude Code-credentials" was rewritten.
//  Hooks are turned off for that run (`disableAllHooks`), so the notch does not
//  show it as a session, and `/status` sends nothing to the model.
//  Same approach as CodexBar's delegated refresh.
//

import Darwin
import Foundation

actor ClaudeLoginRenewer {
    static let shared = ClaudeLoginRenewer()

    enum Outcome: Equatable, Sendable {
        case renewed
        /// A background attempt failed less than `failureCooldown` ago.
        case skippedCooldown
        case claudeNotFound
        case failed(FailureReason)
    }

    enum FailureReason: Equatable, Sendable {
        /// Claude Code ran but the Keychain item did not change.
        case notRenewed
        /// Claude Code quit before renewing (exit status).
        case exited(Int32)
        /// The pseudo-terminal or the process could not be started (errno).
        case launch(Int32)
        case noWorkingDirectory

        var logText: String {
            switch self {
            case .notRenewed: return "not renewed within \(Int(ClaudeLoginRenewer.timeout))s"
            case let .exited(status): return "claude exited (\(status))"
            case let .launch(code): return "launch failed (errno \(code))"
            case .noWorkingDirectory: return "no working directory"
            }
        }

        var summary: String {
            switch self {
            case .notRenewed: return String(localized: "Claude Code did not renew it")
            case let .exited(status): return String(localized: "Claude Code quit early (status \(Int(status)))")
            case let .launch(code): return String(localized: "Claude Code could not be started (error \(Int(code)))")
            case .noWorkingDirectory: return String(localized: "no working folder")
            }
        }
    }

    static let failureCooldown: TimeInterval = 10 * 60
    static let timeout: TimeInterval = 10

    #if DEBUG
    /// Debug only: use this path for `claude` (a missing file makes the lookup fail).
    static let debugClaudePathKey = "kxisland.debugClaudePath"
    #endif

    private var running: Task<Outcome, Never>?
    private var cooldownUntil: Date?
    private var claudeURL: URL?

    private init() {}

    /// True when a background attempt would be skipped right now.
    func isCoolingDown(userInitiated: Bool) -> Bool {
        guard !userInitiated, running == nil, let cooldownUntil else { return false }
        return Date() < cooldownUntil
    }

    /// Renews the login. Only one attempt runs at a time: later callers wait for
    /// the same result. After a failure, background attempts are skipped for
    /// `failureCooldown`; `userInitiated` ("Refresh now") ignores that.
    func renew(userInitiated: Bool) async -> Outcome {
        if let running { return await running.value }
        if isCoolingDown(userInitiated: userInitiated) {
            ClaudeIslandModel.logger.info("quota: renew skipped cooldown")
            return .skippedCooldown
        }
        let task = Task<Outcome, Never> { await self.attempt() }
        running = task
        let outcome = await task.value
        running = nil
        cooldownUntil = outcome == .renewed ? nil : Date().addingTimeInterval(Self.failureCooldown)
        return outcome
    }

    /// Treats the last attempt as failed (its result did not work after all).
    func startCooldown() {
        cooldownUntil = Date().addingTimeInterval(Self.failureCooldown)
    }

    private func attempt() async -> Outcome {
        let started = Date()
        ClaudeIslandModel.logger.info("quota: renew start")
        guard let claude = await resolveClaude() else {
            ClaudeIslandModel.logger.info("quota: renew failed claude not found")
            return .claudeNotFound
        }
        let outcome = await Task.detached(priority: .utility) {
            Self.run(claude: claude)
        }.value
        switch outcome {
        case .renewed:
            let seconds = Date().timeIntervalSince(started)
            ClaudeIslandModel.logger.info("quota: renew ok \(String(format: "%.1f", seconds), privacy: .public)s")
        case let .failed(reason):
            ClaudeIslandModel.logger.info("quota: renew failed \(reason.logText, privacy: .public)")
        case .skippedCooldown, .claudeNotFound:
            break
        }
        return outcome
    }

    // MARK: - Finding claude

    private func resolveClaude() async -> URL? {
        let fm = FileManager.default
        #if DEBUG
        if let override = UserDefaults.standard.string(forKey: Self.debugClaudePathKey), !override.isEmpty {
            return fm.isExecutableFile(atPath: override) ? URL(fileURLWithPath: override) : nil
        }
        #endif
        if let claudeURL, fm.isExecutableFile(atPath: claudeURL.path) { return claudeURL }
        claudeURL = nil

        let home = fm.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
            "\(home)/.claude/local/claude",
        ]
        if let path = candidates.first(where: { fm.isExecutableFile(atPath: $0) }) {
            claudeURL = URL(fileURLWithPath: path)
        } else if let path = await Task.detached(priority: .utility, operation: { Self.loginShellLookup() }).value {
            claudeURL = URL(fileURLWithPath: path)
        }
        return claudeURL
    }

    /// `command -v claude` in a login shell (the app's own PATH lacks the user's
    /// additions). Gives up after 3 seconds.
    private nonisolated static func loginShellLookup() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", "command -v claude"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return nil }
        if done.wait(timeout: .now() + 3) == .timedOut {
            process.terminate()
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let path = String(decoding: data, as: UTF8.self)
            .split(whereSeparator: \.isNewline).last.map(String.init)?
            .trimmingCharacters(in: .whitespaces)
        guard let path, path.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: path) else { return nil }
        return path
    }

    // MARK: - Running claude

    /// `~/Library/Application Support/boringNotch/claude-renew`, mode 700.
    nonisolated static var workingDirectory: URL? {
        let fm = FileManager.default
        guard let support = try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                        appropriateFor: nil, create: true) else { return nil }
        let dir = support.appendingPathComponent("boringNotch", isDirectory: true)
            .appendingPathComponent("claude-renew", isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        } catch {
            return nil
        }
        return dir
    }

    /// Claude Code keeps transcripts in ~/.claude/projects/<cwd with every
    /// character other than A–Z, a–z, 0–9 replaced by "-">. `/status` normally
    /// leaves none; remove any an earlier run may have left.
    private nonisolated static func removeTranscripts(for directory: URL) {
        let name = String(directory.path.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        let fm = FileManager.default
        let projects = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        guard let files = try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil) else { return }
        for file in files where file.pathExtension == "jsonl" {
            try? fm.removeItem(at: file)
        }
    }

    /// PID of the process group being run, for `terminateRunning()`.
    private nonisolated static let runningGroup = RunningGroup()

    /// Kills a renewal still running (called when the app quits).
    nonisolated static func terminateRunning() {
        if let pid = runningGroup.pid { killpg(pid, SIGKILL) }
    }

    private nonisolated static func run(claude: URL) -> Outcome {
        guard let directory = workingDirectory else { return .failed(.noWorkingDirectory) }
        removeTranscripts(for: directory)
        defer { removeTranscripts(for: directory) }

        let baseline = ClaudeQuotaAccountFetcher.credentialsModificationDate()

        var master: Int32 = -1
        var slave: Int32 = -1
        var size = winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&master, &slave, nil, nil, &size) == 0 else { return .failed(.launch(errno)) }

        let pid: pid_t
        switch spawn(claude: claude, directory: directory, terminal: slave) {
        case let .success(spawned): pid = spawned
        case let .failure(error):
            close(slave)
            close(master)
            return .failed(.launch(error.code))
        }
        close(slave)
        runningGroup.pid = pid

        // Drain the output (unread, a full buffer would stall claude); never logged.
        let draining = RunningFlag()
        let drained = DispatchSemaphore(value: 0)
        let output = master
        let reader = Thread {
            var buffer = [UInt8](repeating: 0, count: 4096)
            var descriptor = pollfd(fd: output, events: Int16(POLLIN), revents: 0)
            while draining.isSet {
                let ready = poll(&descriptor, 1, 200)
                if ready > 0, read(output, &buffer, buffer.count) <= 0 { break }
                if ready < 0, errno != EINTR { break }
            }
            drained.signal()
        }
        reader.start()

        let start = Date()
        var nextReturn = start
        var sentStatus = false
        var exitStatus: Int32?
        var renewed = false
        while Date().timeIntervalSince(start) < timeout {
            let now = Date()
            if now >= nextReturn {
                writeAll(master, "\r")
                nextReturn = now.addingTimeInterval(0.8)
            }
            if !sentStatus, now.timeIntervalSince(start) >= 1.5 {
                writeAll(master, "/status\r")
                sentStatus = true
            }
            if changed(since: baseline) {
                renewed = true
                break
            }
            var status: Int32 = 0
            if waitpid(pid, &status, WNOHANG) == pid {
                exitStatus = status
                // It may have renewed just before quitting.
                renewed = changed(since: baseline)
                break
            }
            Thread.sleep(forTimeInterval: 0.5)
        }

        stop(group: pid, alreadyReaped: exitStatus != nil)
        runningGroup.pid = nil
        draining.isSet = false
        _ = drained.wait(timeout: .now() + 1)
        close(master)

        if renewed { return .renewed }
        if let exitStatus { return .failed(.exited(exitStatus)) }
        return .failed(.notRenewed)
    }

    /// The Keychain item exists and was written after `baseline`. A missing item
    /// (Claude Code may delete and re-add it) does not count yet.
    private nonisolated static func changed(since baseline: Date?) -> Bool {
        guard let date = ClaudeQuotaAccountFetcher.credentialsModificationDate() else { return false }
        return date != baseline
    }

    private nonisolated static func spawn(claude: URL, directory: URL, terminal: Int32) -> Result<pid_t, SpawnError> {
        let settings = #"{"disableAllHooks":true,"remoteControlAtStartup":false}"#
        let arguments = [claude.path, "--allowed-tools", "", "--strict-mcp-config", "--settings", settings]

        var environment = ProcessInfo.processInfo.environment
        for key in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN",
                    "CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT"] {
            environment.removeValue(forKey: key)
        }
        environment["DISABLE_AUTOUPDATER"] = "1"
        if environment["TERM"] == nil { environment["TERM"] = "xterm-256color" }
        let claudeDirectory = claude.deletingLastPathComponent().path
        environment["PATH"] = [claudeDirectory, environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"].joined(separator: ":")

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        for target in Int32(0)...2 { posix_spawn_file_actions_adddup2(&actions, terminal, target) }
        posix_spawn_file_actions_addchdir_np(&actions, directory.path)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Own session (so its own process group, killed as a whole) and no
        // inherited descriptors besides the terminal.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))

        let argv = arguments.map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }
        var pid: pid_t = 0
        let code = posix_spawn(&pid, claude.path, &actions, &attributes, argv, envp)
        return code == 0 ? .success(pid) : .failure(SpawnError(code: code))
    }

    /// SIGTERM to the whole group, SIGKILL after a second, then reap.
    private nonisolated static func stop(group pid: pid_t, alreadyReaped: Bool) {
        killpg(pid, SIGTERM)
        var reaped = alreadyReaped
        let deadline = Date().addingTimeInterval(1)
        while !reaped, Date() < deadline {
            var status: Int32 = 0
            if waitpid(pid, &status, WNOHANG) == pid { reaped = true; break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        // Anything left in the group (or claude itself) gets SIGKILL. Errors
        // (no such group, or only zombies left: EPERM on macOS) are expected.
        killpg(pid, SIGKILL)
        if !reaped {
            var status: Int32 = 0
            waitpid(pid, &status, 0)
        }
    }

    private nonisolated static func writeAll(_ fd: Int32, _ text: String) {
        var bytes = Array(text.utf8)
        bytes.withUnsafeMutableBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if written <= 0 { return }
                offset += written
            }
        }
    }
}

private struct SpawnError: Error {
    let code: Int32
}

/// A flag shared with the output reader thread.
private final class RunningFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = true

    var isSet: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// The process group of the renewal in progress, readable from any thread.
private final class RunningGroup: @unchecked Sendable {
    private let lock = NSLock()
    private var value: pid_t?

    var pid: pid_t? {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}
