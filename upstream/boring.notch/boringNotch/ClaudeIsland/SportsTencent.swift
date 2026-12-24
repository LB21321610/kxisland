//
//  SportsTencent.swift
//  boringNotch
//
//  kxisland: the only file that knows Tencent Sports' web interface. Like
//  ESPN's it is not a public API. It gives scores and the period, but no clock
//  (seen empty in live games), no periods' scores and no plays. Its teams have
//  their own numbers; sports-tencent.json says which ESPN team each one is, so
//  followed teams, picked games and alerts work the same with both sources.
//  Foundation only (tested on saved answers).
//

import Foundation

/// sports-tencent.json, written by tools/dev/sports-teams.py.
struct SportsTencentTable: Decodable, Sendable {
    struct League: Decodable, Sendable {
        /// Tencent's number for the competition.
        let column: String
        /// Hosts on the left; visitors in the North American leagues.
        let hostLeft: Bool
        /// ESPN's numbers of the league's teams.
        let teams: [String]
    }

    let leagues: [String: League]
    /// League, or "soccer" for all of its competitions -> Tencent's number ->
    /// ESPN's number, short name, name and two colours.
    let teams: [String: [String: [String]]]

    static let shared: SportsTencentTable? = {
        guard let url = Bundle.main.url(forResource: "sports-tencent", withExtension: "json"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SportsTencentTable.self, from: data)
    }()

    static func family(_ league: SportsLeague) -> String { league.sport == "soccer" ? "soccer" : league.id }

    /// Nil for a team that is not in the list, or an entry without all parts.
    func team(_ number: String, league: SportsLeague) -> SportsTeam? {
        teams[Self.family(league)]?[number].flatMap { Self.team($0, league: league) }
    }

