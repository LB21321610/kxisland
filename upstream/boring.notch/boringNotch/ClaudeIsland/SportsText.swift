//
//  SportsText.swift
//  boringNotch
//
//  kxisland: periods, clocks and states of a game in the app's language. The
//  clock itself is always the source's; it is only put next to the period.
//  Foundation only.
//

import Foundation

enum SportsText {
    // MARK: Periods

    private static let clockSports: Set<String> = [
        "basketball", "football", "hockey", "soccer", "rugby", "rugby-league", "lacrosse", "water-polo", "field-hockey", "australian-football", "mma",
    ]

    static func regulation(_ game: SportsGame) -> Int {
        if let periods = game.regulation, periods > 0 { return periods }
        switch game.sport {
        case "soccer", "rugby", "rugby-league": return 2
        case "hockey": return 3
        case "baseball": return 9
        case "volleyball": return 5
        default: return 4
        }
    }

    /// "Q3", "P2", "1st half", "Set 4", "OT".
    static func period(_ number: Int, of game: SportsGame) -> String {
        let regular = regulation(game)
        switch game.sport {
        case "baseball": return ordinalInning(number)
        case "volleyball": return String(localized: "Set \(number)")
        case "tennis": return String(localized: "sports.tennis.set", defaultValue: "Set \(number)")
        case "mma": return String(localized: "sports.mma.round", defaultValue: "R\(number)")
        case "golf": return String(localized: "sports.golf.round", defaultValue: "Round \(number)")
        case "racing": return String(localized: "Lap \(number)")
        case "cricket": return String(localized: "Innings \(number)")
        case "soccer" where number > regular:
            return number > regular + 2 ? String(localized: "Penalties") : String(localized: "Extra time")
        default: break
        }
        if number > regular {
            let extra = number - regular
            return extra == 1 ? String(localized: "OT") : String(localized: "\(extra)OT")
        }
        if regular == 2 { return number == 1 ? String(localized: "1st half") : String(localized: "2nd half") }
        return game.sport == "hockey" ? String(localized: "P\(number)") : String(localized: "Q\(number)")
    }

    private static func ordinalInning(_ number: Int) -> String { String(localized: "Inning \(number)") }

    /// "Top 3" from the source's "Top 3rd".
    private static func inning(_ game: SportsGame) -> String {
        switch game.detail.split(separator: " ").first?.lowercased() {
        case "top": return String(localized: "Top \(game.period)")
        case "bot", "bottom": return String(localized: "Bot \(game.period)")
        case "mid", "middle": return String(localized: "Mid \(game.period)")
        case "end": return String(localized: "End \(game.period)")
        default: return ordinalInning(game.period)
        }
    }

    /// Head of a column in the table of periods.
    static func column(_ index: Int, of game: SportsGame) -> String {
        let number = index + 1
        guard !["baseball", "volleyball", "tennis"].contains(game.sport), number > regulation(game) else { return "\(number)" }
        return period(number, of: game)
    }

    // MARK: State

    /// The two small texts of a live game: period and clock. The clock is nil
    /// where there is none (or it says nothing).
    static func live(_ game: SportsGame) -> (period: String, clock: String?) {
        switch game.pause {
        case .halftime: return (String(localized: "Halftime"), nil)
        case .endOfPeriod: return (String(localized: "End of \(period(max(game.period, 1), of: game))"), nil)
        case .delayed: return (String(localized: "Delayed"), nil)
        case nil: break
        }
        switch game.sport {
        case "baseball":
            return (inning(game), nil)
        case "cricket":
            return (["", "live"].contains(game.detail.lowercased()) ? String(localized: "In progress") : game.detail, nil)
        case "soccer" where game.period <= regulation(game) + 2, "rugby", "rugby-league":
            // Minutes already say which half it is.
            if let clock = game.clock { return (clock, nil) }
        default: break
        }
        guard game.period > 0 else { return (String(localized: "In progress"), nil) }
        return (period(game.period, of: game), clockSports.contains(game.sport) ? game.clock : nil)
    }

