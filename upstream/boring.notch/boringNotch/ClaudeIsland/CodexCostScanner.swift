//
//  CodexCostScanner.swift
//  boringNotch
//
//  kxisland: reads token usage from Codex session logs
//  (~/.codex/sessions/**/rollout-*.jsonl[.zst], archived_sessions included)
//  and sums an estimated API cost per day. Newer logs write one
//  `token_usage_record` per response; older logs only have `token_count`
//  events, whose `last_token_usage` is the increment. Cached input sits
//  inside input, so it is not added twice. Files that have not changed are
//  not read again; the parsed rows are cached at
//  ~/Library/Caches/kxisland/cost-usage/codex-v1.json.
//

import Foundation

/// One Codex response's usage, as stored in the scan cache. No cost: that is
/// worked out when summing, with the prices of the moment.
struct CodexCostRow: Codable, Equatable, Sendable {
    /// Unix seconds.
    var ts: Double
    var model: String
    var response: String?
    var sess: String?
    /// Includes `cached`.
    var input: Int
    var cached: Int
    var cacheWrite: Int
    var output: Int

    var tokens: CodexCostTokens {
        CodexCostTokens(input: input, cached: cached, cacheWrite: cacheWrite, output: output)
    }

    var dedupKey: String? {
        if let response, !response.isEmpty { return "r\u{1F}\(response)" }
        if let sess, !sess.isEmpty {
            return "s\u{1F}\(sess)\u{1F}\(Int(ts * 1000))\u{1F}\(input)\u{1F}\(cached)\u{1F}\(output)"
        }
        return nil
    }
}

/// Holds the scan cache in memory between scans. Not thread-safe on its own:
/// `ClaudeCostModel` runs one scan at a time.
final class CodexCostScanner: @unchecked Sendable {
    struct FileEntry: Codable {
        var inode: UInt64
        var mtime: Double
        var size: Int64
        var parsedBytes: Int64
        var rows: [CodexCostRow]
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

    /// 2: archives of any size, copies in forked sessions and repeated events left out.
    /// 3: the copies in a forked session are told by their turn.
    static let cacheVersion = 3
    /// Rows older than this are dropped from the cache.
    static let keepDays = 31

    let roots: [URL]
    let cacheURL: URL
    private var cache: CacheFile?
    /// De-duplicated rows of every file, from the last scan.
    private(set) var rows: [CodexCostRow] = []

    init(roots: [URL], cacheURL: URL) {
        self.roots = roots
        self.cacheURL = cacheURL
    }

    static var defaultHome: URL {
        if let custom = ProcessInfo.processInfo.environment["CODEX_HOME"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
    }

    static var defaultRoots: [URL] {
        let home = defaultHome
        return [
            home.appendingPathComponent("sessions", isDirectory: true),
            home.appendingPathComponent("archived_sessions", isDirectory: true),
        ]
    }

    static var defaultCacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("kxisland/cost-usage/codex-v1.json")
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
            for url in Self.logFiles(in: root) {
                let path = url.path
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                      let size = (attributes[.size] as? NSNumber)?.int64Value else { continue }
                seen.insert(path)
                stats.files += 1
                let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
                let mtime = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                let existing = files[path]

                if let existing, existing.inode == inode, existing.size == size, existing.mtime == mtime {
                    if existing.rows.contains(where: { $0.ts < cutoff }) {
                        var pruned = existing
                        pruned.rows.removeAll { $0.ts < cutoff }
                        files[path] = pruned
                    }
                    continue
                }

                // Whole-file parse: a later line needs the session id, the
                // current model, and whether the file already has records.
                // One that cannot be read is not remembered: the next scan tries again.
                guard let parsed = autoreleasepool(invoking: { Self.parseFile(url, cutoff: cutoff) }) else { continue }
                stats.changedFiles += 1
                stats.newBytes += size
                files[path] = FileEntry(
                    inode: inode, mtime: mtime, size: size,
                    parsedBytes: size,
                    rows: parsed
                )
            }
        }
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

