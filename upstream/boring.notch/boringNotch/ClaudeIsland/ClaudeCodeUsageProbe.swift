//
//  ClaudeCodeUsageProbe.swift
//  boringNotch
//
//  kxisland: reads the plan usage through Claude Code when the Keychain item
//  "Claude Code-credentials" cannot be read (Claude Code rewrites it on every
//  login renewal, which takes away kxisland's "Always Allow").
//
//  Starts `claude` for a few seconds in a pseudo-terminal nobody sees, waits
//  for its input box, sends `/usage` and reads the panel once its "Refreshing
//  usage…" line is gone (ClaudeTerminalScreen + ClaudeUsageScreenParser).
//  Starting Claude Code also renews an expired login by itself. The screen is
//  read only in memory (never logged): Return is pressed only to confirm the
//  folder-trust prompt, and a login or setup screen stops the attempt, so no
//  menu item is ever picked blindly. Hooks are turned off for that run
//  (`disableAllHooks`), so the notch does not show it as a session, and
//  `/usage` sends nothing to the model. The panel is closed with Esc and
//  Claude Code quits with `/exit` (a killed Claude Code falls back to its
//  classic renderer on the next launch). Same approach as CodexBar's CLI
//  usage source.
//

import Darwin
import Foundation

actor ClaudeCodeUsageProbe {
    static let shared = ClaudeCodeUsageProbe()

    enum Outcome: Equatable, Sendable {
        /// `keychainChanged`: Claude Code rewrote its Keychain item meanwhile
        /// (it renewed the login).
        case usage(ClaudeUsageScreenReading, keychainChanged: Bool)
        /// A background attempt failed less than `failureCooldown` ago.
        case skippedCooldown
        case claudeNotFound
        case failed(FailureReason)
    }

    enum FailureReason: Equatable, Sendable {
        /// The /usage panel did not show usage in time (or kept refreshing).
        case usageNotShown
        /// Claude Code showed a login or first-run setup screen.
        case needsLogin
        /// A screen with choices kxisland does not know (nothing was picked).
        case unexpectedScreen
        /// The input box never appeared.
        case promptNotSeen
        /// Claude Code quit early (its exit code).
        case exited(Int32)
        /// Claude Code was ended by a signal (signal number).
        case killed(Int32)
        /// The pseudo-terminal or the process could not be started (errno).
        case launch(Int32)
        case noWorkingDirectory

        var logText: String {
            switch self {
            case .usageNotShown: return "usage not shown within \(Int(ClaudeCodeUsageProbe.timeout))s"
            case .needsLogin: return "needs login"
            case .unexpectedScreen: return "unexpected screen"
            case .promptNotSeen: return "prompt not seen within \(Int(ClaudeCodeUsageProbe.timeout))s"
            case let .exited(code): return "claude exited (code \(code))"
            case let .killed(signal): return "claude killed by signal \(signal)"
            case let .launch(code): return "launch failed (errno \(code))"
            case .noWorkingDirectory: return "no working directory"
            }
        }

        var summary: String {
            switch self {
            case .usageNotShown, .promptNotSeen: return String(localized: "Claude Code did not show the usage")
            case .needsLogin: return String(localized: "Claude Code needs you to log in again")
            case .unexpectedScreen: return String(localized: "Claude Code showed a screen kxisland does not recognise")
            case let .exited(code): return String(localized: "Claude Code quit early (exit code \(Int(code)))")
            case let .killed(signal): return String(localized: "Claude Code was ended by signal \(Int(signal))")
            case let .launch(code): return String(localized: "Claude Code could not be started (error \(Int(code)))")
            case .noWorkingDirectory: return String(localized: "no working folder")
            }
        }
    }

    static let failureCooldown: TimeInterval = 10 * 60
    static let timeout: TimeInterval = 20
    /// The panel must be on screen, done refreshing and unchanged this long.
    static let settleTime: TimeInterval = 0.5
    /// Big enough for the whole /usage panel without scrolling.
    static let screenRows = 50
    static let screenColumns = 100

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

    /// Reads the usage. Only one attempt runs at a time: later callers wait for
    /// the same result. After a failure, background attempts are skipped for
    /// `failureCooldown`; `userInitiated` ("Refresh now") ignores that.
    func read(userInitiated: Bool) async -> Outcome {
        if let running { return await running.value }
        if isCoolingDown(userInitiated: userInitiated) {
            ClaudeIslandModel.logger.info("quota: claude code skipped cooldown")
            return .skippedCooldown
        }
        let task = Task<Outcome, Never> { await self.attempt() }
        running = task
        let outcome = await task.value
        running = nil
        if case .usage = outcome {
            cooldownUntil = nil
        } else {
            cooldownUntil = Date().addingTimeInterval(Self.failureCooldown)
        }
        return outcome
    }

    private func attempt() async -> Outcome {
        let started = Date()
        ClaudeIslandModel.logger.info("quota: claude code start")
        guard let claude = await resolveClaude() else {
            ClaudeIslandModel.logger.info("quota: claude code failed claude not found")
            return .claudeNotFound
        }
        let outcome = await Task.detached(priority: .utility) {
            Self.run(claude: claude)
        }.value
        switch outcome {
        case let .usage(reading, keychainChanged):
            let seconds = String(format: "%.1f", Date().timeIntervalSince(started))
            let five = reading.session?.usedPercentage ?? -1
            let seven = reading.week?.usedPercentage ?? -1
            ClaudeIslandModel.logger.info("quota: claude code ok 5h=\(five, privacy: .public) 7d=\(seven, privacy: .public) in \(seconds, privacy: .public)s keychain=\(keychainChanged ? "changed" : "same", privacy: .public)")
        case let .failed(reason):
            ClaudeIslandModel.logger.info("quota: claude code failed \(reason.logText, privacy: .public)")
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
        do { try process.run() } catch { return nil }
        // Read without blocking, and only until zsh has exited: a background
        // job started by the user's profile keeps the pipe open, so its end
        // may never come.
        let output = pipe.fileHandleForReading.fileDescriptor
        _ = fcntl(output, F_SETFL, fcntl(output, F_GETFL) | O_NONBLOCK)
        let deadline = Date().addingTimeInterval(3)
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        while true {
            // Checked before reading: what zsh wrote is then already in the pipe.
            let exited = !process.isRunning
            var count = Darwin.read(output, &buffer, buffer.count)
            while count > 0, Date() < deadline {
                data.append(contentsOf: buffer[0..<count])
                count = Darwin.read(output, &buffer, buffer.count)
            }
            if exited { break }
            if Date() >= deadline {
                process.terminate()
                return nil
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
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
    /// character other than A–Z, a–z, 0–9 replaced by "-">. `/usage` leaves one;
    /// remove it, and any an earlier run may have left.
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

    /// Kills a probe still running (called when the app quits).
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
        var size = winsize(ws_row: UInt16(screenRows), ws_col: UInt16(screenColumns), ws_xpixel: 0, ws_ypixel: 0)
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

        // Replay the output onto a screen in memory (unread, a full buffer
        // would stall claude); never logged. Answers the terminal's
        // cursor-position query.
        let screen = LockedScreen(rows: screenRows, columns: screenColumns)
        let draining = RunningFlag()
        let drained = DispatchSemaphore(value: 0)
        let output = master
        let reader = Thread {
            var buffer = [UInt8](repeating: 0, count: 8192)
            var descriptor = pollfd(fd: output, events: Int16(POLLIN), revents: 0)
            while draining.isSet {
                let ready = poll(&descriptor, 1, 200)
                if ready > 0 {
                    let count = Darwin.read(output, &buffer, buffer.count)
                    if count <= 0 { break }
                    let chunk = Array(buffer[0..<count])
                    screen.feed(chunk)
                    if ScreenText.containsCursorQuery(chunk) { Self.writeAll(output, "\u{1b}[1;1R") }
                }
                if ready < 0, errno != EINTR { break }
            }
            drained.signal()
        }
        reader.start()

        let start = Date()
        var stage = Stage.starting
        var exitStatus: Int32?
        var reading: ClaudeUsageScreenReading?
        var failure: FailureReason?
        var confirmedTrust = false
        while Date().timeIntervalSince(start) < timeout {
            let kind = ScreenText.classify(screen.compactText)
            if kind == .needsLogin {
                failure = .needsLogin
                break
            }
            switch stage {
            case .starting:
                switch kind {
                case .trust:
                    // Claude Code asks once per folder; Return keeps the default "Yes".
                    // Only once: a redraw of the same prompt gets no second Return.
                    if !confirmedTrust {
                        confirmedTrust = true
                        ClaudeIslandModel.logger.info("quota: claude code confirmed folder trust")
                        writeAll(master, "\r")
                    }
                case .otherChoice:
                    failure = .unexpectedScreen
                case .ready:
                    // Let the first frame settle so keystrokes are not dropped.
                    if screen.quietFor(0.4) {
                        let seconds = String(format: "%.1f", Date().timeIntervalSince(start))
                        ClaudeIslandModel.logger.info("quota: claude code prompt ready \(seconds, privacy: .public)s")
                        writeAll(master, "/usage")
                        Thread.sleep(forTimeInterval: 0.3)
                        writeAll(master, "\r")
                        stage = .sentUsage
                    }
                case .unknown, .needsLogin:
                    break
                }
            case .sentUsage:
                // The panel has its own "Esc to cancel" footer: only the usage counts here.
                if screen.quietFor(settleTime),
                   let parsed = ClaudeUsageScreenParser.parse(lines: screen.lines, now: Date()) {
                    reading = parsed
                }
            }
            if failure != nil || reading != nil { break }
            var status: Int32 = 0
            if waitpid(pid, &status, WNOHANG) == pid {
                exitStatus = status
                break
            }
            Thread.sleep(forTimeInterval: 0.1)
        }

        // Quit politely when the input box was reached: Esc closes the panel,
        // /exit quits. Otherwise (or if it does not quit in time) signals.
        if exitStatus == nil, case .sentUsage = stage {
            writeAll(master, "\u{1b}")
            Thread.sleep(forTimeInterval: 0.3)
            writeAll(master, "/exit")
            Thread.sleep(forTimeInterval: 0.3)
            writeAll(master, "\r")
            let deadline = Date().addingTimeInterval(2)
            while Date() < deadline {
                var status: Int32 = 0
                if waitpid(pid, &status, WNOHANG) == pid {
                    exitStatus = status
                    break
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
            if exitStatus == nil {
                ClaudeIslandModel.logger.info("quota: claude code did not quit after /exit")
            }
        }
        stop(group: pid, alreadyReaped: exitStatus != nil)
        runningGroup.pid = nil
        draining.isSet = false
        _ = drained.wait(timeout: .now() + 1)
        close(master)
        screen.clear()

        let keychainChanged = ClaudeQuotaAccountFetcher.credentialsModificationDate() != baseline
        if let reading { return .usage(reading, keychainChanged: keychainChanged) }
        if let failure { return .failed(failure) }
        if let exitStatus, case .starting = stage { return .failed(Self.reason(forWaitStatus: exitStatus)) }
        if case .starting = stage { return .failed(.promptNotSeen) }
        return .failed(.usageNotShown)
    }

    private enum Stage {
        case starting
        case sentUsage
    }

    /// Decodes a `waitpid` status (the WIFEXITED / WEXITSTATUS / WTERMSIG
    /// macros are not available in Swift): exit code 1 is 256, signal 11 is 11.
    nonisolated static func reason(forWaitStatus status: Int32) -> FailureReason {
        let signal = status & 0x7F
        if signal == 0 { return .exited((status >> 8) & 0xFF) }
        return .killed(signal)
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

/// What Claude Code's screen shows, judged from the screen's text with all
/// whitespace removed, lowercased (ClaudeTerminalScreen.compactText).
/// Phrases checked against Claude Code 2.1.337.
enum ScreenText {
    enum Kind: Equatable {
        case unknown
        /// "Select login method", "Not logged in · run /login", the first-run
        /// theme picker: only the user can deal with these.
        case needsLogin
        /// The "Do you trust the files in this folder?" prompt.
        case trust
        /// Some other list of choices.
        case otherChoice
        /// The input box with its footer.
        case ready
    }

    static let loginMarkers = [
        "selectloginmethod", "notloggedin", "pleaserun/login", "run/login",
        "invalidapikey", "oauthtokenhasbeenrevoked", "oauthtokenrevoked",
        "choosethetextstyle",
    ]
    static let trustMarkers = [
        "doyoutrustthefilesinthisfolder", "yes,itrustthisfolder", "quicksafetycheck",
    ]
    static let choiceMarkers = ["entertoconfirm", "entertoselect", "esctocancel"]
    static let readyMarkers = ["forshortcuts", "shift+tabtocycle"]

    static func classify(_ text: String) -> Kind {
        if loginMarkers.contains(where: text.contains) { return .needsLogin }
        if trustMarkers.contains(where: text.contains) { return .trust }
        if choiceMarkers.contains(where: text.contains) { return .otherChoice }
        if readyMarkers.contains(where: text.contains) { return .ready }
        return .unknown
    }

    static func containsCursorQuery(_ bytes: [UInt8]) -> Bool {
        let query: [UInt8] = [0x1B, 0x5B, 0x36, 0x6E] // ESC [ 6 n
        guard bytes.count >= query.count else { return false }
        for start in 0...(bytes.count - query.count) where Array(bytes[start..<start + query.count]) == query {
            return true
        }
        return false
    }
}

/// The screen of the running Claude Code, in memory only, shared with the
/// reader thread.
private final class LockedScreen: @unchecked Sendable {
    private let lock = NSLock()
    private var screen: ClaudeTerminalScreen
    private var lastOutput = Date()

    init(rows: Int, columns: Int) {
        screen = ClaudeTerminalScreen(rows: rows, columns: columns)
    }

    func feed(_ chunk: [UInt8]) {
        lock.withLock {
            screen.feed(chunk)
            lastOutput = Date()
        }
    }

    var lines: [String] { lock.withLock { screen.lines } }
    var compactText: String { lock.withLock { screen.compactText } }

    func quietFor(_ seconds: TimeInterval) -> Bool {
        lock.withLock { Date().timeIntervalSince(lastOutput) >= seconds }
    }

    func clear() {
        lock.withLock { screen.clear() }
    }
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
