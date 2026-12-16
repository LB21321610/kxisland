//
//  ClaudePlanAdvisor.swift
//  boringNotch
//
//  kxisland: from the quota history (ClaudeQuotaHistory), which Claude plan
//  fits: upgrade, downgrade, keep, or keep and turn on usage credits for the
//  odd week. Advice only: kxisland never buys or changes anything.
//
//  Units: a "Pro week" is Pro's weekly quota, a "Pro 5 hours" Pro's 5-hour
//  quota (ClaudePlanCatalog). Each record is converted with its own plan, so
//  older records still count after a plan change.
//
//  Weekly need D of one window:
//  - not used up: peak% × the plan's weekly multiple (exact);
//  - used up after a fraction f of the week: at least multiple / max(f, 1/7);
//  - not used up, but last read more than a day before the end (the Mac was
//    off): a lower bound too. Such a week is not complete and gives no advice.
//  A week is complete once it ended and was either used up or read in its
//  last day (the percentage is cumulative, so a week first read halfway
//  through still counts). The current week is shown, never used for advice.
//  One complete week gives a first suggestion, marked as based on that week
//  only; two or more give the regular one.
//
//  Foundation only, so the algorithm tests can compile it on its own.
//

import Foundation

/// A need in plan units, exact or a lower bound.
struct QuotaNeed: Equatable, Sendable {
    var value: Double
    var isLowerBound: Bool
}

struct ClaudePlanAdvice: Equatable, Sendable {
    struct Week: Equatable, Sendable {
        var start: Date
        var resetsAt: Date
        var peakUsed: Double
        var hitAt: Date?
        var isCurrent: Bool
        var isComplete: Bool
        /// Pro weeks; nil when the record's plan is unknown or not supported.
        var need: QuotaNeed?

        /// Days between running out and the reset ("1.5 days early").
        var daysEarly: Double? {
            hitAt.map { max(0, resetsAt.timeIntervalSince($0)) / 86_400 }
        }
    }

    enum Reason: Equatable, Sendable {
        /// Weekly need is `factor` × the named plan's weekly quota.
        case weeklyMultiple(of: ClaudePlan, factor: Double, atLeast: Bool)
        /// 5-hour windows used up per week, on average.
        case fiveHourPerWeek(Double)
        /// Highest week of the last four, as a percentage of the named plan's weekly quota.
        case highestShare(of: ClaudePlan, percent: Double)
        /// Weeks used up out of the complete weeks looked at.
        case weeksUsedUp(Int, of: Int)
    }

    enum Verdict: Equatable, Sendable {
        /// The plan is not known (or not an individual plan): only the record is shown.
        case needsPlan(unsupported: String?)
        /// No complete week yet: a first suggestion after this many more days.
        case collecting(daysLeft: Int)
        case keep(ClaudePlan, Reason)
        /// Runs out now and then: keep the plan, usage credits cover the odd week.
        /// `extraSpent` is this month's usage-credit spend when credits are on.
        case keepWithCredits(ClaudePlan, Reason, extraSpent: Double?)
        case upgrade(from: ClaudePlan, to: ClaudePlan, Reason)
        case downgrade(from: ClaudePlan, to: ClaudePlan, Reason)
        /// Even Ultra would not hold it: usage credits on top.
        case beyondUltra(Reason)
    }

    /// How much record the verdict rests on.
    enum Basis: Equatable, Sendable {
        case enoughWeeks
        /// One complete week only; the regular suggestion comes in this many days.
        case oneWeek(firmInDays: Int)
    }

    /// The plan the advice is for.
    var plan: ClaudePlanDetection
    /// The last four weeks that ended, then the current one; oldest first.
    var weeks: [Week]
    /// 5-hour windows used up in the current week (the last 7 days without one).
    var fiveHourHitsThisWeek: Int
    /// The two-hour stretch (local time) most 5-hour run-outs of the last 14
    /// days fell in, e.g. 15 for 15–17; nil with fewer than 3 run-outs.
    var fiveHourPeakStartHour: Int?
    var verdict: Verdict
    var basis: Basis = .enoughWeeks
}

enum ClaudePlanAdvisor {
    static let fitShare = 0.85
    static let downgradeShare = 0.7
    /// Complete weeks for a first suggestion, and for the regular one.
    static let minimumCompleteWeeks = 1
    static let firmCompleteWeeks = 2
    static let weeksConsidered = 4
    /// Used-up 5-hour windows per week a plan tolerates.
    static let fiveHourHitsTolerated = 2.0
    static let fiveHourLookback: TimeInterval = 14 * 86_400
    /// A week read within this long of its end has an exact peak.
    static let completeWithin: TimeInterval = 86_400

