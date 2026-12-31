//
//  CodexQuota.swift
//  boringNotch
//
//  kxisland: Codex usage (rate limits) for the closed-notch gauges and the
//  Usage tab. Two sources, the newer wins:
//  - Codex's own session logs (~/.codex/sessions/**/rollout-*.jsonl): every
//    turn writes a `token_count` event with the current rate limits. Local,
//    read from the end of the newest few files.
//  - The Codex account: `codex app-server`, request `account/rateLimits/read`,
//    using Codex's own login. Started for about a second, at most every
//    5 minutes in the background; it starts no session and no MCP server.
//  Never logs message contents.
//

import AppKit
import Foundation
import OpenIslandCore

/// One Codex rate-limit window ("primary" is the shorter one).
struct CodexQuotaWindow: Equatable, Sendable {
    let usedPercentage: Double
    let windowMinutes: Int
    let resetsAt: Date?
}

struct CodexQuotaSnapshot: Equatable, Sendable {
    var primary: CodexQuotaWindow?
    var secondary: CodexQuotaWindow?
    /// "free", "plus", "pro", … as Codex reports it.
    var planType: String?
    /// When the numbers were current (the log line's time, or the account read).
    var cachedAt: Date?

    /// Windows that have data, shortest first.
    var windows: [CodexQuotaWindow] {
        [primary, secondary].compactMap { $0 }.sorted { $0.windowMinutes < $1.windowMinutes }
    }

    var isEmpty: Bool { primary == nil && secondary == nil }
}

// MARK: - Session logs

enum CodexQuotaLogReader {
    /// Newest rollout files looked at (a turn in any of them updates the limits).
    static let maxFiles = 4

    /// The logs of the Codex a terminal runs. Only that one's: `CODEX_HOME` may
    /// be there to keep two accounts apart. Not on the main thread: see
    /// `ClaudeCodeLookup.codexHomes`.
    static var sessionsRoot: URL {
        ClaudeCodeLookup.codexHomes()[0].appendingPathComponent("sessions", isDirectory: true).resolvingSymlinksInPath()
    }

    /// Files kept from the last full scan: enough that a session started
    /// days ago and still running is found without walking the whole tree.
    static let cachedFiles = 32
    /// The whole tree is walked at most this often; in between only the
    /// cached files and the newest day folders are looked at.
    static let fullScanInterval: TimeInterval = 10 * 60
    /// Newest YYYY/MM/DD folders looked at between full scans (new sessions).
    static let recentDays = 2

    private final class Cache: @unchecked Sendable {
        let lock = NSLock()
        var root: URL?
        var files: [URL] = []
        var scannedAt: Date?
        /// What each of the newest files gave, for as long as the file is unchanged.
        var records: [String: Record] = [:]
    }

    private struct Record {
        let modified: Date
        let size: Int
        let snapshot: CodexQuotaSnapshot?
    }

    private static let cache = Cache()

