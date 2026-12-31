//
//  SportsData.swift
//  boringNotch
//
//  kxisland: what a league, a team and a game are to the rest of the app.
//  Nothing here knows how the numbers are fetched (SportsESPN.swift and
//  SportsTencent.swift do), so a source can be replaced. Foundation only, so it can be tested on its own.
//

import Foundation

// MARK: - Leagues

/// How a league's events are built, not which sport it is.
enum SportsKind: String, Codable, Sendable {
    /// Two teams, one score each.
    case teams
    /// Matches between players, grouped by tournament.
    case tennis
    /// Bouts, grouped by fight night.
    case fights
    /// One order of many (races, golf).
    case ranking
}

struct SportsLeague: Codable, Identifiable, Equatable, Sendable {
    /// "<sport>/<league>", e.g. "basketball/nba".
    let id: String
    let name: String
    /// For cards.
    let short: String
    var zh: String?
    /// Listed before anything is typed in Settings.
    var common: Bool?
    var kind: SportsKind?
    /// Needed by leagues whose default answer leaves games out (college basketball).
    var group: String?
    /// ESPN's number for it, where a page of all competitions gives only that.
    var number: String?

    var sport: String { String(id.prefix { $0 != "/" }) }
    var slug: String { String(id.drop { $0 != "/" }.dropFirst()) }
    var style: SportsKind { kind ?? .teams }
    var displayName: String { AppLanguage.current == .chinese ? zh ?? name : name }

    /// Teams can be followed only where each side is a team with a stable ID
    /// and there is a list to pick from.
    var hasTeams: Bool { style == .teams && !["cricket", "water-polo", "golf"].contains(sport) }

    /// Clubs keep one ID in every competition of these sports, so a team
    /// followed in its league is also found in the cups.
    static func sharesTeams(_ sport: String) -> Bool { sport == "soccer" || sport == "rugby" }
}

/// The leagues bundled with the app (sports-leagues.json): those that had data
/// from the last twelve months when the list was made (2026-12-22).
enum SportsCatalog {
    static let all: [SportsLeague] = {
        guard let url = Bundle.main.url(forResource: "sports-leagues", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([SportsLeague].self, from: data)) ?? []
    }()

    private static let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    /// Also answers for a league that is not in the list: a followed team can
    /// play in a competition ESPN added later.
    static func league(_ id: String) -> SportsLeague {
        byID[id] ?? SportsLeague(id: id, name: id, short: String(id.drop { $0 != "/" }.dropFirst()).uppercased())
    }

    private static let byNumber = Dictionary(all.compactMap { league in league.number.map { ("\(league.sport)#\($0)", league) } },
                                             uniquingKeysWith: { first, _ in first })

    /// The competition with this number, on a page of all competitions.
    static func league(sport: String, number: String) -> SportsLeague? { byNumber["\(sport)#\(number)"] }

    /// One page with every competition of a sport whose clubs play in several.
    static func everything(_ sport: String) -> SportsLeague { SportsLeague(id: "\(sport)/all", name: "\(sport)/all", short: sport) }

    static func isKnown(_ id: String) -> Bool { byID[id] != nil }

    static func search(_ query: String) -> [SportsLeague] {
        let terms = SportsSearch.terms(query)
        guard !terms.isEmpty else { return all.filter { $0.common == true } }
        return all.filter { league in
            let text = SportsSearch.fold("\(league.name) \(league.short) \(league.zh ?? "") \(league.sport) \(SportsSearch.sportWords[league.sport] ?? "")")
            return terms.allSatisfy(text.contains)
        }
    }
}

enum SportsSearch {
    static let sportWords: [String: String] = [
        "basketball": "篮球", "soccer": "足球 football", "hockey": "冰球 曲棍球", "football": "美式橄榄球 橄榄球",
        "baseball": "棒球", "rugby": "橄榄球 英式", "rugby-league": "橄榄球 联盟式", "lacrosse": "长曲棍球",
        "volleyball": "排球", "australian-football": "澳式橄榄球 澳式足球", "field-hockey": "曲棍球 草地曲棍球",
        "water-polo": "水球", "cricket": "板球", "tennis": "网球", "mma": "格斗 综合格斗 ufc", "racing": "赛车 方程式",
        "golf": "高尔夫",
    ]

    /// Lower case, no accents: "sao" finds "São".
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
    }

    static func terms(_ query: String) -> [String] {
        fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
    }
}

// MARK: - Teams

/// A team the user supports.
struct SportsTeam: Codable, Identifiable, Equatable, Sendable {
    let leagueID: String
    let teamID: String
    let abbreviation: String
    let name: String
    var colour: UInt32?

    var id: String { "\(leagueID)#\(teamID)" }
    private var sport: Substring { leagueID.prefix { $0 != "/" } }

    func plays(in game: SportsGame) -> Bool {
        guard game.sides.contains(where: { $0.id == teamID }) else { return false }
        if game.leagueID == leagueID { return true }
        return SportsLeague.sharesTeams(String(sport)) && game.leagueID.hasPrefix("\(sport)/")
    }
}

// MARK: - Games

struct SportsSide: Codable, Equatable, Sendable {
    struct Period: Codable, Equatable, Sendable {
        let text: String
        /// Sets (volleyball, tennis) say who won them.
        var won: Bool?
        var tiebreak: String?
    }

    let id: String
    /// "TOR", or a player's family name.
    var abbreviation: String
    var name: String
    /// Already made visible on black (SportsColour).
    var colour: UInt32?
    /// As shown: "98", "126/7". Nil when there is none (bouts, not started).
    var score: String?
    var isWinner = false
    var periods: [Period] = []
    var shootout: Int?

