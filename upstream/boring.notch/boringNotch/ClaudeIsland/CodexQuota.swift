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

    static var sessionsRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions", isDirectory: true)
    }

    /// The newest rate-limit record in Codex's session logs, or nil.
    static func load(root: URL = sessionsRoot) -> CodexQuotaSnapshot? {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }
        var files: [(url: URL, modified: Date)] = []
        for case let url as URL in enumerator
        where url.lastPathComponent.hasPrefix("rollout-") && url.pathExtension == "jsonl" {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            files.append((url, values?.contentModificationDate ?? .distantPast))
        }
        let newest = files.sorted { $0.modified > $1.modified }.prefix(maxFiles)
        return newest
            .compactMap { latestRecord(in: $0.url, modified: $0.modified) }
            .max { ($0.cachedAt ?? .distantPast) < ($1.cachedAt ?? .distantPast) }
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

    static func window(_ value: Any?, usedKey: String, minutesKey: String, resetKey: String) -> CodexQuotaWindow? {
        guard let object = value as? [String: Any],
              let used = number(object[usedKey]),
              let minutes = number(object[minutesKey]), minutes > 0 else { return nil }
        let reset = number(object[resetKey]).map { Date(timeIntervalSince1970: $0) }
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
        switch await call(method: "account/rateLimits/read") {
        case let .success(line): return parseResponse(line) ?? .failure(.badResponse)
        case let .failure(failure): return .failure(failure)
        }
    }

    /// Starts `codex app-server`, sends one request (id 2) and quits it.
    /// Returns the raw answer line, or the error the server gave.
    static func call(method: String, paramsJSON: String? = nil) async -> Result<Data, Failure> {
        guard let executable = codexExecutable() else { return .failure(.codexNotFound) }
        return await Task.detached(priority: .utility) { run(executable, method: method, paramsJSON: paramsJSON) }.value
    }

    private static func run(_ executable: URL, method: String, paramsJSON: String?) -> Result<Data, Failure> {
        let process = Process()
        process.executableURL = executable
        process.arguments = ["app-server"]
        var environment = ProcessInfo.processInfo.environment
        // A command-line install may be a Node script: let it find `node`.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extra = ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.npm-global/bin"]
        environment["PATH"] = (extra + [environment["PATH"] ?? "/usr/bin:/bin"]).joined(separator: ":")
        process.environment = environment
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        let lock = NSLock()
        var buffer = Data()
        var answer: Result<Data, Failure>?
        let done = DispatchSemaphore(value: 0)
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            lock.lock()
            defer { lock.unlock() }
            guard answer == nil else { return }
            if data.isEmpty {
                answer = .failure(.badResponse)
                done.signal()
                return
            }
            buffer.append(data)
            while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = buffer[buffer.startIndex..<newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                   (object["id"] as? NSNumber)?.intValue == 2 {
                    if let error = object["error"] as? [String: Any] {
                        answer = .failure(.serverError(error["message"] as? String ?? "error"))
                    } else {
                        answer = .success(Data(line))
                    }
                    done.signal()
                    return
                }
            }
        }

        do {
            try process.run()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            return .failure(.launchFailed)
        }
        let requests = [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"kxisland","version":"1"}}}"#,
            #"{"jsonrpc":"2.0","method":"initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"\#(method)""# + (paramsJSON.map { ",\"params\":\($0)" } ?? "") + "}",
        ]
        let writer = input.fileHandleForWriting
        try? writer.write(contentsOf: Data((requests.joined(separator: "\n") + "\n").utf8))

        let timedOut = done.wait(timeout: .now() + timeout) == .timedOut
        output.fileHandleForReading.readabilityHandler = nil
        // Closing stdin ends the app-server; terminate in case it does not.
        try? writer.close()
        if process.isRunning {
            let deadline = Date().addingTimeInterval(1)
            while process.isRunning, Date() < deadline { usleep(20_000) }
            if process.isRunning { process.terminate() }
        }
        lock.lock()
        defer { lock.unlock() }
        if timedOut, answer == nil { return .failure(.timedOut) }
        return answer ?? .failure(.badResponse)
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

/// Codex runs a hook from hooks.json only after the user trusts it (Codex
/// asks when it starts). `hooks/list` says which of kxisland's hooks are not
/// trusted yet.
enum CodexHookTrustCheck {
    struct Result: Equatable, Sendable {
        var managed: Int
        var untrusted: Int
    }

    static func check(managedCommandContains marker: String = "OpenIslandHooks") async -> Result? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let params = #"{"cwds":["\#(home)"]}"#
        guard case let .success(line) = await CodexQuotaProbe.call(method: "hooks/list", paramsJSON: params),
              let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let result = object["result"] as? [String: Any],
              let entries = result["data"] as? [[String: Any]] else { return nil }
        var managed = 0
        var untrusted = 0
        for entry in entries {
            for hook in entry["hooks"] as? [[String: Any]] ?? [] {
                guard (hook["command"] as? String)?.contains(marker) == true else { continue }
                managed += 1
                if hook["trustStatus"] as? String != "trusted" { untrusted += 1 }
            }
        }
        return Result(managed: managed, untrusted: untrusted)
    }
}