    /// The newest rate-limit record in Codex's session logs, or nil.
    static func load(root: URL = sessionsRoot, now: Date = Date()) -> CodexQuotaSnapshot? {
        cache.lock.lock()
        defer { cache.lock.unlock() }
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return nil }
        var candidates: [URL]
        if cache.root == root, let scannedAt = cache.scannedAt,
           now.timeIntervalSince(scannedAt) < fullScanInterval {
            candidates = cache.files
            for day in dayDirectories(root: root).prefix(recentDays) {
                candidates += rolloutFiles(in: day)
            }
        } else {
            candidates = allRolloutFiles(root: root)
            cache.root = root
            cache.scannedAt = now
        }
        var seen = Set<String>()
        let files: [(url: URL, modified: Date, size: Int)] = candidates.compactMap { url in
            // A kept URL remembers the values of the last look.
            var url = url
            url.removeAllCachedResourceValues()
            guard seen.insert(url.path).inserted,
                  let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { return nil }
            return (url, values.contentModificationDate ?? .distantPast, values.fileSize ?? -1)
        }
        let sorted = files.sorted { $0.modified > $1.modified }
        cache.files = sorted.prefix(cachedFiles).map(\.url)
        var records: [String: Record] = [:]
        for file in sorted.prefix(maxFiles) {
            let path = file.url.path
            if let known = cache.records[path], known.modified == file.modified, known.size == file.size {
                records[path] = known
            } else if fm.isReadableFile(atPath: path) {
                records[path] = Record(modified: file.modified, size: file.size,
                                       snapshot: latestRecord(in: file.url, modified: file.modified))
            }
        }
        cache.records = records
        return sorted.prefix(maxFiles)
            .compactMap { records[$0.url.path]?.snapshot }
            .max { ($0.cachedAt ?? .distantPast) < ($1.cachedAt ?? .distantPast) }
    }

    /// The YYYY/MM/DD folders under `root`, newest first. Lists folders only.
    static func dayDirectories(root: URL) -> [URL] {
        func children(_ url: URL) -> [URL] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
            return names.filter { !$0.hasPrefix(".") && Int($0) != nil }
                .sorted { (Int($0) ?? 0) > (Int($1) ?? 0) }
                .map { url.appendingPathComponent($0, isDirectory: true) }
        }
        return children(root).flatMap { year in
            children(year).flatMap { month in children(month) }
        }
    }

    static func rolloutFiles(in directory: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasPrefix("rollout-") && $0.hasSuffix(".jsonl") }
            .map { directory.appendingPathComponent($0) }
    }

    private static func allRolloutFiles(root: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return [] }
        var files: [URL] = []
        for case let url as URL in enumerator
        where url.lastPathComponent.hasPrefix("rollout-") && url.pathExtension == "jsonl" {
            files.append(url)
        }
        return files
    }

    /// The last `token_count` event with rate limits, read from the end of the
    /// file (256 KB, growing to at most 4 MB).
    static func latestRecord(in url: URL, modified: Date, maxBytes: Int = 4 << 20) -> CodexQuotaSnapshot? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size > 0 else { return nil }
        var chunk = 256 << 10
        while true {
            let length = min(UInt64(chunk), size)
            let start = size - length
            guard (try? handle.seek(toOffset: start)) != nil,
                  let data = try? handle.read(upToCount: Int(length)) else { return nil }
            var lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
            if start > 0, !lines.isEmpty { lines.removeFirst() }
            for line in lines.reversed() {
                if let snapshot = snapshot(fromLine: line, fallback: modified) { return snapshot }
            }
            if start == 0 || chunk >= maxBytes { return nil }
            chunk *= 4
        }
    }

    private static let tokenCountMarker = Data("\"token_count\"".utf8)

    static func snapshot(fromLine line: Data.SubSequence, fallback: Date) -> CodexQuotaSnapshot? {
        // Cheap check before parsing: most lines are messages and tool output.
        guard line.range(of: tokenCountMarker) != nil,
              let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
              object["type"] as? String == "event_msg",
              let payload = object["payload"] as? [String: Any],
              payload["type"] as? String == "token_count",
              let limits = payload["rate_limits"] as? [String: Any] else { return nil }
        let snapshot = CodexQuotaSnapshot(
            primary: window(limits["primary"], usedKey: "used_percent", minutesKey: "window_minutes", resetKey: "resets_at"),
            secondary: window(limits["secondary"], usedKey: "used_percent", minutesKey: "window_minutes", resetKey: "resets_at"),
            planType: limits["plan_type"] as? String,
            cachedAt: (object["timestamp"] as? String).flatMap(parseTimestamp) ?? fallback
        )
        return snapshot.isEmpty ? nil : snapshot
    }

    /// Ten years: a longer window is not a real one (see `UsageNumber`).
    private static let maxWindowMinutes: Double = 10 * 366 * 24 * 60

    static func window(_ value: Any?, usedKey: String, minutesKey: String, resetKey: String) -> CodexQuotaWindow? {
        guard let object = value as? [String: Any],
              let used = number(object[usedKey]).flatMap(UsageNumber.percentage),
              let minutes = number(object[minutesKey]), minutes >= 1, minutes <= maxWindowMinutes else { return nil }
        let reset = number(object[resetKey]).flatMap(UsageNumber.date(secondsSince1970:))
        return CodexQuotaWindow(usedPercentage: used, windowMinutes: Int(minutes), resetsAt: reset)
    }

    static func number(_ value: Any?) -> Double? {
        switch value {
        case let number as NSNumber: return number.doubleValue
        case let string as String: return Double(string)
        default: return nil
        }
    }

    private static func parseTimestamp(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: string) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: string)
    }
}

// MARK: - Account (codex app-server)

enum CodexQuotaProbe {
    enum Failure: Error, Equatable {
        case codexNotFound
        case launchFailed
        case timedOut
        /// The app-server answered with an error (for example not signed in).
        case serverError(String)
        case badResponse
    }

    static let timeout: TimeInterval = 15

