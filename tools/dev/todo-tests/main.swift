import Foundation

var passed = 0, failed = 0
func expect<T: Equatable>(_ got: T, _ want: T, _ what: String, line: Int = #line) {
    if got == want { passed += 1 } else { failed += 1; print("FAIL line \(line): \(what)\n  got  \(got)\n  want \(want)") }
}

var toronto = Calendar(identifier: .gregorian)
toronto.timeZone = TimeZone(identifier: "America/Toronto")!
func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0, in calendar: Calendar = toronto) -> Date {
    calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}
func item(_ id: String, due: Date? = nil, time: Bool = false, created: Date? = nil) -> TodoItem {
    TodoItem(id: id, title: id, due: due, hasTime: time, created: created)
}
func shown(_ items: [TodoItem], _ now: Date, _ calendar: Calendar = toronto) -> [String] {
    TodoRules.visible(items, now: now, calendar: calendar).map(\.id)
}
func due(_ item: TodoItem, _ now: Date, _ calendar: Calendar = toronto) -> TodoDue { TodoRules.due(item, now: now, calendar: calendar) }

let now = at(2026, 12, 24, 15, 0)

// Order: overdue (latest first), today (untimed, then by time), undated (newest first).
let mixed = [
    item("undated-old", created: at(2026, 1, 1)), item("today-17", due: at(2026, 12, 24, 17), time: true),
    item("tomorrow", due: at(2026, 12, 25)), item("late-6", due: at(2026, 12, 18)), item("today", due: at(2026, 12, 24)),
    item("undated-new", created: at(2026, 12, 23)), item("late-1", due: at(2026, 12, 23, 23, 59), time: true),
    item("today-9", due: at(2026, 12, 24, 9), time: true), item("next-year", due: at(2027, 3, 1)), item("undated-unknown"),
]
let order = ["late-1", "late-6", "today", "today-9", "today-17", "undated-new", "undated-old", "undated-unknown"]
expect(shown(mixed, now), order, "order")
expect(shown(mixed.reversed(), now), order, "order does not depend on the input's")
expect(shown([], now), [], "nothing")
let same = at(2026, 12, 24)
expect(shown([item("b", due: same), item("a", due: same)], now), shown([item("a", due: same), item("b", due: same)], now), "ties stay put")

// Edges of the day.
expect(shown([item("x", due: at(2026, 12, 25))], at(2026, 12, 24, 23, 59)), [], "due tomorrow, not yet")
expect(shown([item("x", due: at(2026, 12, 25))], at(2026, 12, 25)), ["x"], "due today from midnight")
expect(shown([item("x", due: at(2026, 12, 24, 23, 59), time: true)], now), ["x"], "due just before midnight")

// Labels.
expect(due(item("x"), now), .none, "no date")
expect(due(item("x", due: at(2026, 12, 24)), now), .today, "today, no time, is never late today")
expect(due(item("x", due: at(2026, 12, 24, 17), time: true), now), .time(at(2026, 12, 24, 17), passed: false), "later today")
expect(due(item("x", due: at(2026, 12, 24, 9), time: true), now), .time(at(2026, 12, 24, 9), passed: true), "earlier today")
expect(due(item("x", due: at(2026, 12, 23, 23, 59), time: true), at(2026, 12, 24, 0, 1)), .overdue(days: 1), "two minutes ago, but yesterday")
expect(due(item("x", due: at(2026, 11, 24)), now), .overdue(days: 30), "30 days")
expect([TodoDue.none, .today, .time(now, passed: false)].map(\.isLate), [false, false, false], "not late")
expect([TodoDue.overdue(days: 1), .time(now, passed: true)].map(\.isLate), [true, true], "late")

