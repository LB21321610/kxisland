//
//  ClaudeQuotaForecast.swift
//  boringNotch
//
//  kxisland: when the 5-hour window runs out at the current pace (Claude and
//  Codex), shown in the Usage tab.
//
//  - Every read of a 5-hour window adds a sample (time, used %). Samples of
//    an earlier window (another reset time, or usage dropping) are dropped.
//  - Pace: the change over the last hour up to now (the newest sample from
//    before that hour, or the oldest one, to the newest), spread over the time
//    up to now: time since the last read counts as no usage, since sources
//    such as Codex's logs only change while the tool is used. Samples spanning
//    less than 10 minutes (just launched): the average since the window began
//    (reset time minus 5 hours). The run-out time is counted from now.
//  - No usage in the last hour: no forecast (nothing is being used).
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

    /// The forecast at `now`, or nil (used up, no reset time and too few
    /// samples, or not used lately).
    static func forecast(samples: [ClaudeQuotaSample], now: Date) -> Self? {
        guard let latest = samples.last else { return nil }
        let remaining = 100 - latest.used
        guard remaining > 0 else { return nil }
        if let resetsAt = latest.resetsAt, resetsAt <= now { return nil }

        guard let rate = pace(samples: samples, now: now), rate > 0 else { return nil }
        let runOut = now.addingTimeInterval(remaining / rate)
        if let resetsAt = latest.resetsAt, runOut >= resetsAt { return .lastsUntilReset }
        return .runsOut(runOut)
    }

    /// Percentage points per second over the last hour up to `now`, or nil
    /// when there is not enough to go on.
    static func pace(samples: [ClaudeQuotaSample], now: Date) -> Double? {
        guard let latest = samples.last else { return nil }
        let from = now.addingTimeInterval(-lookback)
        // Nothing read in the last hour: nothing is being used.
        guard latest.time >= from else { return nil }
        // The usage an hour ago: the newest sample from before then, or the oldest one.
        if let base = samples.last(where: { $0.time < from }) ?? samples.first, base.time < latest.time {
            let span = now.timeIntervalSince(base.time)
            if span >= minimumSpan { return max(0, latest.used - base.used) / span }
        }
        // Less than 10 minutes of samples (just launched): the average since the window began.
        guard let resetsAt = latest.resetsAt else { return nil }
        let start = resetsAt.addingTimeInterval(-windowLength)
        let elapsed = now.timeIntervalSince(start)
        guard elapsed >= minimumSpan else { return nil }
        return latest.used / elapsed
    }
}
