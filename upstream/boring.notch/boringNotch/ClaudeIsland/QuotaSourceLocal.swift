//
//  QuotaSourceLocal.swift
//  boringNotch
//
//  kxisland: the AI services whose own command-line tool is logged in on this
//  Mac: Grok CLI and Gemini CLI (their login files are read, never written or
//  renewed), Grok Build 2, whose `cursor::session` is asked with the documented
//  `grok usage --json`, DeepSeek Harness, whose saved API key is read the same
//  way, and Antigravity CLI, which is asked with its documented
//  `agy usage --json`. Google's terms do not allow other apps to use
//  Antigravity's login, so that one is never read. Nothing here is logged.
//

import Darwin
import Foundation

struct QuotaSourceLocal: Sendable {
    var home = FileManager.default.homeDirectoryForCurrentUser
    /// Where `agy` is looked for before asking a login shell; nil: the usual places.
    var agyCandidates: [String]?
    /// Where `grok` is looked for before asking a login shell; nil: the usual places.
    var grokCandidates: [String]?

    // MARK: Login files

    func grokToken(now: Date = Date()) -> Result<String, QuotaSourceError> {
        guard let data = read(".grok/auth.json") else { return .failure(.needsLogin("grok login")) }
        return QuotaSourceParser.grokLogin(data, now: now)
    }

    func geminiToken(now: Date = Date()) -> Result<String, QuotaSourceError> {
        guard let data = read(".gemini/oauth_creds.json") else { return .failure(.needsLogin("gemini")) }
        return QuotaSourceParser.geminiLogin(data, now: now)
    }

    private static let harnessFile = ".dsh/.credentials.yaml"

    /// Whether DeepSeek Harness was set up on this Mac; its file is not opened.
    var hasHarness: Bool {
        FileManager.default.fileExists(atPath: home.appendingPathComponent(Self.harnessFile).path)
    }

    func harnessKey() -> Result<String, QuotaSourceError> {
        guard let key = read(Self.harnessFile).flatMap(QuotaSourceParser.harnessKey) else { return .failure(.needsHarnessKey(refused: false)) }
        return .success(key)
    }

    private func read(_ path: String) -> Data? {
        guard let data = try? Data(contentsOf: home.appendingPathComponent(path)), data.count < 1 << 20 else { return nil }
        return data
    }

    // MARK: Grok CLI

    /// `grok usage --json` reads the plan with whatever login Grok CLI holds,
    /// including Grok Build 2's `cursor::session`.
    func grokCLIUsage(now: Date = Date()) -> Result<QuotaSourceSnapshot, QuotaSourceError> {
        let tool = "Grok CLI"
        guard let grok = findGrok() else { return .failure(.needsTool(tool)) }
        var environment = ProcessInfo.processInfo.environment
        environment["GROK_DISABLE_AUTOUPDATER"] = "1"
        environment["HOME"] = home.path
        environment["GROK_HOME"] = home.appendingPathComponent(".grok").path
        // The tool may start helpers installed beside it.
        environment["PATH"] = [(grok as NSString).deletingLastPathComponent, "/opt/homebrew/bin", "/usr/local/bin",
                               environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"].joined(separator: ":")
        // Logged out, it must not open a browser in the background.
        environment["BROWSER"] = "/usr/bin/false"

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kxisland-grok-\(UUID().uuidString)", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil else {
            return .failure(.unsupported)
        }
        defer { try? FileManager.default.removeItem(at: folder) }

        // An older one would take "usage" for something to ask the model; asked
        // for help it only prints its own.
        guard let help = Self.run(grok, ["usage", "--help"], environment: environment, folder: folder, timeout: 10) else {
            return .failure(.network("grok: time-out"))
        }
        let options = String(decoding: help.output, as: UTF8.self).lowercased()
        guard help.status == 0, options.contains("grok usage"), options.contains("--json") else { return .failure(.needsTool(tool)) }
        guard let usage = Self.run(grok, ["usage", "--json"], environment: environment, folder: folder, timeout: 60) else {
            return .failure(.network("grok: time-out"))
        }
        if usage.status == 0, let snapshot = QuotaSourceParser.grokUsage(usage.output, now: now) { return .success(snapshot) }
        // What went wrong is on stderr.
        let words = String(decoding: usage.output + usage.errors, as: UTF8.self).lowercased()
        if ["unknown command", "unrecognized", "unexpected argument", "report usage yet"].contains(where: words.contains) {
            return .failure(.needsTool(tool))
        }
        if usage.status != 0, words.allSatisfy(\.isWhitespace) { return .failure(.needsLogin("grok login")) }
        let isLoggedOut = ["sign in", "signin", "log in", "login", "authenticat", "not signed"].contains(where: words.contains)
        if isLoggedOut { return .failure(.needsLogin("grok login")) }
        // "can't show your plan's usage here yet" stays so; any other failure,
        // such as no connection, can be over soon.
        if usage.status == 0 || words.contains("usage here yet") { return .failure(.unsupported) }
        return .failure(.network("grok usage"))
    }

    private func findGrok() -> String? {
        findTool("grok", grokCandidates, ["\(home.path)/.grok/bin/grok", "\(home.path)/.local/bin/grok",
                                          "/opt/homebrew/bin/grok", "/usr/local/bin/grok"])
    }

    // MARK: Antigravity CLI