    struct Input {
        var history: ClaudeQuotaHistory
        var plan: ClaudePlanDetection
        /// This month's usage-credit spend in dollars when credits are on, else nil.
        var extraSpent: Double?
        var now: Date
        var calendar: Calendar = .current
    }

    static func advise(_ input: Input) -> ClaudePlanAdvice {
        let now = input.now
        let current = input.plan.plan
        let weeks = input.history.weeks.sorted { $0.resetsAt < $1.resetsAt }
        let ended = weeks.filter { $0.resetsAt <= now }
        let running = weeks.last { $0.resetsAt > now && $0.start <= now }

        func week(_ record: QuotaWindowRecord, isCurrent: Bool) -> ClaudePlanAdvice.Week {
            ClaudePlanAdvice.Week(
                start: record.start, resetsAt: record.resetsAt, peakUsed: record.peakUsed,
                hitAt: record.hitAt, isCurrent: isCurrent,
                isComplete: !isCurrent && isComplete(record),
                need: weeklyNeed(record, fallback: current)
            )
        }

        var shown = ended.suffix(weeksConsidered).map { week($0, isCurrent: false) }
        if let running { shown.append(week(running, isCurrent: true)) }

        let fiveHours = input.history.fiveHours
        let hitsThisWeek: Int = {
            let from = running?.start ?? now.addingTimeInterval(-ClaudeQuotaHistory.weekLength)
            return fiveHours.filter { ($0.hitAt.map { $0 >= from && $0 <= now }) ?? false }.count
        }()
        let recentFiveHours = fiveHours.filter { $0.resetsAt > now.addingTimeInterval(-fiveHourLookback) && $0.start <= now }
        let peakHour = peakStartHour(recentFiveHours.compactMap(\.hitAt), calendar: input.calendar)

        let (verdict, basis) = decide(
            current: current, detection: input.plan, ended: ended, running: running,
            recentFiveHours: recentFiveHours, history: input.history, extraSpent: input.extraSpent, now: now
        )
        return ClaudePlanAdvice(plan: input.plan, weeks: shown, fiveHourHitsThisWeek: hitsThisWeek,
                                fiveHourPeakStartHour: peakHour, verdict: verdict, basis: basis)
    }

    // MARK: Needs

    static func isComplete(_ record: QuotaWindowRecord) -> Bool {
        record.isUsedUp || record.resetsAt.timeIntervalSince(record.lastSeen) <= completeWithin
    }

    private static func plan(of record: QuotaWindowRecord, fallback: ClaudePlan?) -> ClaudePlan? {
        guard let raw = record.plan else { return fallback }
        return ClaudePlan(rawValue: raw)
    }

    /// Pro weeks a weekly window needed.
    static func weeklyNeed(_ record: QuotaWindowRecord, fallback: ClaudePlan?) -> QuotaNeed? {
        guard let plan = plan(of: record, fallback: fallback) else { return nil }
        let multiple = ClaudePlanCatalog.info(plan).weeklyMultiple
        return need(record, multiple: multiple, minimumFraction: 1.0 / 7)
    }

    /// Pro 5-hour quotas a 5-hour window needed; nil when its plan has no 5-hour limit.
    static func fiveHourNeed(_ record: QuotaWindowRecord, fallback: ClaudePlan?) -> QuotaNeed? {
        guard let plan = plan(of: record, fallback: fallback),
              let multiple = ClaudePlanCatalog.info(plan).fiveHourMultiple else { return nil }
        return need(record, multiple: multiple, minimumFraction: 1.0 / 5)
    }

    private static func need(_ record: QuotaWindowRecord, multiple: Double, minimumFraction: Double) -> QuotaNeed {
        if let hitAt = record.hitAt {
            let fraction = hitAt.timeIntervalSince(record.start) / record.length
            return QuotaNeed(value: multiple / max(fraction, minimumFraction), isLowerBound: true)
        }
        let readLate = record.resetsAt.timeIntervalSince(record.lastSeen) <= completeWithin * record.length / ClaudeQuotaHistory.weekLength
        return QuotaNeed(value: record.peakUsed / 100 * multiple, isLowerBound: !readLate)
    }

    // MARK: Verdict

