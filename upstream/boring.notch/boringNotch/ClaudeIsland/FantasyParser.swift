//
//  FantasyParser.swift
//  boringNotch
//
//  kxisland: reads the answers of ESPN's fantasy servers. Fields come and go,
//  so everything is optional and an entry that makes no sense is left out; an
//  answer without its main parts is an error instead of an empty league. The
//  points are always ESPN's own, never added up here from the players;
//  what is in progress today is the difference of ESPN's two totals. Members
//  and owners are looked at only to find the user's team and are not kept.
//  Foundation only (see tools/dev/fantasy-tests).
//

import Foundation

private typealias JSON = [String: Any]

enum FantasyParser {
    // MARK: Leagues

    /// Basketball only; of each league the newest season.
    static func leagues(_ data: Data) throws -> [FantasyLeagueRef] {
        guard let preferences = try object(data)["preferences"] as? [Any] else { throw FantasyError.unreadable }
        var leagues: [FantasyLeagueRef] = []
        for preference in preferences {
            guard let entry = ((preference as? JSON)?["metaData"] as? JSON)?["entry"] as? JSON, int(entry["gameId"]) == 3,
                  let group = list(entry["groups"]).first(where: { int($0["groupId"]) != nil }),
                  let id = int(group["groupId"]), let season = int(entry["seasonId"]) else { continue }
            let league = FantasyLeagueRef(leagueID: id, season: season, teamID: int(entry["entryId"]), name: text(group["groupName"]) ?? "")
            if let known = leagues.firstIndex(where: { $0.leagueID == id }) {
                if leagues[known].season < season { leagues[known] = league }
            } else {
                leagues.append(league)
            }
        }
        return leagues
    }

    /// Without braces and percent signs: "{A-1}", "%7BA-1%7D" and "A-1" are the same person.
    static func bareSWID(_ swid: String) -> String {
        (swid.removingPercentEncoding ?? swid).trimmingCharacters(in: CharacterSet(charactersIn: "{} \n"))
    }

    static func isSamePerson(_ a: String, _ b: String) -> Bool {
        bareSWID(a).caseInsensitiveCompare(bareSWID(b)) == .orderedSame
    }

    // MARK: Board

    static func board(_ data: Data, league: FantasyLeagueRef, swid: String) throws -> FantasyBoard {
        let root = try object(data)
        let rows = list(root["teams"]).filter { int($0["id"]) != nil }
        guard let status = root["status"] as? JSON, let round = int(status["currentMatchupPeriod"]),
              let day = int(root["scoringPeriodId"]) ?? int(status["latestScoringPeriod"]), !rows.isEmpty else { throw FantasyError.unreadable }
        let settings = root["settings"] as? JSON
        let type = text((settings?["scoringSettings"] as? JSON)?["scoringType"]) ?? ""

        var teams = rows.compactMap(team)
        // Before the first matchup is decided the seeds are only an order.
        let isDecided = teams.compactMap(\.record).contains { $0.wins + $0.losses + $0.ties > 0 }
        if !isDecided { for index in teams.indices { teams[index].rank = nil } }
        let mine = rows.first { row in
            // A co-manager is among the owners.
            ((row["owners"] as? [Any] ?? []) + [row["primaryOwner"] as Any]).contains { ($0 as? String).map { isSamePerson($0, swid) } ?? false }
        }
        return FantasyBoard(
            leagueID: league.leagueID, season: league.season, name: text(settings?["name"]) ?? league.name,
            format: type == "H2H_POINTS" ? .headToHeadPoints : .other(type), round: round, day: day, teams: teams,
            matchups: current(root, round: round).compactMap { matchup($0, today: day) },
            myTeamID: mine.flatMap { int($0["id"]) } ?? teams.first { $0.id == league.teamID }?.id
        )
    }

