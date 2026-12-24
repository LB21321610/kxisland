//
//  SportsRules.swift
//  boringNotch
//
//  kxisland: the decisions about scores, without any state or view: which games
//  are today's, their order, which one the closed notch shows, when to ask
//  again, and what counts as news. Foundation only, so it can be tested.
//

import Foundation

/// The game picked with "Show in notch". Kept across relaunches with what was
/// known of it, so it can be found again on its day.
struct SportsPick: Codable, Equatable, Sendable {
    var game: SportsGame
}

enum SportsRules {
    /// A game that began this long ago may still be running (or have just ended).
    static let lateGame: TimeInterval = 6 * 3600
    /// Still "live" this long after its start: the source forgot it.
    static let longestGame: TimeInterval = 24 * 3600
    /// The final score stays in the closed notch this long.
    static let closedLinger: TimeInterval = 10 * 60
    /// A live score older than this is marked as old...
    static let staleAfter: TimeInterval = 60
    /// ...and from here no longer shown in the closed notch.
    static let closedDropAfter: TimeInterval = 20 * 60
    /// Two looks at a game further apart than this (asleep, offline, just
    /// started) are not compared: what happened between them is not news.
    static let maximumGap: TimeInterval = 75

    /// Whether what changed since the last look, `gap` ago, is news. A game
    /// that is late or has no start time is asked about less often (`delay`),
    /// so its start may be that much older.
    static func isComparable(_ last: SportsGame, gap: TimeInterval) -> Bool {
        guard last.state == .scheduled else { return gap <= maximumGap }
        return gap <= (last.hasTime ? lateStartInterval : noTimeInterval) + maximumGap
    }

    // MARK: One game, two sources

    /// Starts further apart than this are two games (a doubleheader's are about
    /// three hours apart).
    static let sameStart: TimeInterval = 2 * 3600

    /// Each source numbers games its own way. A game keeps the ID it is already
    /// known by, so what the user picked, hid or opened stays with it when the
    /// source changes. A team plays once at a time: one shared team is enough.
    /// Two numbers of the same source are always two games.
    static func keepingIDs(_ games: [SportsGame], known: [SportsGame], pick: SportsGame?) -> [SportsGame] {
        var index: [String: [SportsGame]] = [:]
        for game in (pick.map { [$0] } ?? []) + known {
            for key in teamKeys(game) { index[key, default: []].append(game) }
        }
        return games.map { game in
            let same = teamKeys(game).flatMap { index[$0] ?? [] }.filter {
                abs($0.start.timeIntervalSince(game.start)) < sameStart && ($0.id == game.id || isTencentID($0.id) != isTencentID(game.id))
            }
            let id = same.first { $0.id == pick?.id }?.id ?? (same.contains { $0.id == game.id } ? game.id : same.first?.id)
            guard let id, id != game.id else { return game }
            var game = game
            game.id = id
            return game
        }
    }

    private static func teamKeys(_ game: SportsGame) -> [String] {
        guard game.league.style == .teams, game.sides.count == 2 else { return [] }
        return game.sides.filter { !$0.id.hasPrefix("qq:") && !isUndecided($0) }.map { "\(game.leagueID)|\($0.id)" }
    }

    /// Who numbered the game: its `source` is only who answered last.
    private static func isTencentID(_ id: String) -> Bool { id.contains("#qq:") }

    /// ESPN's "TBD": -1 and -2 in every such game, another number in football.
    private static func isUndecided(_ side: SportsSide) -> Bool { side.id.hasPrefix("-") || side.abbreviation == "TBD" }

    // MARK: What each sport reports

    /// Few enough scores to report each one.
    static func reportsScores(_ sport: String) -> Bool {
        ["soccer", "hockey", "football", "baseball", "field-hockey", "rugby", "rugby-league"].contains(sport)
    }

    /// Baseball has nine innings and cricket's breaks are not ends of play.
    static func reportsPeriods(_ sport: String) -> Bool { sport != "baseball" && sport != "cricket" }