    /// `agy usage` exists since this version; an older one would take "usage"
    /// for something to ask the model.
    static let oldestAgy = [1, 5, 22]

    func antigravity(now: Date = Date()) -> Result<QuotaSourceSnapshot, QuotaSourceError> {
        let tool = "Antigravity CLI"
        guard let agy = findAgy() else { return .failure(.needsTool(tool)) }
        var environment = ProcessInfo.processInfo.environment
        environment["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
        // The tool may start helpers installed beside it.
        environment["PATH"] = [(agy as NSString).deletingLastPathComponent, "/opt/homebrew/bin", "/usr/local/bin",
                               environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"].joined(separator: ":")
        // Logged out, it must not open a browser in the background.
        environment["BROWSER"] = "/usr/bin/false"

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kxisland-agy-\(UUID().uuidString)", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil else {
            return .failure(.unsupported)
        }
        defer { try? FileManager.default.removeItem(at: folder) }

        guard let version = Self.run(agy, ["--version"], environment: environment, folder: folder, timeout: 10),
              version.status == 0, Self.isRecent(version.output) else { return .failure(.needsTool(tool)) }
        guard let usage = Self.run(agy, ["usage", "--json"], environment: environment, folder: folder, timeout: 60) else {
            return .failure(.network("agy: time-out"))
        }
        if let snapshot = QuotaSourceParser.antigravity(usage.output, now: now) { return .success(snapshot) }
        let words = String(decoding: usage.output + usage.errors, as: UTF8.self).lowercased()
        let isLoggedOut = ["sign in", "signin", "log in", "login", "authenticat", "invalid_grant"].contains(where: words.contains)
        return .failure(isLoggedOut ? .needsLogin("agy login") : .unsupported)
    }

    /// "1.5.22" or later, in the first version number of the text.
    static func isRecent(_ output: Data) -> Bool {
        let text = String(decoding: output.prefix(4096), as: UTF8.self)
        guard let range = text.range(of: #"\d+\.\d+\.\d+"#, options: .regularExpression) else { return false }
        let version = text[range].split(separator: ".").compactMap { Int($0) }
        return version.count == 3 && !version.lexicographicallyPrecedes(oldestAgy)
    }

    private func findAgy() -> String? {
        findTool("agy", agyCandidates, ["\(home.path)/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy"])
    }

    /// The first executable of `candidates`, or of `usual` and then a login
    /// shell when `candidates` is nil (the tests pass their own list).
    private func findTool(_ name: String, _ candidates: [String]?, _ usual: [String]) -> String? {
        let files = FileManager.default
        let paths = candidates ?? usual
        if let path = paths.first(where: files.isExecutableFile) { return path }
        guard candidates == nil,
              let shell = Self.run("/bin/zsh", ["-lc", "command -v \(name)"], environment: ProcessInfo.processInfo.environment, folder: home, timeout: 5) else { return nil }
        let path = String(decoding: shell.output, as: UTF8.self).split(whereSeparator: \.isNewline).last.map { $0.trimmingCharacters(in: .whitespaces) }
        return path.flatMap { $0.hasPrefix("/") && files.isExecutableFile(atPath: $0) ? $0 : nil }
    }

    // MARK: Running a tool

    struct Output {
        let status: Int32
        let output: Data
        let errors: Data
    }

    static let maxOutput = 1 << 20

    /// Runs a tool without input, in its own process group. Nil when it could
    /// not start, wrote too much or was not done in time (then it is ended with
    /// whatever it started). Blocks: never call it on the main thread.
    static func run(_ path: String, _ arguments: [String], environment: [String: String], folder: URL, timeout: TimeInterval) -> Output? {
        let files = ["out", "err"].map { FileManager.default.temporaryDirectory.appendingPathComponent("kxisland-\(UUID().uuidString).\($0)") }
        defer { files.forEach { try? FileManager.default.removeItem(at: $0) } }

        // Files instead of pipes: a helper left behind cannot keep them open.
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attributes)
        }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, files[0].path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        posix_spawn_file_actions_addopen(&actions, 2, files[1].path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        posix_spawn_file_actions_addchdir_np(&actions, folder.path)
        posix_spawnattr_setpgroup(&attributes, 0)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT))

        var argv: [UnsafeMutablePointer<CChar>?] = ([path] + arguments).map { strdup($0) } + [nil]
        var envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var pid: pid_t = 0
        guard posix_spawn(&pid, path, &actions, &attributes, &argv, &envp) == 0 else { return nil }
        defer { killpg(pid, SIGKILL) }

        func size(_ file: URL) -> Int {
            var info = stat()
            return stat(file.path, &info) == 0 ? Int(info.st_size) : 0
        }
        let deadline = Date().addingTimeInterval(timeout)
        var status: Int32 = 0
        while true {
            let ended = waitpid(pid, &status, WNOHANG)
            if ended == pid { break }
            if ended < 0, errno != EINTR { return nil }
            if Date() >= deadline || files.contains(where: { size($0) > maxOutput }) {
                killpg(pid, SIGKILL)
                waitpid(pid, &status, 0)
                return nil
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        let output = files.map { (try? Data(contentsOf: $0)) ?? Data() }
        guard output.allSatisfy({ $0.count <= maxOutput }) else { return nil }
        // The low bits hold the signal that ended it, the next byte its exit code.
        return Output(status: status & 0x7f == 0 ? (status >> 8) & 0xff : -1, output: output[0], errors: output[1])
    }
}
