//
//  FantasyRules.swift
//  boringNotch
//
//  kxisland: when the Fantasy page asks ESPN again. Foundation only (see
//  tools/dev/fantasy-tests).
//

import Foundation

enum FantasyRules {
    /// A start this close counts as started.
    static let lead: TimeInterval = 60
    /// From the planned start. A game takes about two and a half hours, more
    /// with overtime; the rest is for scores that are put right after the end.
    static let gameLength: TimeInterval = 3.5 * 3600
    /// How often ESPN adds up points during games has not been measured.
    static let gameInterval: TimeInterval = 60
    static let quietInterval: TimeInterval = 30 * 60
    /// The NBA schedule could not be read.
    static let blindInterval: TimeInterval = 5 * 60

    /// The user's leagues: a new season's shows up without a restart.
    static let listInterval: TimeInterval = 86400
    static let scheduleInterval: TimeInterval = 86400
    static let scheduleRetry: TimeInterval = 15 * 60

    static let firstRetry: TimeInterval = 30
    static let longestRetry: TimeInterval = 15 * 60
    static let refreshGap: TimeInterval = 5

    static func isGameOn(_ starts: [Date], now: Date) -> Bool {
        starts.contains { $0 <= now.addingTimeInterval(lead) && now < $0.addingTimeInterval(gameLength) }
    }

    /// How long an answer that came at `now` is good for. `starts` nil: unknown.
    static func delay(_ starts: [Date]?, now: Date) -> TimeInterval {
        guard let starts else { return blindInterval }
        if isGameOn(starts, now: now) { return gameInterval }
        let next = starts.filter { $0 > now }.min()
        return min(next?.timeIntervalSince(now) ?? quietInterval, quietInterval)
    }

    /// Failures in a row. Without a connection nothing is sent, so that does not add up.
    static func failures(_ count: Int, after error: FantasyError) -> Int { error == .offline ? 1 : count + 1 }

    /// 30 s, 1 min, 2 min … 15 min. Asking again does not change a refusal.
    static func retryDelay(failures: Int, error: FantasyError) -> TimeInterval {
        if error == .refused { return longestRetry }
        return min(firstRetry * pow(2, Double(max(1, min(failures, 10)) - 1)), longestRetry)
    }

    /// The refresh button does nothing when pressed twice.
    static func mayRefresh(last: Date?, now: Date) -> Bool { last.map { now.timeIntervalSince($0) >= refreshGap } ?? true }
}

/// One kind of request: how the last try went and when the next is due.
struct FantasyFeed: Equatable {
    private(set) var isAsking = false
    private(set) var answeredAt: Date?
    private(set) var error: FantasyError?
    private var failedAt = Date.distantPast
    private var failures = 0
    private var isForced = false

    mutating func ask() {
        isAsking = true
        isForced = false
    }

    mutating func answered(_ now: Date) {
        self = FantasyFeed()
        answeredAt = now
    }

    mutating func failed(_ error: FantasyError, _ now: Date) {
        isAsking = false
        self.error = error
        failedAt = now
        failures = FantasyRules.failures(failures, after: error)
    }

    /// The answer is no longer wanted.
    mutating func cancel() { isAsking = false }

    /// Due now, whatever happened before. A request under way is enough.
    mutating func force() { if !isAsking { isForced = true } }

    /// Nil while asking. `next`: when an answer of that time is out of date.
    func due(retryAtLeast: TimeInterval = 0, _ next: (Date) -> Date) -> Date? {
        if isAsking { return nil }
        if isForced { return .distantPast }
        if let error { return failedAt.addingTimeInterval(max(retryAtLeast, FantasyRules.retryDelay(failures: failures, error: error))) }
        return answeredAt.map(next) ?? .distantPast
    }
}