    /// Players' sports have no alerts for now.
    static func hasAlerts(_ game: SportsGame) -> Bool { game.league.style == .teams }

    // MARK: Today

    /// `endedAt` is when the app saw it end: the only way to know when a game
    /// of several days (a cricket Test) without a last day was over.
    static func isToday(_ game: SportsGame, now: Date, timeZone: TimeZone, endedAt: Date? = nil) -> Bool {
        if game.isLive { return true }
        let calendar = SportsCalendar.local(timeZone)
        let today = calendar.dateComponents([.year, .month, .day], from: now)
        if SportsCalendar.localDay(of: game, timeZone: timeZone) == today { return true }
        if let end = game.end, game.start <= now, now <= end.addingTimeInterval(24 * 3600), !game.isOver { return true }
        guard game.state == .final, game.start <= now else { return false }
        if let end = game.end {
            // Its last day here, or where it is played: Sunday evening there is
            // Monday in Shanghai. Without a time, `end` is midnight Eastern.
            let calendar = game.hasTime ? calendar : SportsCalendar.source
            if calendar.dateComponents([.year, .month, .day], from: end) == today { return true }
            if !game.hasTime, end <= now, now < end.addingTimeInterval(24 * 3600) { return true }
        }
        if let endedAt, runsForDays(game, endedAt: endedAt), now.timeIntervalSince(endedAt) < lateGame { return true }
        return game.hasTime && now.timeIntervalSince(game.start) < lateGame
    }

    /// Whether a game that was over at `endedAt` had begun on an earlier day,
    /// and not just late in the evening.
    static func runsForDays(_ game: SportsGame, endedAt: Date) -> Bool {
        endedAt.timeIntervalSince(game.start) >= longestGame
    }

    /// Followed teams first (in the user's order), then live, coming, over.
    static func sorted(_ games: [SportsGame], teams: [SportsTeam]) -> [SportsGame] {
        func team(_ game: SportsGame) -> Int { teams.firstIndex { $0.plays(in: game) } ?? teams.count }
        func phase(_ game: SportsGame) -> Int {
            switch game.state {
            case .live: return 0
            case .scheduled: return 1
            case .final: return 2
            case .postponed, .cancelled: return 3
            }
        }
        return games.map { (game: $0, team: team($0), phase: phase($0)) }.sorted { a, b in
            if a.team != b.team { return a.team < b.team }
            if a.phase != b.phase { return a.phase < b.phase }
            // The game that ended last is the more interesting one.
            if a.game.start != b.game.start { return a.phase == 2 ? a.game.start > b.game.start : a.game.start < b.game.start }
            return a.game.id < b.game.id
        }.map(\.game)
    }

    // MARK: Closed notch

    /// Live, or over for less than ten minutes while the app watched it end.
    static func showsClosed(_ game: SportsGame, finishedAt: [String: Date], now: Date) -> Bool {
        guard game.canShowClosed else { return false }
        if game.isLive { return true }
        guard game.state == .final, let finished = finishedAt[game.id] else { return false }
        return now.timeIntervalSince(finished) < closedLinger
    }

    /// The picked game first, then the followed teams in the user's order.
    static func closedGame(_ games: [SportsGame], pick: String?, teams: [SportsTeam], hidden: Set<String>,
                           finishedAt: [String: Date], now: Date) -> SportsGame? {
        let candidates = games.filter { showsClosed($0, finishedAt: finishedAt, now: now) }
        if let pick, let game = candidates.first(where: { $0.id == pick }) { return game }
        for team in teams {
            let own = candidates.filter { team.plays(in: $0) && !hidden.contains($0.id) }
            if let game = own.min(by: { ($0.isLive ? 0 : 1, $0.start) < ($1.isLive ? 0 : 1, $1.start) }) { return game }
        }
        return nil
    }

