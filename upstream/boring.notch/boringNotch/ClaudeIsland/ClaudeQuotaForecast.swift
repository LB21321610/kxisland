//
//  ClaudeQuotaForecast.swift
//  boringNotch
//
//  kxisland: when the 5-hour window runs out at the current pace (Claude and
//  Codex), shown in the Usage tab.
//
//  - Every read of a 5-hour window adds a sample (time, used %). Samples of
//    an earlier window (another reset time, or usage dropping) are dropped.
//  - Pace: the change over the last hour of samples, when they span at least
//    10 minutes. Without that (just launched, few reads), the average since
//    the window began (reset time minus 5 hours).
//  - No usage in the last hour of samples: no forecast (nothing is being used).
//    A run-out time at or after the reset time: "lasts until the reset".
//

import Foundation

struct ClaudeQuotaSample: Equatable {
    let time: Date
    let used: Double
    let resetsAt: Date?
}

enum ClaudeQuotaForecast: Equatable {
    /// Runs out at this time, before the window resets.
    case runsOut(Date)
    /// At this pace the window resets first.
    case lastsUntilReset

    static let windowLength: TimeInterval = 5 * 3600
    /// Samples this recent give the pace.
    static let lookback: TimeInterval = 60 * 60
    /// The samples (or the window so far) must span at least this long.
    static let minimumSpan: TimeInterval = 10 * 60
    /// Samples kept per window.
    static let maxSamples = 400

    /// Reset times closer than this are the same window (sources round differently).
    static let sameWindowTolerance: TimeInterval = 30 * 60
    /// A drop of more than this many points is a new window, whatever the reset time says.
    static let dropTolerance = 2.0

    /// Adds a sample, dropping samples of an earlier window and old ones.
    static func record(_ sample: ClaudeQuotaSample, into samples: inout [ClaudeQuotaSample]) {
        if let last = samples.last {
            if isNewWindow(last, sample) { samples.removeAll() }
            // Same reading again (the source was not rewritten): nothing new.
            else if last.time == sample.time && last.used == sample.used { return }
            // A source with an older time than the newest sample (sources
            // alternate): keep the order by time.
            else if sample.time < last.time {
                samples.removeAll { $0.time >= sample.time }
            }
        }
        samples.append(sample)
        let oldest = sample.time.addingTimeInterval(-windowLength)
        samples.removeAll { $0.time < oldest }
        if samples.count > maxSamples { samples.removeFirst(samples.count - maxSamples) }
    }

    private static func isNewWindow(_ old: ClaudeQuotaSample, _ new: ClaudeQuotaSample) -> Bool {
        if new.used < old.used - dropTolerance { return true }
        switch (old.resetsAt, new.resetsAt) {
        case let (a?, b?): return abs(a.timeIntervalSince(b)) > sameWindowTolerance
        default: return false
        }
    }

    /// The forecast for the newest sample, or nil (used up, no reset time
    /// and too few samples, or not used lately).
    static func forecast(samples: [ClaudeQuotaSample], now: Date) -> Self? {
        guard let latest = samples.last else { return nil }
        let remaining = 100 - latest.used
        guard remaining > 0 else { return nil }
        if let resetsAt = latest.resetsAt, resetsAt <= now { return nil }

        guard let rate = pace(samples: samples, latest: latest) else { return nil }
        guard rate > 0 else { return nil }
        let runOut = latest.time.addingTimeInterval(remaining / rate)
        if let resetsAt = latest.resetsAt, runOut >= resetsAt { return .lastsUntilReset }
        // Already past (the numbers are old): no forecast rather than a time gone by.
        guard runOut > now else { return nil }
        return .runsOut(runOut)
    }

    /// Percentage points per second, or nil when there is not enough to go on.
    static func pace(samples: [ClaudeQuotaSample], latest: ClaudeQuotaSample) -> Double? {
        let from = latest.time.addingTimeInterval(-lookback)
        if let first = samples.first(where: { $0.time >= from }),
           latest.time.timeIntervalSince(first.time) >= minimumSpan {
            return max(0, latest.used - first.used) / latest.time.timeIntervalSince(first.time)
        }
        // Few samples: the average since the window began.
        guard let resetsAt = latest.resetsAt else { return nil }
        let start = resetsAt.addingTimeInterval(-windowLength)
        let elapsed = latest.time.timeIntervalSince(start)
        guard elapsed >= minimumSpan else { return nil }
        return latest.used / elapsed
    }
}