    /// Plain `.jsonl` wins over a `.jsonl.zst` of the same stem.
    static func logFiles(in root: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var plain: [String: URL] = [:]
        var compressed: [String: URL] = [:]
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            if name.hasSuffix(".jsonl") {
                plain[url.deletingPathExtension().path] = url
            } else if name.hasSuffix(".jsonl.zst") {
                let stem = url.deletingPathExtension().deletingPathExtension().path
                compressed[stem] = url
            }
        }
        var result = Array(plain.values)
        for (stem, url) in compressed where plain[stem] == nil {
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

    private static let recordMarker = Array(#""token_usage_record""#.utf8)
    private static let tokenCountMarker = Array(#""token_count""#.utf8)
    private static let turnMarker = Array(#""turn_context""#.utf8)
    private static let metaMarker = Array(#""session_meta""#.utf8)
    /// A fork can start with a copy of its parent's events, stamped with the time of
    /// the fork. A copied turn began before the fork. Only for events of a turn whose
    /// id does not say when it began: copies are written at once, within this time.
    private static let forkCopy: TimeInterval = 2

    /// Every row of a log, or nil when the file cannot be read to its end.
    /// Archives are unpacked piece by piece, so their size does not matter.
    static func parseFile(_ url: URL, cutoff: Double) -> [CodexCostRow]? {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else { return nil }
        var log = LogLines()
        if url.pathExtension == "zst" {
            guard CodexZstd.decompress(data, each: { log.add($0) }) else { return nil }
        } else {
            data.withUnsafeBytes { log.add($0) }
        }
        log.finish()
        return parseLines(log.lines, cutoff: cutoff)
    }

    /// Cuts a log that comes in pieces into lines, and keeps those that matter here.
    private struct LogLines {
        private(set) var lines: [Data] = []
        /// The start of a line whose end has not come yet.
        private var pending = Data()

        mutating func add(_ piece: UnsafeRawBufferPointer) {
            guard let base = piece.baseAddress else { return }
            var start = 0
            while start < piece.count, let found = memchr(base + start, 0x0A, piece.count - start) {
                let end = base.distance(to: UnsafeRawPointer(found))
                if pending.isEmpty {
                    keep(UnsafeRawBufferPointer(start: base + start, count: end - start))
                } else {
                    pending.append(contentsOf: UnsafeRawBufferPointer(start: base + start, count: end - start))
                    finish()
                }
                start = end + 1
            }
            if start < piece.count { pending.append(contentsOf: UnsafeRawBufferPointer(start: base + start, count: piece.count - start)) }
        }

        /// What is left is the last line.
        mutating func finish() {
            let line = pending
            pending = Data()
            line.withUnsafeBytes { keep($0) }
        }

        private mutating func keep(_ line: UnsafeRawBufferPointer) {
            guard let base = line.baseAddress, line.count > 0, interesting(base, line.count) else { return }
            lines.append(Data(line))
        }
    }

    private static func interesting(_ bytes: UnsafeRawPointer, _ count: Int) -> Bool {
        contains(bytes, count, recordMarker) || contains(bytes, count, tokenCountMarker)
            || contains(bytes, count, turnMarker) || contains(bytes, count, metaMarker)
    }

    private static func contains(_ bytes: UnsafeRawPointer, _ count: Int, _ needle: [UInt8]) -> Bool {
        needle.withUnsafeBytes { pattern in
            memmem(bytes, count, pattern.baseAddress, pattern.count) != nil
        }
    }

    /// Per-response records from the first one on (each comes before the
    /// `token_count` of the same response), and the `last_token_usage` increments
    /// before it, or all of them in a log without records. Snapshots are never summed.
    static func parseLines(_ lines: [Data], cutoff: Double) -> [CodexCostRow] {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plainFormatter = ISO8601DateFormatter()
        plainFormatter.formatOptions = [.withInternetDateTime]

        var session: String?
        var model = ""
        var records: [String: CodexCostRow] = [:]
        var recordOrder: [String] = []
        var unkeyedRecords: [CodexCostRow] = []
        var increments: [CodexCostRow] = []
        var sawRecord = false
        var sawMeta = false
        var forkedAt: Double?
        var turnBeganAt: Double?
        var previousTotal: CodexCostTokens?

        for line in lines {
            autoreleasepool {
                guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
                let type = object["type"] as? String
                let payload = object["payload"] as? [String: Any] ?? [:]
                let date = (object["timestamp"] as? String).flatMap { formatter.date(from: $0) ?? plainFormatter.date(from: $0) }
                if type == "session_meta" {
                    session = (payload["session_id"] as? String) ?? (payload["id"] as? String) ?? session
                    // The first one is the file's own; the parent's may be among the copies.
                    // Its payload has the time of the fork, the line that of writing it.
                    if !sawMeta, payload["forked_from_id"] is String {
                        let created = (payload["timestamp"] as? String).flatMap { formatter.date(from: $0) ?? plainFormatter.date(from: $0) }
                        forkedAt = (created ?? date)?.timeIntervalSince1970
                    }
                    sawMeta = true
                    return
                }
                if type == "turn_context" {
                    turnBeganAt = (payload["turn_id"] as? String).flatMap(timeOfID)
                    if let next = (payload["model"] as? String) ?? (payload["model_name"] as? String), !next.isEmpty {
                        model = next
                    }
                    return
                }
                guard let ts = date?.timeIntervalSince1970 else { return }

                if type == "token_usage_record" {
                    sawRecord = true
                    guard ts >= cutoff, let usage = payload["usage"] as? [String: Any],
                          let tokens = tokens(from: usage) else { return }
                    let rowModel = (payload["model"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? model
                    let row = CodexCostRow(
                        ts: ts, model: rowModel,
                        response: payload["response_id"] as? String,
                        sess: (payload["session_id"] as? String) ?? session,
                        input: tokens.input, cached: tokens.cached,
                        cacheWrite: tokens.cacheWrite, output: tokens.output
                    )
                    if let key = row.response, !key.isEmpty {
                        if records[key] == nil { recordOrder.append(key) }
                        records[key] = row
                    } else {
                        unkeyedRecords.append(row)
                    }
                    return
                }

                guard !sawRecord, type == "event_msg", payload["type"] as? String == "token_count",
                      let info = payload["info"] as? [String: Any] else { return }
                let lastObject = info["last_token_usage"] as? [String: Any]
                let last = lastObject.flatMap(tokens(from:))
                let total = (info["total_token_usage"] as? [String: Any]).flatMap(tokens(from:))
                // The same event once more: the running total has not moved.
                if let total, total == previousTotal { return }
                let increment: CodexCostTokens?
                if lastObject != nil {
                    // A present but empty last usage is a reset marker, not a bill.
                    increment = last
                } else if let total, let previousTotal {
                    increment = delta(from: previousTotal, to: total)
                } else if let total, previousTotal == nil {
                    increment = total
                } else {
                    increment = nil
                }
                if let total { previousTotal = total }
                if let forkedAt, turnBeganAt.map({ $0 < forkedAt }) ?? (ts - forkedAt < Self.forkCopy) { return }
                guard ts >= cutoff, let increment,
                      increment.input > 0 || increment.output > 0 || increment.cacheWrite > 0 else { return }
                increments.append(CodexCostRow(
                    ts: ts, model: model, response: nil, sess: session,
                    input: increment.input, cached: increment.cached,
                    cacheWrite: increment.cacheWrite, output: increment.output
                ))
            }
        }
        return increments + recordOrder.compactMap { records[$0] } + unkeyedRecords
    }

    /// The time in a UUIDv7, in Unix seconds; nil for any other id.
    private static func timeOfID(_ id: String) -> Double? {
        guard let uuid = UUID(uuidString: id)?.uuid, uuid.6 >> 4 == 7 else { return nil }
        let milliseconds = [uuid.0, uuid.1, uuid.2, uuid.3, uuid.4, uuid.5].reduce(0) { $0 << 8 | Int($1) }
        return Double(milliseconds) / 1000
    }

    static func tokens(from usage: [String: Any]) -> CodexCostTokens? {
        func int(_ value: Any?) -> Int { max(0, (value as? NSNumber)?.intValue ?? 0) }
        let input = int(usage["input_tokens"])
        let cached = min(input, max(int(usage["cached_input_tokens"]), int(usage["cache_read_input_tokens"])))
        let cacheWrite = int(usage["cache_write_input_tokens"])
        let output = int(usage["output_tokens"])
        guard input > 0 || cached > 0 || cacheWrite > 0 || output > 0 else { return nil }
        return CodexCostTokens(input: input, cached: cached, cacheWrite: cacheWrite, output: output)
    }

    private static func delta(from previous: CodexCostTokens, to current: CodexCostTokens) -> CodexCostTokens? {
        let input = current.input - previous.input
        let cached = current.cached - previous.cached
        let cacheWrite = current.cacheWrite - previous.cacheWrite
        let output = current.output - previous.output
        guard input >= 0, cached >= 0, cacheWrite >= 0, output >= 0 else { return nil }
        guard input > 0 || output > 0 || cacheWrite > 0 else { return nil }
        return CodexCostTokens(input: input, cached: min(cached, input), cacheWrite: cacheWrite, output: output)
    }

    // MARK: De-duplication

    private static func merge(existing: [CodexCostRow], delta: [CodexCostRow]) -> [CodexCostRow] {
        guard !existing.isEmpty else { return delta }
        var keyed: [String: Int] = [:]
        var result = existing
        for (index, row) in result.enumerated() {
            if let key = row.dedupKey { keyed[key] = index }
        }
        for row in delta {
            if let key = row.dedupKey, let index = keyed[key] {
                result[index] = row
            } else {
                if let key = row.dedupKey { keyed[key] = result.count }
                result.append(row)
            }
        }
        return result
    }

    private static func reconcile(_ files: [String: FileEntry]) -> [CodexCostRow] {
        var winners: [String: CodexCostRow] = [:]
        var unkeyed: [CodexCostRow] = []
        for path in files.keys.sorted() {
            for row in files[path]?.rows ?? [] {
                guard let key = row.dedupKey else {
                    unkeyed.append(row)
                    continue
                }
                if winners[key] == nil { winners[key] = row }
            }
        }
        return Array(winners.values) + unkeyed
    }

    // MARK: Summary

    /// Without a weekly reset time that is still to come there is no week window,
    /// as for Claude: another seven days would pass for the plan's week.
    static func summarize(_ rows: [CodexCostRow], weekResetsAt: Date?, hasNoLogs: Bool,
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

        for row in rows {
            let date = Date(timeIntervalSince1970: row.ts)
            guard date >= firstDay, date <= now.addingTimeInterval(60) else { continue }
            let rates: ClaudeModelRates?
            if let memo = rateMemo[row.model] {
                rates = memo
            } else {
                rates = CodexModelPricing.rates(for: row.model)?.rates
                rateMemo[row.model] = rates
            }
            let tokens = row.tokens
            let cost = rates.map { CodexModelPricing.cost(tokens: tokens, rates: $0) }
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

extension ClaudeCostSummary {
    /// Adds two providers' estimates. The week window is kept only when both
    /// sides have one: half of a sum would pass for all of it.
    static func combined(_ a: ClaudeCostSummary, _ b: ClaudeCostSummary) -> ClaudeCostSummary {
        var summary = ClaudeCostSummary()
        summary.today = .init(cost: a.today.cost + b.today.cost, tokens: a.today.tokens + b.today.tokens)
        summary.last30Days = .init(cost: a.last30Days.cost + b.last30Days.cost, tokens: a.last30Days.tokens + b.last30Days.tokens)
        if let first = a.weekWindow, let second = b.weekWindow {
            summary.weekWindow = .init(cost: first.cost + second.cost, tokens: first.tokens + second.tokens)
        }
        summary.hasUnpriced = a.hasUnpriced || b.hasUnpriced
        summary.hasNoLogs = a.hasNoLogs && b.hasNoLogs
        summary.scannedAt = max(a.scannedAt, b.scannedAt)
        let days = a.daily.isEmpty ? b.daily : a.daily
        summary.daily = days.enumerated().map { index, day in
            let other = b.daily.indices.contains(index) ? b.daily[index] : ClaudeCostDay(day: day.day, cost: 0, tokens: 0)
            let left = a.daily.indices.contains(index) ? a.daily[index] : ClaudeCostDay(day: day.day, cost: 0, tokens: 0)
            return ClaudeCostDay(day: day.day, cost: left.cost + other.cost, tokens: left.tokens + other.tokens)
        }
        return summary
    }
}
