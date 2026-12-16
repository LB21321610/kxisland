//
//  ClaudeQuotaHistoryDemo.swift
//  boringNotch
//
//  kxisland: Debug only. Made-up quota histories for the "Quota record" page
//  (`quota:history:demo:<scenario>`), shown in memory only; the real history
//  and its file are left alone. `quota:history:reset` goes back.
//

#if DEBUG
import Foundation

enum ClaudeQuotaHistoryDemo {
    static let scenarios = ["empty", "twoDays", "proHeavy", "maxHeavy", "maxLight", "ultra", "unknownPlan", "credits", "beyondUltra", "oneWeekHeavy", "oneWeekLight"]

    static func make(_ scenario: String, now: Date = Date()) -> (history: ClaudeQuotaHistory, plan: ClaudePlanDetection)? {
        let day: TimeInterval = 86_400
        let hour: TimeInterval = 3600
        // The current week ends in 3 days; earlier weeks end 7 days apart.
        let currentEnd = now.addingTimeInterval(3 * day)

        func week(_ index: Int, peak: Double, hitDay: Double? = nil, plan: String, offBeforeEnd: TimeInterval = hour) -> QuotaWindowRecord {
            let end = currentEnd.addingTimeInterval(-Double(index) * 7 * day)
            let start = end.addingTimeInterval(-7 * day)
            let isCurrent = index == 0
            return QuotaWindowRecord(
                resetsAt: end, length: 7 * day, peakUsed: hitDay != nil ? 100 : peak,
                hitAt: hitDay.map { start.addingTimeInterval($0 * day) },
                firstSeen: start.addingTimeInterval(hour),
                lastSeen: isCurrent ? now : end.addingTimeInterval(-offBeforeEnd), plan: plan
            )
        }
        /// Past weeks oldest first (index 4 ... 1), then the current week.
        func weeks(_ past: [(Double, Double?)], current: Double, plan: String) -> [QuotaWindowRecord] {
            past.enumerated().map { offset, p in week(past.count - offset, peak: p.0, hitDay: p.1, plan: plan) }
                + [week(0, peak: current, plan: plan)]
        }
        /// Used-up 5-hour windows on the given days ago, run out at `hour` local time.
        func fiveHourHits(daysAgo: [Int], atHour: Int, plan: String) -> [QuotaWindowRecord] {
            daysAgo.map { ago in
                let dayStart = Calendar.current.startOfDay(for: now.addingTimeInterval(-Double(ago) * day))
                let hit = dayStart.addingTimeInterval(Double(atHour) * hour + 20 * 60)
                let start = hit.addingTimeInterval(-3 * hour)
                return QuotaWindowRecord(resetsAt: start.addingTimeInterval(5 * hour), length: 5 * hour, peakUsed: 100,
                                         hitAt: hit, firstSeen: start.addingTimeInterval(600), lastSeen: hit.addingTimeInterval(600), plan: plan)
            }
        }

        var history = ClaudeQuotaHistory()
        switch scenario {
        case "empty":
            return (history, .plan(.max))
        case "twoDays":
            var current = week(0, peak: 18, plan: "max")
            current.firstSeen = now.addingTimeInterval(-2 * day)
            history.weeks = [current]
            return (history, .plan(.max))
        case "proHeavy":
            history.weeks = weeks([(70, nil), (82, nil), (100, 6.2), (76, nil)], current: 45, plan: "pro")
            history.fiveHours = fiveHourHits(daysAgo: [0, 1, 2, 3, 4, 5, 8, 9, 11, 12], atHour: 15, plan: "pro")
            return (history, .plan(.pro))
        case "maxHeavy":
            // The mock-up: 62%, 98%, used up 1.5 and 2 days early, 21% now.
            history.weeks = weeks([(62, nil), (98, nil), (100, 5.5), (100, 5.0)], current: 21, plan: "max")
            history.fiveHours = fiveHourHits(daysAgo: [0, 1, 2, 3, 4, 5], atHour: 15, plan: "max")
            return (history, .plan(.max))
        case "maxLight":
            history.weeks = weeks([(11, nil), (9, nil), (13, nil), (12, nil)], current: 4, plan: "max")
            return (history, .plan(.max))
        case "ultra":
            history.weeks = weeks([(35, nil), (48, nil), (41, nil), (52, nil)], current: 17, plan: "ultra")
            return (history, .plan(.ultra))
        case "unknownPlan":
            history.weeks = weeks([(40, nil), (55, nil), (47, nil), (60, nil)], current: 22, plan: "")
            history.weeks = history.weeks.map { var record = $0; record.plan = nil; return record }
            return (history, .unknown)
        case "credits":
            history.weeks = weeks([(55, nil), (100, 6.0), (62, nil), (48, nil)], current: 30, plan: "pro")
            // One week not read near its end (the Mac was off): shown as "≥".
            history.weeks[0] = week(4, peak: 55, plan: "pro", offBeforeEnd: 2 * day)
            return (history, .plan(.pro))
        case "beyondUltra":
            history.weeks = weeks([(100, 3.0), (100, 2.5), (100, 3.5), (100, 2.0)], current: 64, plan: "ultra")
            return (history, .plan(.ultra))
        case "oneWeekHeavy":
            // One complete week, used up on day 5, read since halfway through it.
            var last = week(1, peak: 100, hitDay: 5.0, plan: "pro")
            last.firstSeen = last.start.addingTimeInterval(3 * day)
            history.weeks = [last, week(0, peak: 35, plan: "pro")]
            return (history, .plan(.pro))
        case "oneWeekLight":
            history.weeks = [week(1, peak: 12, plan: "max"), week(0, peak: 5, plan: "max")]
            return (history, .plan(.max))
        default:
            return nil
        }
    }
}
#endif