// Clock changes: days are calendar days, not 24 hours. Santiago skips midnight itself.
expect(due(item("x", due: at(2026, 3, 7)), at(2026, 3, 9, 0, 30)), .overdue(days: 2), "across the spring change")
expect(due(item("x", due: at(2026, 10, 31)), at(2026, 11, 2)), .overdue(days: 2), "across the autumn change")
var santiago = Calendar(identifier: .gregorian)
santiago.timeZone = TimeZone(identifier: "America/Santiago")!
let gap = at(2026, 9, 6, in: santiago) // 00:00 does not exist that day
expect(shown([item("x", due: gap)], at(2026, 9, 6, 12, in: santiago), santiago), ["x"], "due on a day without a midnight")
expect(due(item("x", due: gap), at(2026, 9, 7, 12, in: santiago), santiago), .overdue(days: 1), "the day after it")
expect(shown([item("x", due: at(2026, 9, 7, in: santiago))], at(2026, 9, 6, 12, in: santiago), santiago), [], "due the day after it, not yet")

// The text saved.
expect(TodoRules.title(from: "  买牛奶 "), "买牛奶", "trimmed")
expect(TodoRules.title(from: "a\nb"), "a b", "pasted lines become one")
expect(TodoRules.title(from: " \n\t "), nil, "blank")
expect(TodoRules.title(from: ""), nil, "empty")

// The list a new one goes to.
let lists = ["home", "work"]
expect(TodoRules.listForNew(defaultID: "work", writable: lists, shown: nil), "work", "the default one")
expect(TodoRules.listForNew(defaultID: "work", writable: lists, shown: ["home"]), "home", "the default one is hidden")
expect(TodoRules.listForNew(defaultID: "shared", writable: lists, shown: nil), "home", "the default one is read-only")
expect(TodoRules.listForNew(defaultID: nil, writable: lists, shown: nil), "home", "no default")
expect(TodoRules.listForNew(defaultID: "work", writable: lists, shown: ["events-only"]), nil, "none shown")
expect(TodoRules.listForNew(defaultID: nil, writable: [], shown: nil), nil, "no lists")

// Due dates come in Gregorian years, whatever the Mac's calendar.
let christmasEve = DateComponents(year: 2026, month: 12, day: 24, hour: 9)
var local = Calendar(identifier: .gregorian)
local.timeZone = .current
expect(TodoRules.date(from: christmasEve), local.date(from: christmasEve), "no calendar given: Gregorian, here")
var given = christmasEve
given.calendar = Calendar(identifier: .gregorian)
expect(TodoRules.date(from: given), local.date(from: christmasEve), "Gregorian given")
given.timeZone = toronto.timeZone
expect(TodoRules.date(from: given), at(2026, 12, 24, 9), "its own time zone counts")
var buddhist = Calendar(identifier: .buddhist)
buddhist.timeZone = toronto.timeZone
expect(shown([item("x", due: TodoRules.date(from: given), time: true)], now, buddhist), ["x"], "today on a Mac set to the Buddhist calendar")
expect(due(item("x", due: TodoRules.date(from: given), time: true), now, buddhist), .time(at(2026, 12, 24, 9), passed: true), "its label there")

// Access given after a choice was made in Settings.
func chosen(_ selected: Set<String>, _ known: Set<String>?, _ events: Set<String>?, _ reminders: Set<String>?) -> [Set<String>] {
    let new = TodoRules.selection(selected, known: known, lists: ["events": events, "reminders": reminders].compactMapValues { $0 })
    return [new.selected, new.known]
}
let both: Set<String> = ["events", "reminders"]
expect(chosen(["e1"], ["events"], ["e1", "e2"], ["r1", "r2"]), [["e1", "r1", "r2"], both], "reminders come later: shown, e2 stays hidden")
expect(chosen(["r1"], ["reminders"], ["e1", "e2"], ["r1", "r2"]), [["r1", "e1", "e2"], both], "calendars come later")
expect(chosen(["e1"], both, ["e1"], ["r1"]), [["e1"], both], "hidden on purpose stays hidden")
expect(chosen(["e1"], both, ["e1"], nil), [["e1"], both], "access taken away changes nothing")
expect(chosen(["e1"], ["events"], ["e1"], []), [["e1"], ["events"]], "no lists yet: not covered yet")
expect(chosen(["e1"], nil, ["e1"], ["r1"]), [["e1"], both], "a choice from before this was noted is kept")
expect(chosen(["e1"], nil, ["e1"], []), [["e1"], both], "also while its lists have not loaded yet")
expect(chosen(["e1"], nil, ["e1"], nil), [["e1"], ["events"]], "without access it is not covered")

print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