    private static func team(_ row: JSON) -> FantasyTeam? {
        guard let id = int(row["id"]) else { return nil }
        let abbreviation = text(row["abbrev"]) ?? ""
        // Older answers have the name in two parts.
        let parts = [row["location"], row["nickname"]].compactMap(text).joined(separator: " ")
        let overall = (row["record"] as? JSON)?["overall"] as? JSON
        return FantasyTeam(
            id: id, name: text(row["name"]) ?? (parts.isEmpty ? abbreviation : parts), abbreviation: abbreviation,
            record: overall.map {
                .init(wins: int($0["wins"]) ?? 0, losses: int($0["losses"]) ?? 0, ties: int($0["ties"]) ?? 0, pointsFor: number($0["pointsFor"]) ?? 0)
            },
            rank: int(row["playoffSeed"]).flatMap { $0 > 0 ? $0 : nil }
        )
    }

    /// This round's rows, also when ESPN ignored the filter and sent the season.
    private static func current(_ root: JSON, round: Int?) -> [JSON] {
        list(root["schedule"]).filter { round == nil || int($0["matchupPeriodId"]) == round }
    }

    private static func matchup(_ row: JSON, today: Int) -> FantasyMatchup? {
        // With a bye one side is missing, either one.
        let sides = [row["home"], row["away"]].compactMap { side($0, today: today) }
        guard let id = int(row["id"]), let home = sides.first else { return nil }
        let tier = text(row["playoffTierType"])
        return FantasyMatchup(id: id, home: home, away: sides.dropFirst().first, isPlayoff: tier != nil && tier != "NONE")
    }

    private static func side(_ value: Any?, today: Int) -> FantasyMatchup.Side? {
        guard let side = value as? JSON, let id = int(side["teamId"]) else { return nil }
        var days: [Int: Double] = [:]
        for (day, points) in side["pointsByScoringPeriod"] as? JSON ?? [:] {
            if let day = Int(day), let points = number(points) { days[day] = points }
        }
        let live = number(side["totalPointsLive"]), settled = number(side["totalPoints"])
        if let live, let settled, let points = inProgress(live: live, settled: settled, days: days, adjustment: number(side["adjustment"]) ?? 0) {
            days[today] = (((days[today] ?? 0) + points) * 1000).rounded() / 1000
        }
        // A live total below the settled one is an old one here too.
        return .init(teamID: id, points: [live, settled].compactMap { $0 }.max() ?? 0, days: days)
    }

    /// What the live total has and the days do not. Only while the days make up
    /// the settled total, with or without the manager's adjustment: otherwise
    /// today may have moved already, and would count twice. A live total below
    /// the settled one is taken for an old one.
    private static func inProgress(live: Double, settled: Double, days: [Int: Double], adjustment: Double) -> Double? {
        let rest = settled - days.values.reduce(0, +)
        guard live - settled > 0.001, min(abs(rest), abs(rest - adjustment)) < 0.001 else { return nil }
        return live - settled
    }

    // MARK: Players

    static func rosters(_ data: Data, day: Int) throws -> [Int: FantasyRoster] {
        let root = try object(data)
        guard root["schedule"] is [Any] else { throw FantasyError.unreadable }
        var rosters: [Int: FantasyRoster] = [:]
        func add(_ id: Int, today: [FantasyPlayer], round: [FantasyPlayer]) {
            rosters[id] = FantasyRoster(
                teamID: id, day: day,
                today: today.enumerated().sorted { (order($0.element.slot), $0.offset) < (order($1.element.slot), $1.offset) }.map(\.element),
                round: round.sorted { $0.points == $1.points ? $0.name < $1.name : $0.points > $1.points }
            )
        }
        // The matchups have the players from the league's first day on; before
        // that, and for a team without a matchup, only the list of teams does.
        for team in list(root["teams"]) {
            if let id = int(team["id"]) { add(id, today: players(team["roster"], day: day, hasSlots: true, isTeamList: true), round: []) }
        }
        for row in current(root, round: int((root["status"] as? JSON)?["currentMatchupPeriod"])) {
            for side in [row["home"], row["away"]].compactMap({ $0 as? JSON }) {
                guard let id = int(side["teamId"]) else { continue }
                let today = players(side["rosterForCurrentScoringPeriod"], day: day, hasSlots: true)
                let round = players(side["rosterForMatchupPeriod"], day: 0, hasSlots: false)
                add(id, today: today.isEmpty ? rosters[id]?.today ?? [] : today, round: round)
            }
        }
        return rosters
    }

