//
//  ClaudeCostScanner.swift
//  boringNotch
//
//  kxisland: reads token usage from Claude Code's session logs
//  (~/.claude/projects/**/*.jsonl, Claude desktop app's Code tab included) and
//  sums an estimated API cost per day. Files are read incrementally: only new
//  bytes of a file that grew are parsed; the parsed rows are cached at
//  ~/Library/Caches/kxisland/cost-usage/claude-v1.json.
//
//  The line filter, the "incomplete" rule and de-duplication follow CodexBar
//  by Peter Steinberger (MIT), see CREDITS.md.
//

import Foundation

/// One assistant reply's usage, as stored in the scan cache. No cost: that is
/// worked out when summing, with the prices of the moment.
struct ClaudeCostRow: Codable, Equatable, Sendable {
    /// Unix seconds.
    var ts: Double
    var model: String
    var msg: String?
    var req: String?
    var sess: String?
    var side: Bool
    /// Read from a file under `subagents/`.
    var sub: Bool
    var input: Int
    var output: Int
    var cacheRead: Int
    var cacheCreate: Int
    var cacheCreate1h: Int
    /// A streaming start with no final usage yet: not priced, not counted.
    var inc: Bool

    var tokens: ClaudeCostTokens {
        ClaudeCostTokens(input: input, output: output, cacheRead: cacheRead,
                         cacheCreation: cacheCreate, cacheCreation1h: cacheCreate1h)
    }

    /// `message.id + requestId`, else `sessionId + message.id`, else none.
    var dedupKey: String? {
        guard let msg, !msg.isEmpty else { return nil }
        if let req, !req.isEmpty { return "r\u{1F}\(msg)\u{1F}\(req)" }
        if let sess, !sess.isEmpty { return "s\u{1F}\(sess)\u{1F}\(msg)" }
        return nil
    }
}

struct ClaudeCostDay: Equatable, Sendable {
    /// Local midnight.
    var day: Date
    var cost: Double
    var tokens: Int
}

struct ClaudeCostTotal: Equatable, Sendable {
    var cost: Double = 0
    var tokens: Int = 0

    mutating func add(cost: Double?, tokens: Int) {
        self.cost += cost ?? 0
        self.tokens += tokens
    }
}

struct ClaudeCostSummary: Sendable {
    var today = ClaudeCostTotal()
    /// Nil without the 7-day window's reset time.
    var weekWindow: ClaudeCostTotal?
    var last30Days = ClaudeCostTotal()
    /// 30 local days, oldest first; the last one is today.
    var daily: [ClaudeCostDay] = []
    /// Some rows in the last 30 days have a model with no known price.
    var hasUnpriced = false
    /// No log folder exists, or the folders hold no usage rows at all.
    var hasNoLogs = false
    var scannedAt = Date()

    /// Equal when everything shown is equal (`scannedAt` aside).
    func sameContent(as other: Self) -> Bool {
        today == other.today && weekWindow == other.weekWindow && last30Days == other.last30Days
            && daily == other.daily && hasUnpriced == other.hasUnpriced && hasNoLogs == other.hasNoLogs
    }
}

/// Holds the scan cache in memory between scans. Not thread-safe on its own:
/// `ClaudeCostModel` runs one scan at a time.
final class ClaudeCostScanner: @unchecked Sendable {
    struct FileEntry: Codable {
        var inode: UInt64
        var mtime: Double
        var size: Int64
        var parsedBytes: Int64
        var rows: [ClaudeCostRow]
    }

    private struct CacheFile: Codable {
        var version: Int
        var files: [String: FileEntry]
    }

    struct ScanStats: Sendable {
        var files = 0
        var changedFiles = 0
        var newBytes: Int64 = 0
        var rows = 0
        var milliseconds = 0
        var rootsFound = 0
    }

    static let cacheVersion = 1
    /// Rows older than this are dropped from the cache.
    static let keepDays = 31

    let roots: [URL]
    let cacheURL: URL
    private var cache: CacheFile?
    /// De-duplicated rows of every file, from the last scan.
    private(set) var rows: [ClaudeCostRow] = []

    init(roots: [URL], cacheURL: URL) {
        self.roots = roots
        self.cacheURL = cacheURL
    }