    /// The Codex binary to start: the one inside the Codex desktop app (it does
    /// not need Node or the user's PATH), else a command-line install.
    static func codexExecutable() -> URL? {
        let fm = FileManager.default
        var candidates: [String] = []
        for bundleID in ["com.openai.codex", "com.openai.chat"] {
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                candidates.append(app.appendingPathComponent("Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex").path)
                candidates.append(app.appendingPathComponent("Contents/Resources/codex-cli/bin/codex").path)
                candidates.append(app.appendingPathComponent("Contents/Resources/codex").path)
            }
        }
        let home = fm.homeDirectoryForCurrentUser.path
        candidates += [
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            "\(home)/.npm-global/bin/codex",
            "\(home)/.local/bin/codex",
        ]
        return candidates.first { fm.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    /// Starts `codex app-server`, asks for the rate limits and quits it.
    static func read() async -> Result<CodexQuotaSnapshot, Failure> {
        // The same Codex as `CodexQuotaLogReader.sessionsRoot`.
        let home = await Task.detached { ClaudeCodeLookup.shellCodexHome }.value
        switch await call(method: "account/rateLimits/read", home: home) {
        case let .success(line): return parseResponse(line) ?? .failure(.badResponse)
        case let .failure(failure): return .failure(failure)
        }
    }

    /// Starts `codex app-server`, sends one request (id 2) and quits it.
    /// Returns the raw answer line, or the error the server gave. Waits
    /// without holding a thread: the answer, the end of the output or the
    /// timeout resumes it. `home`: the `CODEX_HOME` to use (nil: kxisland's own).
    static func call(method: String, paramsJSON: String? = nil, home: URL? = nil) async -> Result<Data, Failure> {
        guard let executable = codexExecutable() else { return .failure(.codexNotFound) }
        return await withCheckedContinuation { continuation in
            start(executable, method: method, paramsJSON: paramsJSON, home: home) { continuation.resume(returning: $0) }
        }
    }

    /// One app-server run: its output buffer and whether it has been answered.
    private final class Exchange: @unchecked Sendable {
        let lock = NSLock()
        var buffer = Data()
        var isFinished = false
    }

    /// Calls `completion` exactly once.
    private static func start(
        _ executable: URL,
        method: String,
        paramsJSON: String?,
        home codexHome: URL?,
        completion: @escaping @Sendable (Result<Data, Failure>) -> Void
    ) {
        let process = Process()
        process.executableURL = executable
        process.arguments = ["app-server"]
        var environment = ProcessInfo.processInfo.environment
        // A command-line install may be a Node script: let it find `node`.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extra = ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.npm-global/bin"]
        environment["PATH"] = (extra + [environment["PATH"] ?? "/usr/bin:/bin"]).joined(separator: ":")
        if let codexHome { environment["CODEX_HOME"] = codexHome.path }
        process.environment = environment
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let writer = input.fileHandleForWriting
        // If Codex exits before reading its input, a write would raise SIGPIPE
        // and end kxisland: make it fail with EPIPE instead.
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)

        let exchange = Exchange()
        let finish: @Sendable (Result<Data, Failure>) -> Void = { result in
            exchange.lock.lock()
            let first = !exchange.isFinished
            exchange.isFinished = true
            exchange.lock.unlock()
            guard first else { return }
            output.fileHandleForReading.readabilityHandler = nil
            completion(result)
            // Closing stdin ends the app-server; terminate it if it does not.
            DispatchQueue.global(qos: .utility).async {
                try? writer.close()
                let deadline = Date().addingTimeInterval(1)
                while process.isRunning, Date() < deadline { usleep(20_000) }
                if process.isRunning { process.terminate() }
            }
        }

        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                finish(.failure(.badResponse))
                return
            }
            var answer: Result<Data, Failure>?
            exchange.lock.lock()
            exchange.buffer.append(data)
            while answer == nil, let newline = exchange.buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = exchange.buffer[exchange.buffer.startIndex..<newline]
                exchange.buffer.removeSubrange(exchange.buffer.startIndex...newline)
                if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                   (object["id"] as? NSNumber)?.intValue == 2 {
                    if let error = object["error"] as? [String: Any] {
                        answer = .failure(.serverError(error["message"] as? String ?? "error"))
                    } else {
                        answer = .success(Data(line))
                    }
                }
            }
            exchange.lock.unlock()
            if let answer { finish(answer) }
        }

        do {
            try process.run()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            completion(.failure(.launchFailed))
            return
        }
        let requests = [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"kxisland","version":"1"}}}"#,
            #"{"jsonrpc":"2.0","method":"initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"\#(method)""# + (paramsJSON.map { ",\"params\":\($0)" } ?? "") + "}",
        ]
        try? writer.write(contentsOf: Data((requests.joined(separator: "\n") + "\n").utf8))
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
            finish(.failure(.timedOut))
        }
    }

    /// The answer to request 2, or nil for any other line.
    static func parseResponse(_ line: Data) -> Result<CodexQuotaSnapshot, Failure>? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              (object["id"] as? NSNumber)?.intValue == 2 else { return nil }
        if let error = object["error"] as? [String: Any] {
            return .failure(.serverError(error["message"] as? String ?? "error"))
        }
        guard let result = object["result"] as? [String: Any],
              let limits = result["rateLimits"] as? [String: Any] else { return .failure(.badResponse) }
        let snapshot = CodexQuotaSnapshot(
            primary: CodexQuotaLogReader.window(limits["primary"], usedKey: "usedPercent", minutesKey: "windowDurationMins", resetKey: "resetsAt"),
            secondary: CodexQuotaLogReader.window(limits["secondary"], usedKey: "usedPercent", minutesKey: "windowDurationMins", resetKey: "resetsAt"),
            planType: limits["planType"] as? String,
            cachedAt: Date()
        )
        return snapshot.isEmpty ? .failure(.badResponse) : .success(snapshot)
    }
}

