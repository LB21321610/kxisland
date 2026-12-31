//
//  ClaudeQuotaMerge.swift
//  boringNotch
//
//  kxisland: which of Claude's three usage sources is shown (the account, the
//  status line file, Claude Code's /usage panel). The newest one, but a
//  source's time alone does not say how new its numbers are:
//
//  - A window that has ended is older than the one after it.
//  - Usage only grows inside a window, so less of it is older.
//  - Usage can also really drop (a bigger plan, a reset by Anthropic). So a
//    source overrules higher numbers once its own are known to be a good deal
//    newer. What "known" takes differs, see `sources` and
//    ClaudeStatusLineReading.
//
//  No AppKit, so it compiles on its own for tests (tools/dev/quota-tests).
//

import Foundation
import OpenIslandCore

/// The status line file. Every Claude Code session writes its last known
/// numbers there on every redraw, an idle one its old ones too.
struct ClaudeStatusLineReading {
    /// The numbers that count, with the time they last changed.
    private(set) var current: ClaudeUsageSnapshot?
    /// Lower numbers written since: an idle session's, or usage really dropped.
    private var lower: (snapshot: ClaudeUsageSnapshot, since: Date)?

    /// Takes what the file holds now; its `cachedAt` is when it was written.
    /// Lower numbers count once only such were written for `ClaudeQuotaMerge.lead`.
    mutating func read(_ new: ClaudeUsageSnapshot?, now: Date) {
        guard let new, let current, let written = new.cachedAt else {
            self.current = new
            lower = nil
            return
        }
        if ClaudeQuotaMerge.isFromEndedWindow(new, comparedTo: current, now: now) { return }
        guard ClaudeQuotaMerge.isBehind(new, current, now: now) else {
            self.current = Self.keepingContentTime(new, previous: current)
            lower = nil
            return
        }
        let latest = Self.keepingContentTime(new, previous: lower?.snapshot)
        let since = lower?.since ?? written
        if written.timeIntervalSince(since) >= ClaudeQuotaMerge.lead {
            self.current = latest
            lower = nil
        } else {
            lower = (latest, since)
        }
    }

    /// The account, read since the higher numbers, shows the drop too: the
    /// lower ones count at once.
    mutating func confirmDrop(by account: ClaudeUsageSnapshot, now: Date) {
        guard let current, let lower, let read = account.cachedAt, read >= current.cachedAt ?? .distantPast,
              ClaudeQuotaMerge.isBehind(account, current, now: now),
              !ClaudeQuotaMerge.isBehind(lower.snapshot, account, now: now) else { return }
        self.current = lower.snapshot
        self.lower = nil
    }

    private static func keepingContentTime(_ new: ClaudeUsageSnapshot, previous: ClaudeUsageSnapshot?) -> ClaudeUsageSnapshot {
        guard let previous, new.fiveHour == previous.fiveHour, new.sevenDay == previous.sevenDay else { return new }
        return previous
    }
}

enum ClaudeQuotaMerge {
    /// Numbers this much newer than another source's win even when they show
    /// less usage for the same window.
    static let lead: TimeInterval = 10 * 60
    /// Same for the status line: other numbers in the file can be another idle
    /// session's, so it only overrules sources not read for this long.
    static let statusLineLead: TimeInterval = 60 * 60

    struct Source {
        let name: String
        let snapshot: ClaudeUsageSnapshot
        /// When the numbers were surely current.
        let knownAt: Date?
        var lead = ClaudeQuotaMerge.lead
    }

    /// `claudeCodeChangedAt`: see `changedAt`.
    static func sources(account: ClaudeUsageSnapshot?, statusLine: ClaudeUsageSnapshot?,
                        claudeCode: ClaudeUsageSnapshot?, claudeCodeChangedAt: Date?) -> [Source] {
        [
            account.map { Source(name: "account", snapshot: $0, knownAt: $0.cachedAt) },
            statusLine.map { Source(name: "status line", snapshot: $0, knownAt: $0.cachedAt, lead: statusLineLead) },
            claudeCode.map { Source(name: "Claude Code", snapshot: $0, knownAt: claudeCodeChangedAt) },
        ].compactMap { $0 }
    }