    static var defaultRoots: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appendingPathComponent(".claude/projects", isDirectory: true),
            home.appendingPathComponent(".config/claude/projects", isDirectory: true),
        ]
    }

    static var defaultCacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("kxisland/cost-usage/claude-v1.json")
    }

    // MARK: Scan

    func scan(now: Date = Date()) -> ScanStats {
        let started = DispatchTime.now()
        var stats = ScanStats()
        if cache == nil { cache = loadCache() }
        var files = cache?.files ?? [:]
        let cutoff = now.addingTimeInterval(-Double(Self.keepDays) * 86_400).timeIntervalSince1970

        var seen = Set<String>()
        for root in roots {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else { continue }
            stats.rootsFound += 1
            for url in Self.jsonlFiles(in: root) {
                let path = url.path
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                      let size = (attributes[.size] as? NSNumber)?.int64Value else { continue }
                seen.insert(path)
                stats.files += 1
                let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
                let mtime = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                let existing = files[path]

                if let existing, existing.inode == inode, existing.size == size, existing.mtime == mtime {
                    // Unchanged; drop rows that aged out.
                    if existing.rows.contains(where: { $0.ts < cutoff }) {
                        var pruned = existing
                        pruned.rows.removeAll { $0.ts < cutoff }
                        files[path] = pruned
                    }
                    continue
                }

                var start: Int64 = 0
                var keptRows: [ClaudeCostRow] = []
                if let existing, existing.inode == inode, size >= existing.parsedBytes, size >= existing.size {
                    // Same file, grown (or touched): read only what follows the last full line.
                    start = existing.parsedBytes
                    keptRows = existing.rows.filter { $0.ts >= cutoff }
                }
                let isSubagent = path.contains("/subagents/")
                let parsed = autoreleasepool {
                    Self.parseFile(url, from: start, isSubagent: isSubagent, cutoff: cutoff)
                }
                stats.changedFiles += 1
                stats.newBytes += parsed.parsedBytes - start
                files[path] = FileEntry(
                    inode: inode, mtime: mtime, size: size,
                    parsedBytes: parsed.parsedBytes,
                    rows: Self.merge(existing: keptRows, delta: parsed.rows)
                )
            }
        }
        // Files that are gone.
        for path in files.keys where !seen.contains(path) {
            files.removeValue(forKey: path)
        }

        let newCache = CacheFile(version: Self.cacheVersion, files: files)
        if stats.changedFiles > 0 || newCache.files.count != cache?.files.count {
            saveCache(newCache)
        }
        cache = newCache
        rows = Self.reconcile(files)
        stats.rows = rows.count
        stats.milliseconds = Int((DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000)
        return stats
    }

    private static func jsonlFiles(in root: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var result: [URL] = []
        for case let url as URL in enumerator where url.pathExtension == "jsonl" {
            result.append(url)
        }
        return result.sorted { $0.path < $1.path }
    }

    // MARK: Cache file

    private func loadCache() -> CacheFile? {
        guard let data = try? Data(contentsOf: cacheURL),
              let file = try? JSONDecoder().decode(CacheFile.self, from: data),
              file.version == Self.cacheVersion else { return nil }
        return file
    }

    private func saveCache(_ file: CacheFile) {
        guard let data = try? JSONEncoder().encode(file) else { return }
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: cacheURL, options: .atomic)
    }

    // MARK: Parsing

    private static let assistantMarker = Array(#""type":"assistant""#.utf8)
    private static let usageMarker = Array(#""usage""#.utf8)
    private static let chunkSize = 4 << 20

    /// Parses complete lines from `offset` on. A last line without a newline
    /// is left for the next scan: `parsedBytes` stops after the last `\n`.
    /// Lines have no length limit (long tool output puts `usage` at the end).
    static func parseFile(_ url: URL, from offset: Int64, isSubagent: Bool, cutoff: Double)
        -> (rows: [ClaudeCostRow], parsedBytes: Int64)
    {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return ([], offset) }
        defer { try? handle.close() }
        do { try handle.seek(toOffset: UInt64(offset)) } catch { return ([], offset) }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plainFormatter = ISO8601DateFormatter()
        plainFormatter.formatOptions = [.withInternetDateTime]

        var keyed: [String: ClaudeCostRow] = [:]
        var keyOrder: [String] = []
        var unkeyed: [ClaudeCostRow] = []
        var pending = Data()
        var parsedBytes = offset

        /// `line` already passed the byte filter.
        func handleLine(_ line: Data) {
            autoreleasepool {
                guard let row = parseLine(line, isSubagent: isSubagent, formatter: formatter,
                                          plainFormatter: plainFormatter),
                      row.ts >= cutoff else { return }
                if let key = row.dedupKey {
                    if let existing = keyed[key] {
                        if shouldReplace(existing, with: row) { keyed[key] = row }
                    } else {
                        keyed[key] = row
                        keyOrder.append(key)
                    }
                } else {
                    unkeyed.append(row)
                }
            }
        }

        while true {
            let chunk: Data? = autoreleasepool {
                guard let read = try? handle.read(upToCount: chunkSize), !read.isEmpty else { return nil }
                return read
            }
            guard let chunk else { break }
            // Only the new chunk can hold the next newline: search from there.
            let searchFrom = pending.count
            pending.append(chunk)
            // Complete lines that pass the byte filter: "type":"assistant" and "usage".
            var lines: [Range<Int>] = []
            var lineStart = 0
            pending.withUnsafeBytes { buffer in
                guard let base = buffer.baseAddress else { return }
                var position = searchFrom
                while position < buffer.count,
                      let found = memchr(base + position, 0x0A, buffer.count - position) {
                    let newline = base.distance(to: UnsafeRawPointer(found))
                    let length = newline - lineStart
                    if length > 0,
                       contains(base + lineStart, length, assistantMarker),
                       contains(base + lineStart, length, usageMarker) {
                        lines.append(lineStart..<newline)
                    }
                    lineStart = newline + 1
                    position = newline + 1
                }
            }
            parsedBytes += Int64(lineStart)
            for range in lines {
                handleLine(pending.subdata(in: range))
            }
            if lineStart > 0 {
                pending = pending.subdata(in: lineStart..<pending.count)
            }
        }
        return (keyOrder.compactMap { keyed[$0] } + unkeyed, parsedBytes)
    }

    private static func contains(_ bytes: UnsafeRawPointer, _ count: Int, _ needle: [UInt8]) -> Bool {
        needle.withUnsafeBytes { pattern in
            memmem(bytes, count, pattern.baseAddress, pattern.count) != nil
        }
    }

    private static func parseLine(_ line: Data, isSubagent: Bool, formatter: ISO8601DateFormatter,
                                  plainFormatter: ISO8601DateFormatter) -> ClaudeCostRow? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "assistant",
              let message = object["message"] as? [String: Any],
              let model = message["model"] as? String,
              let usage = message["usage"] as? [String: Any],
              let timestamp = object["timestamp"] as? String,
              let date = formatter.date(from: timestamp) ?? plainFormatter.date(from: timestamp)
        else { return nil }

        func int(_ value: Any?) -> Int { max(0, (value as? NSNumber)?.intValue ?? 0) }
        let input = int(usage["input_tokens"])
        let cacheCreate = int(usage["cache_creation_input_tokens"])
        let cacheRead = int(usage["cache_read_input_tokens"])
        let output = int(usage["output_tokens"])
        guard input > 0 || cacheCreate > 0 || cacheRead > 0 || output > 0 else { return nil }
        let oneHour = min(cacheCreate, int((usage["cache_creation"] as? [String: Any])?["ephemeral_1h_input_tokens"]))
        // A missing stop_reason alone does not make a row incomplete.
        let isIncomplete = message["stop_reason"] is NSNull && input > 0 && output == 0
            && usage["cache_read_input_tokens"] == nil && usage["cache_creation_input_tokens"] == nil

        return ClaudeCostRow(
            ts: date.timeIntervalSince1970,
            model: model,
            msg: message["id"] as? String,
            req: object["requestId"] as? String,
            sess: object["sessionId"] as? String ?? object["session_id"] as? String,
            side: (object["isSidechain"] as? NSNumber)?.boolValue ?? false,
            sub: isSubagent,
            input: input, output: output, cacheRead: cacheRead,
            cacheCreate: cacheCreate, cacheCreate1h: oneHour,
            inc: isIncomplete
        )
    }

    // MARK: De-duplication

    /// Within one file the last row of a key wins, but an incomplete row never
    /// replaces a complete one.
    private static func shouldReplace(_ existing: ClaudeCostRow, with row: ClaudeCostRow) -> Bool {
        !row.inc || existing.inc
    }

    /// Adds rows parsed from a file's new bytes to its earlier rows.
    private static func merge(existing: [ClaudeCostRow], delta: [ClaudeCostRow]) -> [ClaudeCostRow] {
        guard !existing.isEmpty else { return delta }
        var keyed: [String: Int] = [:]
        var result = existing
        for (index, row) in result.enumerated() {
            if let key = row.dedupKey { keyed[key] = index }
        }
        for row in delta {
            if let key = row.dedupKey, let index = keyed[key] {
                if shouldReplace(result[index], with: row) { result[index] = row }
            } else {
                if let key = row.dedupKey { keyed[key] = result.count }
                result.append(row)
            }
        }
        return result
    }

    /// Across files (a subagent file and its parent session can hold the same
    /// reply) one row per key: complete over incomplete, then not sidechain,
    /// then the main session file, then the first path.
    private static func reconcile(_ files: [String: FileEntry]) -> [ClaudeCostRow] {
        var winners: [String: ClaudeCostRow] = [:]
        var unkeyed: [ClaudeCostRow] = []
        for path in files.keys.sorted() {
            for row in files[path]?.rows ?? [] {
                guard let key = row.dedupKey else {
                    unkeyed.append(row)
                    continue
                }
                if let existing = winners[key] {
                    if wins(row, over: existing) { winners[key] = row }
                } else {
                    winners[key] = row
                }
            }
        }
        return Array(winners.values) + unkeyed
    }

    private static func wins(_ candidate: ClaudeCostRow, over existing: ClaudeCostRow) -> Bool {
        if candidate.inc != existing.inc { return !candidate.inc }
        if candidate.side != existing.side { return existing.side }
        if candidate.sub != existing.sub { return existing.sub }
        return false
    }

    // MARK: Summary

    /// Sums `rows` with the current prices. `weekResetsAt` is the 7-day
    /// window's reset time; the window is the 7 days before it. A reset time
    /// that has already passed (old quota data) gives no week window: the
    /// current window is unknown, and counting from the old one would add up
    /// more than a week.
    static func summarize(_ rows: [ClaudeCostRow], weekResetsAt: Date?, hasNoLogs: Bool,
                          now: Date = Date(), calendar: Calendar = .current) -> ClaudeCostSummary {
        let today = calendar.startOfDay(for: now)
        let days = (0..<30).compactMap { calendar.date(byAdding: .day, value: $0 - 29, to: today) }
        let firstDay = days.first ?? today
        let weekStart = weekResetsAt.flatMap { $0 > now ? $0.addingTimeInterval(-7 * 86_400) : nil }

        var summary = ClaudeCostSummary()
        summary.hasNoLogs = hasNoLogs
        summary.scannedAt = now
        summary.weekWindow = weekStart == nil ? nil : ClaudeCostTotal()
        var dayTotals = Array(repeating: ClaudeCostTotal(), count: days.count)
        var rateMemo: [String: ClaudeModelRates?] = [:]

        for row in rows where !row.inc {
            let date = Date(timeIntervalSince1970: row.ts)
            guard date >= firstDay, date <= now.addingTimeInterval(60) else { continue }
            let rates: ClaudeModelRates?
            if let memo = rateMemo[row.model] {
                rates = memo
            } else {
                rates = ClaudeModelPricing.rates(for: row.model)?.rates
                rateMemo[row.model] = rates
            }
            let tokens = row.tokens
            let cost = rates.map { ClaudeModelPricing.cost(tokens: tokens, rates: $0) }
            if cost == nil { summary.hasUnpriced = true }

            summary.last30Days.add(cost: cost, tokens: tokens.total)
            if date >= today { summary.today.add(cost: cost, tokens: tokens.total) }
            if let weekStart, date >= weekStart { summary.weekWindow?.add(cost: cost, tokens: tokens.total) }
            let dayIndex = calendar.dateComponents([.day], from: firstDay, to: calendar.startOfDay(for: date)).day ?? -1
            if dayTotals.indices.contains(dayIndex) { dayTotals[dayIndex].add(cost: cost, tokens: tokens.total) }
        }
        summary.daily = zip(days, dayTotals).map { ClaudeCostDay(day: $0, cost: $1.cost, tokens: $1.tokens) }
        return summary
    }
}