    func teams(_ league: SportsLeague) -> [SportsTeam] {
        guard let ids = leagues[league.id].map({ Set($0.teams) }), let all = teams[Self.family(league)] else { return [] }
        return all.values.compactMap { Self.team($0, league: league) }.filter { ids.contains($0.teamID) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func team(_ parts: [String], league: SportsLeague) -> SportsTeam? {
        guard parts.count == 5 else { return nil }
        return SportsTeam(leagueID: league.id, teamID: parts[0], abbreviation: parts[1], name: parts[2], colour: SportsColour.visible(parts[3], parts[4]))
    }
}

enum SportsTencent {
    private static let base = "https://matchweb.sports.qq.com/matchUnion/list"
    /// A club's cup games are in these.
    private static let cups = ["soccer/uefa.champions", "soccer/uefa.europa", "soccer/afc.champions"]

    // MARK: Requests

    private static func covered(_ ids: [String]) -> [SportsLeague] {
        var seen = Set<String>()
        return ids.filter { SportsTencentTable.shared?.leagues[$0] != nil && seen.insert($0).inserted }.map(SportsCatalog.league)
    }

    /// What to ask for a league; for ESPN's page of all competitions of a
    /// sport, those the followed teams play in. Empty when Tencent has none, or
    /// lacks one of those: its answer would look like a day without that team.
    static func leagues(for league: SportsLeague, teams: [SportsTeam]) -> [SportsLeague] {
        guard league.slug == "all" else { return covered([league.id]) }
        let own = teams.map(\.leagueID).filter { $0.hasPrefix("\(league.sport)/") }
        guard own.allSatisfy({ !covered([$0]).isEmpty }) else { return [] }
        return covered(own + (league.sport == "soccer" ? cups : []))
    }

    static func leagues(for team: SportsTeam) -> [SportsLeague] {
        guard !covered([team.leagueID]).isEmpty else { return [] }
        return covered([team.leagueID] + (team.leagueID.hasPrefix("soccer/") ? cups : []))
    }

    static func teams(_ league: SportsLeague) -> [SportsTeam] { SportsTencentTable.shared?.teams(league) ?? [] }

    static func url(_ column: String, from: Date, to: Date) -> URL? {
        var components = URLComponents(string: base)
        components?.queryItems = [
            URLQueryItem(name: "startTime", value: day(from)), URLQueryItem(name: "endTime", value: day(to)),
            URLQueryItem(name: "columnId", value: column), URLQueryItem(name: "index", value: "1"),
        ]
        return components?.url
    }

    /// The games of one of ESPN's days (`SportsCalendar.sourceDay`), so both
    /// sources fill the same page.
    static func scoreboard(_ leagues: [SportsLeague], day: String) async -> Result<SportsClient.Answer<[SportsGame]>, SportsClientError> {
        guard let start = SportsCalendar.date(sourceDay: day), let end = SportsCalendar.source.date(byAdding: .day, value: 1, to: start) else { return .failure(.unreadable) }
        return await games(leagues, from: start, to: end.addingTimeInterval(-1)).map { answer in
            .init(value: answer.value.filter { $0.start >= start && $0.start < end }, bytes: answer.bytes, host: .tencent)
        }
    }

    static func nextGame(_ team: SportsTeam, in leagues: [SportsLeague]) async -> Result<SportsClient.Answer<SportsGame?>, SportsClientError> {
        let now = Date()
        return await games(leagues, from: now.addingTimeInterval(-SportsRules.lateGame), to: now.addingTimeInterval(30 * 86400)).map { answer in
            .init(value: answer.value.filter { !$0.isOver && team.plays(in: $0) }.min { $0.start < $1.start }, bytes: answer.bytes, host: .tencent)
        }
    }

    /// All or nothing: a league left out would look like a day without games.
    private static func games(_ leagues: [SportsLeague], from: Date, to: Date) async -> Result<SportsClient.Answer<[SportsGame]>, SportsClientError> {
        guard let table = SportsTencentTable.shared else { return .failure(.unreadable) }
        var games: [SportsGame] = []
        var bytes = 0
        for league in leagues {
            guard let column = table.leagues[league.id]?.column else { continue }
            switch await SportsClient.get(url(column, from: from, to: to), host: .tencent, { try SportsTencentParser.games($0, league: league, table: table) }) {
            case let .success(answer):
                games += answer.value
                bytes += answer.bytes
            case let .failure(error): return .failure(error)
            }
        }
        return .success(.init(value: games, bytes: bytes, host: .tencent))
    }

    // MARK: Time

    /// Everything there is in Beijing time.
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return calendar
    }()

    private static func day(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

enum SportsTencentParser {
    private typealias JSON = [String: Any]

    static func games(_ data: Data, league: SportsLeague, table: SportsTencentTable) throws -> [SportsGame] {
        guard let entry = table.leagues[league.id], let root = try? JSONSerialization.jsonObject(with: data) as? JSON,
              (root["code"] as? NSNumber)?.intValue == 0, let days = root["data"] as? JSON else { throw SportsClientError.unreadable }
        // The page also lists replays and shows, under another number.
        let list = days.values.flatMap { $0 as? [JSON] ?? [] }.filter { text($0["competitionId"]) == entry.column }
        let games = list.compactMap { game($0, league: league, entry: entry, table: table) }
        if games.isEmpty, !list.isEmpty, list.contains(where: { text($0["matchPeriod"]) != "6" }) { throw SportsClientError.unreadable }
        return games.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    private static func game(_ json: JSON, league: SportsLeague, entry: SportsTencentTable.League, table: SportsTencentTable) -> SportsGame? {
        guard let id = text(json["mid"]), let start = date(json["startTime"]), let state = state(text(json["matchPeriod"])),
              let left = side(json, "left", league: league, table: table, state: state),
              let right = side(json, "right", league: league, table: table, state: state) else { return nil }
        var game = SportsGame(id: "\(league.id)#qq:\(id)", leagueID: league.id, eventID: id, start: start, state: state)
        game.source = .tencent
        // Hosts first in football, visitors first in North America, as with ESPN.
        game.sides = entry.hostLeft == (league.sport == "soccer") ? [left, right] : [right, left]
        if league.id == "basketball/mens-college-basketball" { game.regulation = 2 }
        let words = text(json["quarter"]) ?? ""
        if state == .live {
            readPeriod(words, into: &game)
            game.clock = clock(text(json["quarterTime"]), sport: league.sport)
        }
        if state == .final {
            if league.sport == "soccer", text(json["isShootOut"]) == "1" {
                game.detail = "Pens"
            } else if words.contains("加时") {
                let extra = number(in: words) ?? 1
                game.detail = extra > 1 ? "Final/\(extra)OT" : "Final/OT"
            }
            if let a = game.sides[0].points, let b = game.sides[1].points, a != b { game.sides[a > b ? 0 : 1].isWinner = true }
        }
        return game
    }

    /// Nil for a state this version does not know (or "to be decided"): left out.
    private static func state(_ value: String?) -> SportsGame.State? {
        switch value {
        case "0": return .scheduled
        case "1": return .live
        case "2": return .final
        case "3": return .postponed
        case "5": return .cancelled
        default: return nil
        }
    }

    private static func side(_ json: JSON, _ place: String, league: SportsLeague, table: SportsTencentTable, state: SportsGame.State) -> SportsSide? {
        guard let number = text(json["\(place)Id"]), number != "0", let name = text(json["\(place)Name"]) else { return nil }
        var side: SportsSide
        if let team = table.team(number, league: league) {
            side = SportsSide(id: team.teamID, abbreviation: team.abbreviation, name: team.name, colour: team.colour)
        } else {
            // Its own name is all there is; the number must not pass for ESPN's.
            side = SportsSide(id: "qq:\(number)", abbreviation: String(name.prefix(4)), name: name)
        }
        if state == .live || state == .final {
            side.score = text(json["\(place)Goal"])
            if text(json["isShootOut"]) == "1" {
                side.shootout = text(json[place == "left" ? "homeShootOutGoal" : "awayShootOutGoal"]).flatMap { Int($0) }
            }
        }
        return side
    }

    // MARK: Periods

    /// "第3节", "上半场", "加时1", "中场休息". Words it does not know leave the
    /// period open: the game then just reads "In progress".
    private static func readPeriod(_ words: String, into game: inout SportsGame) {
        let regular = SportsText.regulation(game)
        if words.contains("中场") || words.contains("半场结束") || words.contains("半场休息") {
            game.period = max(1, regular / 2)
            game.pause = .halftime
            return
        }
        if words.contains("点球") {
            game.period = regular + 3
        } else if words.contains("加时") {
            game.period = regular + (number(in: words) ?? 1)
        } else if words.contains("上半场") {
            game.period = 1
        } else if words.contains("下半场") {
            game.period = 2
        } else if let number = number(in: words) {
            game.period = number
        }
        if game.sport == "baseball", let half = ["上": "Top", "下": "Bot"].first(where: { words.contains($0.key) })?.value { game.detail = half }
        if game.period > 0, words.contains("结束") || words.contains("休息") { game.pause = .endOfPeriod }
    }

    /// "第3节" -> 3, "第三节" -> 3.
    private static func number(in words: String) -> Int? {
        if let digits = words.split(whereSeparator: { !("0"..."9").contains($0) }).first { return Int(digits) }
        return words.compactMap { "一二三四五六七八九".firstIndex(of: $0).map { "一二三四五六七八九".distance(from: "一二三四五六七八九".startIndex, to: $0) + 1 } }.first
    }

    /// Empty so far in every live game seen; read in case it comes.
    private static func clock(_ value: String?, sport: String) -> String? {
        guard let value, value.contains(where: { ("1"..."9").contains($0) }) else { return nil }
        guard sport == "soccer" else { return value.hasPrefix("0") && value.count == 5 ? String(value.dropFirst()) : value }
        let minutes = value.prefix { $0.isNumber || $0 == "+" }
        return minutes.isEmpty ? nil : "\(minutes)'"
    }

    // MARK: Values

    private static func text(_ value: Any?) -> String? {
        if let text = value as? String { return text.isEmpty ? nil : text }
        return (value as? NSNumber)?.stringValue
    }

    /// "2026-12-24 08:00:00" in Beijing.
    static func date(_ value: Any?) -> Date? {
        let parts = (value as? String ?? "").split { !$0.isNumber }.compactMap { Int($0) }
        guard parts.count == 6 else { return nil }
        return SportsTencent.calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: parts[3], minute: parts[4], second: parts[5]))
    }
}