    static func final(_ game: SportsGame) -> String {
        let word = String(localized: "Final")
        let detail = game.detail.lowercased()
        var extra: String?
        if detail.contains("pen") {
            extra = String(localized: "Penalties")
        } else if detail.contains("/so") {
            extra = String(localized: "Shootout")
        } else if detail.contains("aet") {
            extra = String(localized: "Extra time")
        } else if detail.contains("ot") {
            let count = detail.drop { $0 != "/" }.prefix { $0 != "o" }.filter(\.isNumber)
            extra = count.isEmpty ? String(localized: "OT") : String(localized: "\(Int(count) ?? 2)OT")
        }
        return extra.map { "\(word) · \($0)" } ?? word
    }

    /// The card's line: "Q3 5:20", "19:30", "Final · OT", "Postponed".
    static func status(_ game: SportsGame, now: Date, timeZone: TimeZone) -> String {
        switch game.state {
        case .live:
            let live = live(game)
            return live.clock.map { "\(live.period) \($0)" } ?? live.period
        case .final: return final(game)
        case .cancelled: return String(localized: "Cancelled")
        case .postponed: return String(localized: "Postponed")
        case .scheduled:
            if game.pause == .delayed { return String(localized: "Delayed") }
            return start(game, now: now, timeZone: timeZone)
        }
    }

    /// The user's own time; the day too when it is not today. A time that is
    /// not set yet is said so, never shown as midnight.
    static func start(_ game: SportsGame, now: Date, timeZone: TimeZone) -> String {
        let calendar = SportsCalendar.local(timeZone)
        let isToday = SportsCalendar.localDay(of: game, timeZone: timeZone) == calendar.dateComponents([.year, .month, .day], from: now)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        let time = game.hasTime ? formatter.string(from: game.start) : String(localized: "Time TBD")
        // A tournament runs all day: its days say more than "time to be decided".
        let isEvent = !game.hasTime && game.end != nil
        if isToday { return isEvent ? String(localized: "sports.today", defaultValue: "Today") : time }
        formatter.locale = Locale(identifier: AppLanguage.current.rawValue)
        formatter.timeZone = game.hasTime ? timeZone : SportsCalendar.source.timeZone
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        let day = formatter.string(from: game.start)
        return isEvent ? day : "\(day) \(time)"
    }

    // MARK: Plays and news

    static func playTime(period number: Int, clock: String?, game: SportsGame) -> String {
        if ["soccer", "rugby", "rugby-league"].contains(game.sport), let clock { return clock }
        let shown = clockSports.contains(game.sport) ? clock : nil
        guard number > 0 else { return shown ?? "" }
        return [period(number, of: game), shown].compactMap { $0 }.joined(separator: " ")
    }

    static func news(_ news: SportsNews) -> String {
        switch news.kind {
        case .start: return String(localized: "Started")
        case .score:
            return ["soccer", "hockey", "field-hockey"].contains(news.game.sport) ? String(localized: "Goal") : String(localized: "Score")
        case let .periodEnd(number):
            if news.game.pause == .halftime { return String(localized: "Halftime") }
            return String(localized: "End of \(period(number, of: news.game))")
        case .final: return String(localized: "Final")
        }
    }

    /// For VoiceOver: "Toronto Raptors 98, Washington Wizards 102, Q3 5:20".
    static func spoken(_ game: SportsGame, now: Date, timeZone: TimeZone) -> String {
        var parts: [String] = game.title.isEmpty ? [] : [game.title]
        parts += game.sides.map { side in [side.name, side.score].compactMap { $0 }.joined(separator: " ") }
        parts += game.entries.prefix(3).map { [String($0.position), $0.name, $0.value].compactMap { $0 }.joined(separator: " ") }
        parts.append(status(game, now: now, timeZone: timeZone))
        return parts.joined(separator: ", ")
    }
}