    private static func decide(current: ClaudePlan?, detection: ClaudePlanDetection,
                               ended: [QuotaWindowRecord], running: QuotaWindowRecord?,
                               recentFiveHours: [QuotaWindowRecord], history: ClaudeQuotaHistory,
                               extraSpent: Double?, now: Date) -> (ClaudePlanAdvice.Verdict, ClaudePlanAdvice.Basis) {
        guard let current else {
            if case let .unsupported(raw) = detection { return (.needsPlan(unsupported: raw), .enoughWeeks) }
            return (.needsPlan(unsupported: nil), .enoughWeeks)
        }

        let complete = ended.filter(isComplete).compactMap { record -> (QuotaWindowRecord, QuotaNeed)? in
            weeklyNeed(record, fallback: current).map { (record, $0) }
        }
        guard complete.count >= minimumCompleteWeeks else {
            return (.collecting(daysLeft: daysUntil(completeWeeks: minimumCompleteWeeks, have: complete.count, running: running, now: now)), .enoughWeeks)
        }
        let basis: ClaudePlanAdvice.Basis = complete.count >= firmCompleteWeeks
            ? .enoughWeeks
            : .oneWeek(firmInDays: daysUntil(completeWeeks: firmCompleteWeeks, have: complete.count, running: running, now: now))
        // One week cannot tell an odd week from a usual one: no "usage
        // credits for the odd week", the text says "if every week is like this".
        return (verdict(current: current, complete: complete, recentFiveHours: recentFiveHours,
                        history: history, extraSpent: extraSpent, allowsCredits: basis == .enoughWeeks, now: now), basis)
    }

    private static func verdict(current: ClaudePlan, complete: [(QuotaWindowRecord, QuotaNeed)],
                                recentFiveHours: [QuotaWindowRecord], history: ClaudeQuotaHistory,
                                extraSpent: Double?, allowsCredits: Bool, now: Date) -> ClaudePlanAdvice.Verdict {

        let considered = Array(complete.suffix(weeksConsidered))
        let needs = considered.map(\.1)
        let (weekly, weeklyAtLeast) = p80(needs)
        let weeksUsedUp = considered.filter { $0.0.isUsedUp }.count

        // 5-hour windows of the last 14 days, spread over the weeks recorded.
        let earliest = (history.weeks + history.fiveHours).map(\.firstSeen).min() ?? now
        let span = min(fiveHourLookback, max(now.timeIntervalSince(earliest), 0))
        let weeksSpanned = max(span / ClaudeQuotaHistory.weekLength, 1)
        func fiveHourOverflowPerWeek(_ plan: ClaudePlan) -> Double {
            guard let limit = ClaudePlanCatalog.info(plan).fiveHourMultiple else { return 0 }
            let over = recentFiveHours.filter { record in
                guard let need = fiveHourNeed(record, fallback: current) else { return false }
                // A used-up window's need is a lower bound: it fits a bigger
                // plan only if that bound is under the bigger quota.
                return record.isUsedUp ? need.value >= limit : need.value > limit
            }.count
            return Double(over) / weeksSpanned
        }
        func fiveHourFits(_ plan: ClaudePlan) -> Bool {
            fiveHourOverflowPerWeek(plan) < fiveHourHitsTolerated
        }
        func fits(_ plan: ClaudePlan) -> Bool {
            weekly <= fitShare * ClaudePlanCatalog.info(plan).weeklyMultiple && fiveHourFits(plan)
        }

        let currentInfo = ClaudePlanCatalog.info(current)
        let fiveHourHits = fiveHourOverflowPerWeek(current)

        if !fits(current) {
            // Ran out in at most one of the weeks and the 5-hour quota holds:
            // usage credits are cheaper than the next plan.
            if allowsCredits, weeksUsedUp <= 1, fiveHourHits < fiveHourHitsTolerated {
                return .keepWithCredits(current, .weeksUsedUp(weeksUsedUp, of: considered.count), extraSpent: extraSpent)
            }
            // The weekly need as the reason only when it is over the quota
            // (or the 5-hour quota holds); "0.9× Pro" would explain nothing.
            let weeklyFactor = weekly / currentInfo.weeklyMultiple
            let weeklyIsReason = weekly > fitShare * currentInfo.weeklyMultiple
                && (weeklyFactor >= 1 || fiveHourHits < fiveHourHitsTolerated)
            let reason: ClaudePlanAdvice.Reason = weeklyIsReason
                ? .weeklyMultiple(of: current, factor: weeklyFactor, atLeast: weeklyAtLeast)
                : .fiveHourPerWeek(fiveHourHits)
            let bigger = ClaudePlanCatalog.plans.filter { $0.monthlyDollars > currentInfo.monthlyDollars }
            if let target = bigger.first(where: { fits($0.plan) }) {
                return .upgrade(from: current, to: target.plan, reason)
            }
            let ultra = ClaudePlanCatalog.info(.ultra).weeklyMultiple
            return .beyondUltra(.weeklyMultiple(of: .ultra, factor: weekly / ultra, atLeast: weeklyAtLeast))
        }

        let highest = needs.map(\.value).max() ?? 0
        let share = ClaudePlanAdvice.Reason.highestShare(of: current, percent: highest / currentInfo.weeklyMultiple * 100)
        let cheaper = ClaudePlanCatalog.plans.filter { $0.monthlyDollars < currentInfo.monthlyDollars }
        if let target = cheaper.first(where: { info in
            needs.allSatisfy { !$0.isLowerBound && $0.value <= downgradeShare * info.weeklyMultiple }
                && fiveHourFits(info.plan)
        }) {
            return .downgrade(from: current, to: target.plan, share)
        }
        return .keep(current, share)
    }