// MARK: - Hook trust

/// Codex runs a hook from hooks.json only after it is trusted (Codex asks
/// when it starts, and the Codex app lists them under Settings > Hooks).
/// `hooks/list` says which of kxisland's hooks are not trusted yet;
/// `trustPending` trusts them the way the Codex app does (`config/batchWrite`
/// of `hooks.state."<key>".trusted_hash` = the hook's current hash). Only
/// hooks from the user's hooks.json whose command is exactly the one
/// kxisland's installer writes (`command`, the quoted path of the managed
/// hooks helper) are ever trusted; other hooks are left alone, including
/// other copies of OpenIslandHooks.
enum CodexHookTrustCheck {
    struct Result: Equatable, Sendable {
        var managed: Int
        var untrusted: Int
    }

    struct PendingHook: Equatable, Sendable {
        let key: String
        let hash: String
    }

    enum TrustOutcome: Equatable, Sendable {
        case nothingToTrust
        case trusted(Int)
        /// Another config layer (admin / MDM) decides hook trust.
        case overridden
        case failed(String)
    }

    /// `hooks/list` parameters. Encoded with JSONSerialization so a home path
    /// with `"` or `\` still makes valid JSON.
    static func listParams(home: String) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: ["cwds": [home]], options: [.withoutEscapingSlashes]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func listHooks(home: URL?) async -> [[String: Any]]? {
        guard let params = listParams(home: FileManager.default.homeDirectoryForCurrentUser.path) else { return nil }
        guard case let .success(line) = await CodexQuotaProbe.call(method: "hooks/list", paramsJSON: params, home: home),
              let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let result = object["result"] as? [String: Any],
              let entries = result["data"] as? [[String: Any]] else { return nil }
        return entries.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }
    }

    /// kxisland's hooks that are new or changed since they were trusted.
    /// `command` is the exact command kxisland's installer writes.
    static func pending(in hooks: [[String: Any]], command: String) -> [PendingHook] {
        hooks.compactMap { hook in
            guard hook["command"] as? String == command,
                  hook["source"] as? String == "user",
                  hook["isManaged"] as? Bool != true,
                  let status = hook["trustStatus"] as? String, status == "untrusted" || status == "modified",
                  let key = hook["key"] as? String, !key.isEmpty,
                  let hash = hook["currentHash"] as? String, !hash.isEmpty else { return nil }
            return PendingHook(key: key, hash: hash)
        }
    }

    /// `config/batchWrite` parameters, as the Codex app sends them.
    static func trustParams(_ hooks: [PendingHook]) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        var edits: [[String: Any]] = []
        for hook in hooks {
            guard let quoted = (try? encoder.encode(hook.key)).flatMap({ String(data: $0, encoding: .utf8) }) else { return nil }
            edits.append(["keyPath": "hooks.state.\(quoted).trusted_hash", "value": hook.hash, "mergeStrategy": "upsert"])
        }
        let params: [String: Any] = ["edits": edits, "filePath": NSNull(), "expectedVersion": NSNull(), "reloadUserConfig": true]
        guard let data = try? JSONSerialization.data(withJSONObject: params, options: [.withoutEscapingSlashes]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Trusts kxisland's untrusted hooks in Codex (`home`: see `CodexQuotaProbe.call`).
    static func trustPending(command: String, home: URL?) async -> TrustOutcome {
        guard let hooks = await listHooks(home: home) else { return .failed("hooks/list") }
        let pending = pending(in: hooks, command: command)
        guard !pending.isEmpty else { return .nothingToTrust }
        guard let params = trustParams(pending) else { return .failed("encode") }
        switch await CodexQuotaProbe.call(method: "config/batchWrite", paramsJSON: params, home: home) {
        case let .success(line):
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let result = object["result"] as? [String: Any],
                  let status = result["status"] as? String else { return .failed("bad response") }
            return status == "ok" ? .trusted(pending.count) : .overridden
        case let .failure(failure):
            return .failed(String(describing: failure))
        }
    }

    static func check(command: String, home: URL?) async -> Result? {
        guard let hooks = await listHooks(home: home) else { return nil }
        var managed = 0
        var untrusted = 0
        for hook in hooks where hook["command"] as? String == command {
            managed += 1
            if hook["trustStatus"] as? String != "trusted" { untrusted += 1 }
        }
        return Result(managed: managed, untrusted: untrusted)
    }
}