    enum ClosedChoice: Equatable {
        /// Shown now, or will be once it starts.
        case on
        case off
    }

    /// What the "Show in notch" button says for a game.
    static func closedChoice(_ game: SportsGame, pick: SportsGame?, teams: [SportsTeam], hidden: Set<String>, shown: String?) -> ClosedChoice {
        if pick?.id == game.id { return .on }
        guard teams.contains(where: { $0.plays(in: game) }), !hidden.contains(game.id) else { return .off }
        // Live but not the one shown: pressing the button brings it forward.
        if game.isLive { return shown == game.id ? .on : .off }
        return pick?.isLive == true ? .off : .on
    }

    // MARK: Asking again

    static let liveInterval: TimeInterval = 10
    static let largeLiveInterval: TimeInterval = 30
    /// Unpacked; NBA days are around 60 KB, all of college basketball over 1 MB.
    static let largeAnswer = 600_000
    static let beforeStart: TimeInterval = 60
    /// A game more than half an hour late, and one without a start time.
    static let lateStartInterval: TimeInterval = 5 * 60
    static let noTimeInterval: TimeInterval = 30 * 60
    static let quietInterval: TimeInterval = 3 * 3600
    static let teamInterval: TimeInterval = 4 * 3600

    /// Seconds until a league's day is worth another request, judged by the
    /// games that matter (`games` holds only those).
    static func delay(_ games: [SportsGame], bytes: Int, isOnScreen: Bool, now: Date) -> TimeInterval {
        let live = bytes >= largeAnswer ? largeLiveInterval : liveInterval
        if games.contains(where: { $0.isLive && $0.pause != .delayed }) { return live }
        var delays: [TimeInterval] = [quietInterval]
        if games.contains(where: \.isLive) { delays.append(60) } // rain delay
        for game in games where game.state == .scheduled {
            guard game.hasTime else {
                delays.append(noTimeInterval)
                continue
            }
            let wait = game.start.timeIntervalSince(now) - beforeStart
            if wait > 0 {
                delays.append(max(wait, live))
            } else {
                // Due any moment; a long delay is asked about less often.
                delays.append(now.timeIntervalSince(game.start) < 30 * 60 ? max(20, live) : lateStartInterval)
            }
        }
        let next = delays.min() ?? quietInterval
        // Start times move: look now and then while someone is looking.
        return isOnScreen && games.contains(where: { $0.state == .scheduled }) ? min(next, 30 * 60) : next
    }

    /// When a page answered at `answeredAt` is worth another request. `ids` are
    /// the games that matter on it, nil means all. Judged as of the answer, so a
    /// game that starts to matter later gets the time it would have had then.
    static func due(answeredAt: Date, games: [SportsGame], ids: Set<String>?, bytes: Int, isOnScreen: Bool) -> Date {
        let matter = ids.map { ids in games.filter { ids.contains($0.id) } } ?? games
        return answeredAt.addingTimeInterval(delay(matter, bytes: bytes, isOnScreen: isOnScreen, now: answeredAt))
    }

    /// A live game on a page of an earlier day is followed to its end, but not
    /// one the source forgot to close.
    static func mayStillRun(_ game: SportsGame, now: Date) -> Bool {
        game.isLive && now.timeIntervalSince(game.start) < longestGame
    }

    /// Whether every game of an earlier day's page is on a later one too: a
    /// tournament answers the same for each of its days, a fight night or a
    /// race only for its last. An empty page says nothing.
    static func repeats(_ page: [SportsGame], in later: [SportsGame]) -> Bool {
        !page.isEmpty && Set(page.map(\.id)).isSubset(of: later.map(\.id))
    }

    /// Failures in a row. Without a connection nothing is sent, so that does
    /// not add up: the score is back soon after the network is.
    static func failures(_ count: Int, after error: SportsClientError) -> Int {
        if case .offline = error { return 1 }
        return count + 1
    }

