//
//  TodoRules.swift
//  boringNotch
//
//  kxisland: which reminders the Home tab's to-do list shows, in what order and
//  with which due label. Foundation only, so it can be tested on its own
//  (tools/dev/todo-tests).
//

import Foundation

struct TodoItem: Identifiable, Equatable {
    struct Colour: Equatable {
        var red: Double
        var green: Double
        var blue: Double
    }

    let id: String
    var title: String
    var due: Date?
    /// False for a reminder due on a day, without a time.
    var hasTime = false
    var created: Date?
    var colour = Colour(red: 0.04, green: 0.52, blue: 1)
}

/// What the end of a row says about when it is due.
enum TodoDue: Equatable {
    case none
    case overdue(days: Int)
    case today
    case time(Date, passed: Bool)

    var isLate: Bool {
        switch self {
        case .overdue, .time(_, passed: true): return true
        default: return false
        }
    }
}

enum TodoRules {
    static func due(_ item: TodoItem, now: Date, calendar: Calendar = .current) -> TodoDue {
        guard let due = item.due else { return .none }
        let days = daysAhead(now, of: due, calendar)
        if days > 0 { return .overdue(days: days) }
        return item.hasTime ? .time(due, passed: due < now) : .today
    }

    /// Calendar days from `other` to `date`, counted between the same dates in
    /// UTC: where the clocks change at midnight, a day starts at 01:00 and the
    /// next one is 23 hours later, which the local calendar counts as none.
    private static func daysAhead(_ date: Date, of other: Date, _ calendar: Calendar) -> Int {
        var utc = Calendar(identifier: calendar.identifier)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let parts: Set<Calendar.Component> = [.era, .year, .month, .day]
        guard let from = utc.date(from: calendar.dateComponents(parts, from: other)),
              let to = utc.date(from: calendar.dateComponents(parts, from: date)) else { return 0 }
        return utc.dateComponents([.day], from: from, to: to).day ?? 0
    }

    /// Overdue (latest first), then today (untimed first, then by time), then
    /// without a date (newest first). What is due after today is left out.
    static func visible(_ items: [TodoItem], now: Date, calendar: Calendar = .current) -> [TodoItem] {
        var late: [TodoItem] = [], current: [TodoItem] = [], undated: [TodoItem] = []
        for item in items {
            guard let due = item.due else { undated.append(item); continue }
            let days = daysAhead(now, of: due, calendar)
            if days > 0 { late.append(item) } else if days == 0 { current.append(item) }
        }
        // The ID settles ties, so rows never swap places between two reads.
        late.sort { ($0.due!, $0.id) > ($1.due!, $1.id) }
        current.sort {
            if $0.hasTime != $1.hasTime { return !$0.hasTime }
            return ($0.due!, $0.id) < ($1.due!, $1.id)
        }
        undated.sort { ($0.created ?? .distantPast, $0.id) > ($1.created ?? .distantPast, $1.id) }
        return late + current + undated
    }

    /// The date a reminder is due. Reminders counts years the Gregorian way,
    /// whatever calendar the Mac is set to (2026 is 1483 in the Buddhist one).
    static func date(from components: DateComponents) -> Date? {
        var calendar = components.calendar ?? Calendar(identifier: .gregorian)
        if components.timeZone == nil { calendar.timeZone = .current }
        return calendar.date(from: components)
    }

    /// The text to save, or nil when there is nothing in it.
    static func title(from draft: String) -> String? {
        let text = draft.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    /// Where a new to-do goes: the Reminders default list, unless Settings hides
    /// it (the new row would not show); then the first shown list that takes
    /// one. `shown` is nil when every list is shown.
    static func listForNew(defaultID: String?, writable: [String], shown: Set<String>?) -> String? {
        let candidates = writable.filter { shown?.contains($0) ?? true }
        if let defaultID, candidates.contains(defaultID) { return defaultID }
        return candidates.first
    }

    /// The lists chosen in Settings, when calendars or reminder lists the
    /// choice was made without come into view (access was given later): those
    /// are shown, not taken for hidden. `lists` has the IDs of each kind there
    /// is access to; `known` the kinds the choice covers, nil when never noted:
    /// then it is taken to cover all of those, and nothing hidden comes back.
    static func selection(_ selected: Set<String>, known: Set<String>?,
                          lists: [String: Set<String>]) -> (selected: Set<String>, known: Set<String>) {
        guard let known else { return (selected, Set(lists.keys)) }
        let new = lists.filter { !$0.value.isEmpty && !known.contains($0.key) }
        return (new.values.reduce(selected) { $0.union($1) }, known.union(new.keys))
    }
}