    /// When Claude Code's numbers last changed. It can show its last known ones
    /// again when it could not refresh them, so only a change proves them new.
    static func changedAt(_ new: ClaudeUsageSnapshot, previous: ClaudeUsageSnapshot?, changedAt: Date?) -> Date? {
        func same(_ x: ClaudeUsageWindow?, _ y: ClaudeUsageWindow?) -> Bool {
            guard let x, let y else { return x == nil && y == nil }
            guard x.usedPercentage == y.usedPercentage else { return false }
            guard let xr = x.resetsAt, let yr = y.resetsAt else { return x.resetsAt == y.resetsAt }
            return isSameWindow(xr, yr)
        }
        guard let previous, let changedAt, same(new.fiveHour, previous.fiveHour), same(new.sevenDay, previous.sevenDay) else {
            return new.cachedAt
        }
        return changedAt
    }

    /// `a` is older than `b`, whatever its time says: one of its windows has
    /// ended and `b` has a later one, or it shows less usage for the same window.
    static func isBehind(_ a: ClaudeUsageSnapshot, _ b: ClaudeUsageSnapshot, now: Date) -> Bool {
        if isFromEndedWindow(a, comparedTo: b, now: now) { return true }
        if isFromEndedWindow(b, comparedTo: a, now: now) { return false }
        return showsLess(a, b)
    }

    static func isFromEndedWindow(_ a: ClaudeUsageSnapshot, comparedTo b: ClaudeUsageSnapshot, now: Date) -> Bool {
        func ended(_ x: ClaudeUsageWindow?, _ y: ClaudeUsageWindow?) -> Bool {
            guard let reset = x?.resetsAt, reset <= now, let y else { return false }
            // No reset time (a window not used yet): later if read since.
            guard let later = y.resetsAt else { return b.cachedAt.map { $0 >= reset } ?? false }
            return later > reset && !isSameWindow(later, reset)
        }
        return ended(a.fiveHour, b.fiveHour) || ended(a.sevenDay, b.sevenDay)
    }

    private static func showsLess(_ a: ClaudeUsageSnapshot, _ b: ClaudeUsageSnapshot) -> Bool {
        func less(_ x: ClaudeUsageWindow?, _ y: ClaudeUsageWindow?) -> Bool {
            guard let x, let y, let xr = x.resetsAt, let yr = y.resetsAt, isSameWindow(xr, yr) else { return false }
            return x.usedPercentage < y.usedPercentage - 1
        }
        return less(a.fiveHour, b.fiveHour) || less(a.sevenDay, b.sevenDay)
    }

    /// Sources round reset times differently.
    private static func isSameWindow(_ a: Date, _ b: Date) -> Bool {
        abs(a.timeIntervalSince(b)) <= ClaudeQuotaForecast.sameWindowTolerance
    }

    /// `new` shows less usage than `old`, but is so much newer that usage dropped.
    static func overrules(_ new: Source, _ old: ClaudeUsageSnapshot, now: Date) -> Bool {
        guard !isFromEndedWindow(new.snapshot, comparedTo: old, now: now), showsLess(new.snapshot, old),
              let known = new.knownAt else { return false }
        return known.timeIntervalSince(old.cachedAt ?? .distantPast) > new.lead
    }

    /// The sources no other one overrules.
    static func standing(_ sources: [Source], now: Date) -> [Source] {
        sources.filter { old in !sources.contains { overrules($0, old.snapshot, now: now) } }
    }

    /// The status line is as far as every other source that stands.
    static func isStatusLineCurrent(in sources: [Source], now: Date) -> Bool {
        let all = standing(sources, now: now)
        guard let file = all.first(where: { $0.name == "status line" }) else { return false }
        return !all.contains { isBehind(file.snapshot, $0.snapshot, now: now) }
    }

    /// The source to show: the newest that is neither overruled nor behind another.
    static func newest(of sources: [Source], now: Date) -> Source? {
        let all = standing(sources, now: now)
        let current = all.filter { candidate in !all.contains { isBehind(candidate.snapshot, $0.snapshot, now: now) } }
        return (current.isEmpty ? all : current).max {
            ($0.snapshot.cachedAt ?? .distantPast) < ($1.snapshot.cachedAt ?? .distantPast)
        }
    }
}
