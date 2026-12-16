//
//  ClaudeQuotaHistory.swift
//  boringNotch
//
//  kxisland: a record of Claude's 5-hour and weekly windows, from the usage
//  percentages the account (or the status line, or Claude Code's /usage)
//  gives. Token counts and costs are not used: how caching counts against the
//  quota is not public, and usage on the web, phone and Cowork is not in the
//  local logs.
//
//  - One record per window, keyed by its reset time (reset times less than
//    30 minutes apart are the same window: sources round differently).
//  - A window's percentage only goes up: a smaller reading of the same window
//    keeps the earlier peak.
//  - 12 weekly records and 28 days of 5-hour records are kept.
//  - Saved to ~/Library/Application Support/boringNotch/quota-history-v1.json
//    only when something worth keeping changed (a new window, a higher peak,
//    the first used-up reading, the plan, or the last reading passing a whole
//    hour). A file that cannot be read is renamed to *.bad, never deleted.
//
//  Foundation only, so the algorithm tests can compile it on its own.
//

import Foundation

struct QuotaWindowRecord: Codable, Equatable, Sendable {
    /// End of the window.
    var resetsAt: Date
    /// 5 hours or 7 days; the window began at `resetsAt - length`.
    var length: TimeInterval
    /// Highest percentage read, 0–100.
    var peakUsed: Double
    /// First reading at 100% or more.
    var hitAt: Date?
    var firstSeen: Date
    var lastSeen: Date
    /// The plan when the window was first read ("pro" / "max" / "ultra", the
    /// raw name of another plan, or nil when unknown).
    var plan: String?

    var start: Date { resetsAt.addingTimeInterval(-length) }
    var isUsedUp: Bool { hitAt != nil }
}

struct ClaudeQuotaHistory: Codable, Equatable, Sendable {
    var version = 1
    var weeks: [QuotaWindowRecord] = []
    var fiveHours: [QuotaWindowRecord] = []

    static let weekLength: TimeInterval = 7 * 86_400
    static let fiveHourLength: TimeInterval = 5 * 3600
    /// Same as ClaudeQuotaForecast.sameWindowTolerance.
    static let sameWindowTolerance: TimeInterval = 30 * 60
    static let keptWeeks = 12
    static let keptFiveHourAge: TimeInterval = 28 * 86_400

    struct Reading: Equatable, Sendable {
        var usedPercentage: Double
        var resetsAt: Date?
    }

    /// Adds one read of both windows. Returns true when the file should be
    /// written (see the header); `lastSeen` changes within the hour only in memory.
    @discardableResult
    mutating func record(fiveHour: Reading?, sevenDay: Reading?, at time: Date, plan: String?) -> Bool {
        var changed = false
        if let fiveHour {
            changed = Self.record(fiveHour, length: Self.fiveHourLength, at: time, plan: plan, into: &fiveHours) || changed
        }
        if let sevenDay {
            changed = Self.record(sevenDay, length: Self.weekLength, at: time, plan: plan, into: &weeks) || changed
        }
        if prune(now: time) { changed = true }
        return changed
    }

    private static func record(_ reading: Reading, length: TimeInterval, at time: Date, plan: String?,
                               into records: inout [QuotaWindowRecord]) -> Bool {
        // No reset time: the window cannot be told apart from the next one.
        guard let resetsAt = reading.resetsAt, reading.usedPercentage.isFinite else { return false }
        // A reading taken after its window ended, or one whose window would
        // begin after the reading: not trustworthy.
        guard time <= resetsAt.addingTimeInterval(sameWindowTolerance),
              resetsAt.timeIntervalSince(time) <= length + sameWindowTolerance else { return false }
        let used = min(max(reading.usedPercentage, 0), 100)
        let isHit = reading.usedPercentage >= 100

        guard let index = records.firstIndex(where: { abs($0.resetsAt.timeIntervalSince(resetsAt)) <= sameWindowTolerance }) else {
            records.append(QuotaWindowRecord(
                resetsAt: resetsAt, length: length, peakUsed: used,
                hitAt: isHit ? time : nil, firstSeen: time, lastSeen: time, plan: plan
            ))
            records.sort { $0.resetsAt < $1.resetsAt }
            return true
        }

        var record = records[index]
        var changed = false
        if used > record.peakUsed {
            record.peakUsed = used
            changed = true
        }
        if isHit, record.hitAt == nil || time < record.hitAt! {
            record.hitAt = time
            changed = true
        }
        if time < record.firstSeen {
            record.firstSeen = time
            changed = true
        }
        if time > record.lastSeen {
            let hour: (Date) -> Int = { Int(floor($0.timeIntervalSince1970 / 3600)) }
            if hour(time) != hour(record.lastSeen) { changed = true }
            record.lastSeen = time
        }
        // The plan the window was first read with is kept; an unknown one is filled in.
        if record.plan == nil, let plan {
            record.plan = plan
            changed = true
        }
        if record != records[index] { records[index] = record }
        return changed
    }

    /// Drops old records. Returns true when any were dropped.
    @discardableResult
    mutating func prune(now: Date) -> Bool {
        let before = (weeks.count, fiveHours.count)
        weeks.sort { $0.resetsAt < $1.resetsAt }
        if weeks.count > Self.keptWeeks { weeks.removeFirst(weeks.count - Self.keptWeeks) }
        let oldest = now.addingTimeInterval(-Self.keptFiveHourAge)
        fiveHours.removeAll { $0.resetsAt < oldest }
        return before != (weeks.count, fiveHours.count)
    }
}

/// Reading and writing the history file.
enum ClaudeQuotaHistoryStore {
    static let fileName = "quota-history-v1.json"

    /// `~/Library/Application Support/boringNotch/quota-history-v1.json`.
    static var defaultURL: URL? {
        guard let support = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true) else { return nil }
        return support.appendingPathComponent("boringNotch", isDirectory: true)
            .appendingPathComponent(fileName, isDirectory: false)
    }

    enum LoadResult: Equatable {
        case loaded(ClaudeQuotaHistory)
        case missing
        /// The file could not be read; it was renamed to `renamedTo` (nil if that failed too).
        case damaged(renamedTo: URL?, reason: String)

        var history: ClaudeQuotaHistory {
            if case let .loaded(history) = self { return history }
            return ClaudeQuotaHistory()
        }
    }

    static func load(from url: URL, now: Date = Date()) -> LoadResult {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return .missing }
        do {
            let data = try Data(contentsOf: url)
            let history = try decoder.decode(ClaudeQuotaHistory.self, from: data)
            guard history.version == 1 else { throw HistoryError.unknownVersion(history.version) }
            return .loaded(history)
        } catch {
            let reason = String(describing: error)
            // Keep the damaged file for a look later: never delete it.
            let stamp = stampFormatter.string(from: now)
            let bad = url.deletingLastPathComponent()
                .appendingPathComponent("\(url.lastPathComponent).\(stamp).bad", isDirectory: false)
            do {
                try fm.moveItem(at: url, to: bad)
                return .damaged(renamedTo: bad, reason: reason)
            } catch {
                return .damaged(renamedTo: nil, reason: reason)
            }
        }
    }

    /// Atomic write; creates the folder if needed.
    static func save(_ history: ClaudeQuotaHistory, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try encoder.encode(history)
        try data.write(to: url, options: .atomic)
    }

    private enum HistoryError: Error {
        case unknownVersion(Int)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()
}