    /// Days until there are `completeWeeks` complete weeks: the current week
    /// (or, without one, a week from now) ends, then one more week per week missing.
    private static func daysUntil(completeWeeks: Int, have completeCount: Int, running: QuotaWindowRecord?, now: Date) -> Int {
        let day: TimeInterval = 86_400
        let weeksMissing = max(completeWeeks - completeCount, 1)
        let firstEnd = running?.resetsAt ?? now.addingTimeInterval(ClaudeQuotaHistory.weekLength)
        let end = firstEnd.addingTimeInterval(Double(weeksMissing - 1) * ClaudeQuotaHistory.weekLength)
        return max(1, Int(ceil(end.timeIntervalSince(now) / day)))
    }

    /// The 80th percentile (linear between neighbours) of four or more needs;
    /// the highest of fewer. `atLeast` when a lower bound is involved.
    static func p80(_ needs: [QuotaNeed]) -> (Double, atLeast: Bool) {
        let sorted = needs.sorted { $0.value < $1.value }
        guard let last = sorted.last else { return (0, false) }
        guard sorted.count >= 4 else { return (last.value, last.isLowerBound) }
        let position = 0.8 * Double(sorted.count - 1)
        let low = Int(floor(position)), high = Int(ceil(position))
        let value = sorted[low].value + (sorted[high].value - sorted[low].value) * (position - Double(low))
        return (value, sorted[low].isLowerBound || sorted[high].isLowerBound)
    }

    /// Start hour of the two-hour stretch with the most run-outs. On a tie the
    /// stretch whose first hour has more of them wins, then the earliest.
    static func peakStartHour(_ hits: [Date], calendar: Calendar) -> Int? {
        guard hits.count >= 3 else { return nil }
        var perHour = [Int](repeating: 0, count: 24)
        for hit in hits { perHour[calendar.component(.hour, from: hit)] += 1 }
        var best = 0, bestKey = (-1, -1)
        for hour in 0..<24 {
            let key = (perHour[hour] + perHour[(hour + 1) % 24], perHour[hour])
            if key > bestKey { best = hour; bestKey = key }
        }
        return best
    }
}

// MARK: - Weekly notice

/// When the suggestion under the camera shows (Settings > AI > Usage alerts,
/// off by default): the regular suggestion (two complete weeks or more)
/// turns into an upgrade or a downgrade it has not shown yet, at most once
/// in 7 days. The same suggestion is not repeated; "keep" shows nothing.
enum ClaudePlanNotice {
    static let minimumInterval: TimeInterval = 7 * 86_400

    struct Mark: Equatable, Sendable {
        /// "upgrade.max", "downgrade.pro", ...
        var key: String
        var shownAt: Date
    }

    /// What the line says.
    enum Message: Equatable, Sendable {
        /// The last complete week ran out this many days early.
        case ranOutEarly(days: Double, suggest: ClaudePlan)
        case fiveHourOften(suggest: ClaudePlan)
        case oftenShort(suggest: ClaudePlan)
        case lighterWouldDo(suggest: ClaudePlan)
    }

    static func key(for advice: ClaudePlanAdvice) -> String? {
        guard advice.basis == .enoughWeeks else { return nil }
        switch advice.verdict {
        case let .upgrade(_, to, _): return "upgrade.\(to.rawValue)"
        case let .downgrade(_, to, _): return "downgrade.\(to.rawValue)"
        default: return nil
        }
    }

    /// The line to show now, or nil.
    static func notice(for advice: ClaudePlanAdvice, last: Mark?, now: Date) -> (key: String, message: Message)? {
        guard let key = key(for: advice) else { return nil }
        if let last {
            if last.key == key { return nil }
            if now.timeIntervalSince(last.shownAt) < minimumInterval { return nil }
        }
        switch advice.verdict {
        case let .upgrade(_, to, reason):
            let lastWeek = advice.weeks.last { !$0.isCurrent && $0.isComplete }
            if let days = lastWeek?.daysEarly, days >= 0.5 {
                return (key, .ranOutEarly(days: days, suggest: to))
            }
            if case .fiveHourPerWeek = reason { return (key, .fiveHourOften(suggest: to)) }
            return (key, .oftenShort(suggest: to))
        case let .downgrade(_, to, _):
            return (key, .lighterWouldDo(suggest: to))
        default:
            return nil
        }
    }
}