    /// 20 s, 40 s, ... 5 min; longer when told to slow down.
    static func retryDelay(failures: Int, limited: Bool) -> TimeInterval {
        let delay = min(10 * pow(2, Double(max(1, min(failures, 10)))), 5 * 60)
        return limited ? max(delay, 5 * 60) : delay
    }
}

// MARK: - News

struct SportsNews: Equatable, Sendable {
    /// In rising order: the highest is the one named.
    enum Kind: Equatable, Sendable {
        case start
        /// The side that scored; nil when both did between two looks.
        case score(side: Int?)
        case periodEnd(Int)
        case final

        var rank: Int {
            switch self {
            case .start: return 0
            case .score: return 1
            case .periodEnd: return 2
            case .final: return 3
            }
        }
    }

    let kind: Kind
    let game: SportsGame
}

/// What was already reported, by game; saved, so nothing comes twice.
struct SportsMarks: Equatable {
    /// The same score again within this time is the source repeating itself
    /// (an older copy in between), not a new goal after a cancelled one.
    static let scoreEcho: TimeInterval = 120
    static let keep: TimeInterval = 3 * 86400

    var entries: [String: Double]

    init(_ entries: [String: Double] = [:]) { self.entries = entries }

    mutating func prune(_ now: Date) {
        entries = entries.filter { now.timeIntervalSince1970 - $0.value < Self.keep }
    }

    fileprivate static func key(_ kind: SportsNews.Kind, _ game: SportsGame) -> String {
        switch kind {
        case .start: return "\(game.id)|start"
        case .score: return "\(game.id)|" + game.sides.map { $0.score ?? "" }.joined(separator: "-")
        case let .periodEnd(period): return "\(game.id)|p\(period)"
        case .final: return "\(game.id)|final"
        }
    }

    fileprivate func has(_ kind: SportsNews.Kind, _ game: SportsGame, now: Date) -> Bool {
        guard let time = entries[Self.key(kind, game)] else { return false }
        if case .score = kind { return now.timeIntervalSince1970 - time < Self.scoreEcho }
        return true
    }

    /// Everything that changed between two looks, as one piece of news; nil
    /// when nothing worth telling did. Marks it as told.
    mutating func news(from old: SportsGame, to new: SportsGame, now: Date) -> SportsNews? {
        guard new.state == .live || new.state == .final, old.state != .final else { return nil }
        var kinds: [SportsNews.Kind] = []
        if old.state == .scheduled, new.isLive, new.period <= 1 { kinds.append(.start) }
        if SportsRules.reportsScores(new.sport), new.sides.count == 2, old.sides.count == 2 {
            let changes = (0..<2).map { (new.sides[$0].points ?? 0) - (old.sides[$0].points ?? 0) }
            // Taken back (video review): the number changes, nothing is told.
            if changes.allSatisfy({ $0 >= 0 }), changes.contains(where: { $0 > 0 }) {
                kinds.append(.score(side: changes.allSatisfy { $0 > 0 } ? nil : changes.firstIndex { $0 > 0 }))
            }
        }
        if new.isLive, SportsRules.reportsPeriods(new.sport) {
            let ended = { (game: SportsGame) in game.pause == .halftime || game.pause == .endOfPeriod ? max(game.period, 1) : game.period - 1 }
            // The last period with a winner is the end of the game: ESPN says so
            // half a minute later, and that is the one to tell.
            let isOver = ended(new) >= SportsText.regulation(new) && new.sides.count == 2 && new.sides[0].points != new.sides[1].points
            if ended(new) > max(ended(old), 0), !isOver { kinds.append(.periodEnd(ended(new))) }
        }
        if new.state == .final { kinds.append(.final) }

        let fresh = kinds.filter { !has($0, new, now: now) }
        for kind in kinds { entries[Self.key(kind, new)] = now.timeIntervalSince1970 }
        return fresh.max { $0.rank < $1.rank }.map { SportsNews(kind: $0, game: new) }
    }
}