    /// PG to F, places this version does not know, UTIL, bench, injured.
    private static func order(_ slot: FantasySlot?) -> Int {
        switch slot?.id {
        case let id? where (0...6).contains(id): return id
        case 11: return 8
        case FantasySlot.bench.id: return 9
        case FantasySlot.injured.id: return 10
        default: return 7
        }
    }

    /// `day` is the number the stats are filed under: 0 for a whole round,
    /// where `lineupSlotId` is 0 for everybody and means nothing. In the list
    /// of teams `appliedStatTotal` is of the player's last game, whenever that
    /// was: there the points are the ones filed under the day.
    private static func players(_ roster: Any?, day: Int, hasSlots: Bool, isTeamList: Bool = false) -> [FantasyPlayer] {
        list((roster as? JSON)?["entries"]).compactMap { entry in
            guard let pool = entry["playerPoolEntry"] as? JSON, let player = pool["player"] as? JSON,
                  let id = int(entry["playerId"]) ?? int(pool["id"]) ?? int(player["id"]), let name = text(player["fullName"]) else { return nil }
            let injury = text(player["injuryStatus"])
            return FantasyPlayer(
                id: id, name: name, slot: hasSlots ? int(entry["lineupSlotId"]).map(FantasySlot.init) : nil,
                points: isTeamList ? games(player["stats"], day: day).reduce(0) { $0 + (number($1["appliedTotal"]) ?? 0) } : number(pool["appliedStatTotal"]) ?? 0,
                injury: injury == "ACTIVE" || injury == "NORMAL" ? nil : injury,
                line: line(player["stats"], day: day)
            )
        }
    }

    /// Only what really happened (source 0; 1 is a projection), of this day
    /// alone (split 5; season totals are filed under day 0 too). Two games on
    /// a day are two entries.
    private static func games(_ stats: Any?, day: Int) -> [JSON] {
        list(stats).filter { int($0["scoringPeriodId"]) == day && int($0["statSourceId"]) == 0 && (int($0["statSplitTypeId"]) ?? 5) == 5 }
    }

    private static func line(_ stats: Any?, day: Int) -> FantasyPlayer.Line? {
        let games = games(stats, day: day).compactMap { $0["stats"] as? JSON }.filter { !$0.isEmpty }
        guard !games.isEmpty else { return nil }
        func sum(_ id: Int) -> Int { games.reduce(0) { $0 + (int($1[String(id)]) ?? 0) } }
        return .init(points: sum(0), rebounds: sum(6), assists: sum(3), steals: sum(2), blocks: sum(1), turnovers: sum(11),
                     fieldGoals: sum(13), fieldGoalAttempts: sum(14), freeThrows: sum(15), freeThrowAttempts: sum(16), threes: sum(17))
    }

    // MARK: NBA schedule

    /// In order. A game whose time is not set yet has a made-up one: left out.
    static func gameStarts(_ data: Data) throws -> [Date] {
        guard let settings = try object(data)["settings"] as? JSON, settings["proTeams"] is [Any] else { throw FantasyError.unreadable }
        // Each game is listed under both teams.
        var starts: [Int: Date] = [:]
        for team in list(settings["proTeams"]) {
            for game in (team["proGamesByScoringPeriod"] as? JSON ?? [:]).values.flatMap(list) where game["startTimeTBD"] as? Bool != true {
                if let id = int(game["id"]), let time = number(game["date"]) { starts[id] = Date(timeIntervalSince1970: time / 1000) }
            }
        }
        return starts.values.sorted()
    }

    // MARK: Values

    private static func object(_ data: Data) throws -> JSON {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? JSON else { throw FantasyError.unreadable }
        return root
    }

    /// The readable entries of a list.
    private static func list(_ value: Any?) -> [JSON] { (value as? [Any] ?? []).compactMap { $0 as? JSON } }

    private static func text(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    /// Whole numbers come as 7 or 7.0. Nil for what no field can hold, so that
    /// turning it into an Int is always safe.
    private static func number(_ value: Any?) -> Double? {
        guard let number = (value as? NSNumber)?.doubleValue, number.isFinite, abs(number) < 1e15 else { return nil }
        return number
    }

    private static func int(_ value: Any?) -> Int? { number(value).map { Int($0) } }
}