    var points: Int? { score.flatMap(Int.init) }
}

/// One line of a race's or golf tournament's order.
struct SportsEntry: Codable, Equatable, Sendable {
    let position: Int
    let name: String
    /// Golf: "-14". Races give no gaps.
    var value: String?

    /// "Max Verstappen" and "M. Verstappen" -> "Verstappen".
    var familyName: String { SportsNames.family(name) }
}

enum SportsNames {
    static func family(_ name: String) -> String {
        let parts = name.split(separator: " ")
        guard parts.count > 1 else { return name }
        return parts.dropFirst().joined(separator: " ")
    }
}

struct SportsGame: Codable, Equatable, Identifiable, Sendable {
    enum State: String, Codable, Sendable {
        case scheduled, live, final
        /// Will not be played (as planned): both free the closed notch.
        case cancelled, postponed
    }

    enum Pause: String, Codable, Sendable {
        case halftime, endOfPeriod, delayed
    }

    /// "<league>#<competition>", unique across leagues.
    var id: String
    let leagueID: String
    /// What the detail request asks for.
    let eventID: String
    /// Tournament, fight night or race; empty for two teams.
    var title = ""
    /// Same for every match of one tournament.
    var groupID: String?
    /// Round, weight class or session, as the source words it.
    var note: String?
    var start: Date
    /// False while the time is to be decided: `start` then only means a day,
    /// midnight in `SportsCalendar.source`.
    var hasTime = true
    /// Last day of an event that runs for several.
    var end: Date?
    var state: State
    var pause: Pause?
    var period = 0
    /// As the source gives it ("5:20", "67'"); never counted down here.
    var clock: String?
    /// The source's own short wording ("5:20 - 2nd", "Final/OT").
    var detail = ""
    /// Periods without overtime.
    var regulation: Int?
    /// Two in display order, or none for a ranking.
    var sides: [SportsSide] = []
    var entries: [SportsEntry] = []
    var link: URL?
    /// Nil is ESPN (also in games saved before there was another source).
    var source: SportsSource?

    var league: SportsLeague { SportsCatalog.league(leagueID) }
    var sport: String { String(leagueID.prefix { $0 != "/" }) }
    var isLive: Bool { state == .live }
    /// Nothing more will happen.
    var isOver: Bool { state == .final || state == .cancelled || state == .postponed }

    /// Index of the side ahead, nil when level or when scores do not compare.
    var leader: Int? {
        guard sides.count == 2 else { return nil }
        if state == .final, let winner = sides.firstIndex(where: \.isWinner) { return winner }
        // Cricket's chasing side is behind until the last ball: no leader meanwhile.
        guard sport != "cricket", state == .live || state == .final,
              let a = sides[0].points, let b = sides[1].points else { return nil }
        if a != b { return a > b ? 0 : 1 }
        if let p = sides[0].shootout, let q = sides[1].shootout, p != q { return p > q ? 0 : 1 }
        return nil
    }

    /// Index of the side that won, nil until the game is over.
    var winner: Int? { state == .final ? leader : nil }

    /// The closed notch needs two sides, or a leader with a lap or round.
    var canShowClosed: Bool {
        guard state != .cancelled, state != .postponed else { return false }
        if sides.count == 2 { return true }
        // Before a race there is no order yet; it is checked again when live.
        return state == .scheduled || (!entries.isEmpty && period > 0)
    }
}

/// One line of the detail's right column.
struct SportsPlay: Equatable, Identifiable, Sendable {
    enum Mark: Equatable, Sendable { case score, yellowCard, redCard, missed, plain }

    let id: String
    /// "9'", "P2 7:31".
    let time: String
    let text: String
    var mark: Mark = .plain
    /// Index in the game's `sides`.
    var side: Int?
    /// Score after it, in display order.
    var score: String?
}

struct SportsDetail: Equatable, Sendable {
    /// Per side, in display order.
    var periods: [[SportsSide.Period]] = []
    /// Newest first.
    var plays: [SportsPlay] = []
    /// The plays are only the latest ones, not every score.
    var isLatestOnly = false
}

// MARK: - Days

/// The source files games under US Eastern days; people see their own.
enum SportsCalendar {
    static let source: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? TimeZone(secondsFromGMT: -5 * 3600)!
        return calendar
    }()

    static func local(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    /// "20261222" for the source's day at `date`.
    static func sourceDay(_ date: Date) -> String {
        let parts = source.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d%02d%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Midnight at the start of a source day.
    static func date(sourceDay: String) -> Date? {
        guard sourceDay.count == 8, let number = Int(sourceDay) else { return nil }
        return source.date(from: DateComponents(year: number / 10000, month: number / 100 % 100, day: number % 100))
    }

    /// The source days that hold the user's today, and the one a game that
    /// started late yesterday is still filed under.
    static func feedDays(now: Date, timeZone: TimeZone) -> [String] {
        let calendar = local(timeZone)
        let midnight = calendar.startOfDay(for: now)
        let next = calendar.date(byAdding: .day, value: 1, to: midnight) ?? midnight.addingTimeInterval(86400)
        var days: [String] = []
        for date in [min(midnight, now.addingTimeInterval(-SportsRules.lateGame)), midnight, next.addingTimeInterval(-1)] {
            let day = sourceDay(date)
            if !days.contains(day) { days.append(day) }
        }
        return days
    }

    /// The local day a game belongs to. Without a time, its source day is
    /// taken as it is (midnight Eastern is another day further west).
    static func localDay(of game: SportsGame, timeZone: TimeZone) -> DateComponents {
        let calendar = game.hasTime ? local(timeZone) : source
        return calendar.dateComponents([.year, .month, .day], from: game.start)
    }
}
