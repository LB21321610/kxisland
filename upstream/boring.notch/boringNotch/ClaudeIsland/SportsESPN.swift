//
//  SportsESPN.swift
//  boringNotch
//
//  kxisland: the only file that knows ESPN's web interface. It is not a public
//  API: fields come and go, so everything is read as optional, an event that
//  makes no sense is left out, and an answer with no readable event at all is
//  an error instead of an empty day. Foundation only (tested on saved answers).
//
//  Requests carry a generic client name, no cookies and nothing about the user.
//

import Foundation

enum SportsClientError: Error, Equatable {
    case network(String)
    /// No connection at all: nothing was sent.
    case offline(String)
    case http(Int)
    /// Answered, but not in a form this version understands.
    case unreadable
    /// The app no longer wanted the answer.
    case cancelled

    var reason: String {
        switch self {
        case let .network(text), let .offline(text): return text
        case let .http(code): return "HTTP \(code)"
        case .unreadable: return "unreadable answer"
        case .cancelled: return "cancelled"
        }
    }
}

enum SportsClient {
    struct Answer<Value: Sendable>: Sendable {
        let value: Value
        /// Size of the answer once unpacked: large ones are asked for less often.
        let bytes: Int
        var host = SportsHost.espn
    }

    static let userAgent = "sports-scores/1.0"

    /// Both give the same answers. Some networks in China are refused by the
    /// first (HTTP 403) and served by the second (seen 2026-12-23).
    private static func base(_ host: SportsHost) -> String {
        "https://\(host == .espnWeb ? "site.web.api" : "site.api").espn.com/apis/site/v2/sports/"
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 25
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 3
        configuration.httpAdditionalHeaders = ["User-Agent": userAgent, "Accept": "application/json", "Accept-Language": "en"]
        return URLSession(configuration: configuration)
    }()

    // MARK: Requests

    static func scoreboardURL(_ league: SportsLeague, day: String, host: SportsHost) -> URL? {
        var items = [URLQueryItem(name: "dates", value: day)]
        if let group = league.group {
            items.append(URLQueryItem(name: "groups", value: group))
        }
        if league.group != nil || league.slug == "all" { items.append(URLQueryItem(name: "limit", value: "500")) }
        return url("\(league.id)/scoreboard", items, host)
    }

    static func scoreboard(_ league: SportsLeague, day: String, host: SportsHost) async -> Result<Answer<[SportsGame]>, SportsClientError> {
        await get(scoreboardURL(league, day: day, host: host), host: host) { try SportsESPNParser.games($0, league: league) }
    }

    static func detail(_ game: SportsGame, host: SportsHost) async -> Result<Answer<SportsDetail>, SportsClientError> {
        await get(url("\(game.leagueID)/summary", [URLQueryItem(name: "event", value: game.eventID)], host), host: host) {
            try SportsESPNParser.detail($0, game: game)
        }
    }

    /// Every team of a league, for the picker.
    static func teams(_ league: SportsLeague, host: SportsHost) async -> Result<Answer<[SportsTeam]>, SportsClientError> {
        await get(url("\(league.id)/teams", [URLQueryItem(name: "limit", value: "1000")], host), host: host) {
            try SportsESPNParser.teams($0, league: league)
        }
    }

    /// The team's next game. The short answer can still name the last one (the
    /// NFL's does all week); the season's schedule is then read instead.
    static func nextGame(_ team: SportsTeam, host: SportsHost) async -> Result<Answer<SportsGame?>, SportsClientError> {
        let league = SportsCatalog.league(team.leagueID)
        let short = await get(url("\(team.leagueID)/teams/\(team.teamID)", [], host), host: host) { try SportsESPNParser.nextGame($0, league: league) }
        switch short {
        case let .success(answer) where answer.value != nil: return short
        case let .failure(error): return .failure(error)
        default: break
        }
        let items = league.sport == "soccer" ? [URLQueryItem(name: "fixture", value: "true")] : []
        return await get(url("\(team.leagueID)/teams/\(team.teamID)/schedule", items, host), host: host) { try SportsESPNParser.scheduledGame($0, league: league) }
    }

    private static func url(_ path: String, _ items: [URLQueryItem], _ host: SportsHost) -> URL? {
        var components = URLComponents(string: base(host) + path)
        if !items.isEmpty { components?.queryItems = items }
        return components?.url
    }

    /// Runs off the main thread, parsing included.
    static func get<Value: Sendable>(
        _ url: URL?, host: SportsHost, _ read: @Sendable (Data) throws -> Value
    ) async -> Result<Answer<Value>, SportsClientError> {
        guard let url else { return .failure(.network("bad address")) }
        do {
            let (data, response) = try await session.data(from: url)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { return .failure(.http(code)) }
            return .success(Answer(value: try read(data), bytes: data.count, host: host))
        } catch let error as SportsClientError {
            return .failure(error)
        } catch let error as URLError where error.code == .notConnectedToInternet {
            return .failure(.offline(error.localizedDescription))
        } catch let error as URLError where error.code == .cancelled {
            return .failure(.cancelled)
        } catch {
            return .failure(.network(error.localizedDescription))
        }
    }
}

// MARK: - Reading

private typealias JSON = [String: Any]

enum SportsESPNParser {
    static func games(_ data: Data, league: SportsLeague) throws -> [SportsGame] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? JSON,
              let list = root["events"] as? [Any] else { throw SportsClientError.unreadable }
        // Out of season some leagues answer with one empty event.
        let events = list.compactMap { $0 as? JSON }.filter { text($0["id"]) != nil }
        if league.slug == "all" {
            // Each event says which competition it is in; one the app does not know is left out.
            return events.flatMap { event -> [SportsGame] in
                guard let number = text(event["uid"])?.components(separatedBy: "~").first(where: { $0.hasPrefix("l:") })?.dropFirst(2),
                      let own = SportsCatalog.league(sport: league.sport, number: String(number)) else { return [] }
                return self.games(event: event, league: own)
            }
        }
        let games = events.flatMap { self.games(event: $0, league: league) }
        if games.isEmpty, !events.isEmpty, events.contains(where: { !competitions($0).isEmpty }) { throw SportsClientError.unreadable }
        return games
    }

    private static func competitions(_ event: JSON) -> [(group: String?, competition: JSON)] {
        let plain = (event["competitions"] as? [JSON] ?? []).map { (nil as String?, $0) }
        let grouped = (event["groupings"] as? [JSON] ?? []).flatMap { group in
            (group["competitions"] as? [JSON] ?? []).map { (text((group["grouping"] as? JSON)?["displayName"]), $0) }
        }
        return plain + grouped
    }

    private static func games(event: JSON, league: SportsLeague) -> [SportsGame] {
        let all = competitions(event)
        switch league.style {
        case .teams:
            // The first is the game; indoor golf files its parts after it.
            return all.first.flatMap { game($0.competition, event: event, league: league) }.map { [$0] } ?? []
        case .tennis, .fights:
            return all.compactMap { item in
                guard var game = game(item.competition, event: event, league: league) else { return nil }
                game.title = text(event["name"]) ?? ""
                game.groupID = text(event["id"])
                let round = text((item.competition["round"] as? JSON)?["displayName"])
                let weight = text((item.competition["type"] as? JSON)?["abbreviation"])
                game.note = [item.group, round ?? weight].compactMap { $0 }.joined(separator: " · ")
                return game
            }
        case .ranking:
            return ranking(all.map(\.competition), event: event, league: league).map { [$0] } ?? []
        }
    }

    // MARK: Two sides

    private static func game(_ competition: JSON, event: JSON, league: SportsLeague) -> SportsGame? {
        guard let id = text(competition["id"]) ?? text(event["id"]), let eventID = text(event["id"]),
              let start = date(competition["date"]) ?? date(event["date"]),
              let status = competition["status"] as? JSON ?? event["status"] as? JSON,
              var game = base(id: id, eventID: eventID, start: start, status: status, competition: competition, event: event, league: league)
        else { return nil }
        let competitors = ordered(competition["competitors"] as? [JSON] ?? [], sport: league.sport)
        guard competitors.count == 2 else { return nil }
        game.sides = competitors.map { side($0, league: league, state: game.state) }
        guard game.sides.allSatisfy({ !$0.abbreviation.isEmpty }) else { return nil }
        return game
    }

    /// Visitors first in North American sports, hosts first elsewhere, as each
    /// is written at home.
    private static func ordered(_ competitors: [JSON], sport: String) -> [JSON] {
        let hostsFirst = ["soccer", "rugby", "rugby-league", "australian-football", "cricket"].contains(sport)
        let home = competitors.first { text($0["homeAway"]) == "home" }
        let away = competitors.first { text($0["homeAway"]) == "away" }
        if competitors.count == 2, let home, let away, !["tennis", "mma"].contains(sport) {
            return hostsFirst ? [home, away] : [away, home]
        }
        return competitors.sorted { (number($0["order"]) ?? 99) < (number($1["order"]) ?? 99) }
    }

    private static func side(_ json: JSON, league: SportsLeague, state: SportsGame.State) -> SportsSide {
        let team = json["team"] as? JSON
        let player = json["athlete"] as? JSON
        let pair = json["roster"] as? JSON
        let name = text(team?["displayName"]) ?? text(player?["displayName"]) ?? text(pair?["displayName"]) ?? text(pair?["shortDisplayName"]) ?? ""
        let short: String
        if let abbreviation = text(team?["abbreviation"]) {
            short = abbreviation
        } else if team != nil {
            short = String((text(team?["shortDisplayName"]) ?? name).prefix(3)).uppercased()
        } else if player != nil {
            short = SportsNames.family(text(player?["shortName"]) ?? name)
        } else {
            // Doubles: "W. Falkowska / I. Haverlag" -> "Falkowska/Haverlag".
            short = (text(pair?["shortDisplayName"]) ?? name).components(separatedBy: " / ").map(SportsNames.family).joined(separator: "/")
        }
        var side = SportsSide(id: text(json["id"]) ?? text(team?["id"]) ?? short, abbreviation: short, name: name.isEmpty ? short : name)
        side.colour = SportsColour.visible(text(team?["color"]), text(team?["alternateColor"]))
        side.isWinner = flag(json["winner"]) ?? false
        side.shootout = number(json["shootoutScore"])
        if league.sport != "cricket" {
            side.periods = periods(json["linescores"])
        }
        if state == .live || state == .final {
            switch league.style {
            case .tennis: side.score = String(side.periods.filter { $0.won == true }.count)
            case .fights: side.score = nil
            default:
                let raw = text(json["score"]) ?? text((json["score"] as? JSON)?["displayValue"])
                // Cricket adds overs and the target in brackets.
                side.score = raw?.components(separatedBy: " (").first.flatMap { $0.isEmpty ? nil : $0 }
            }
        }
        return side
    }

    private static func periods(_ value: Any?) -> [SportsSide.Period] {
        (value as? [JSON] ?? []).compactMap { line in
            guard let shown = text(line["displayValue"]) ?? number(line["value"]).map(String.init) else { return nil }
            return SportsSide.Period(text: shown, won: flag(line["winner"]), tiebreak: number(line["tiebreak"]).map(String.init))
        }
    }

    // MARK: Status

    private static func base(id: String, eventID: String, start: Date, status: JSON, competition: JSON, event: JSON, league: SportsLeague) -> SportsGame? {
        guard let type = status["type"] as? JSON, let (state, pause) = state(type) else { return nil }
        let detail = text(type["shortDetail"]) ?? text(type["description"]) ?? ""
        var game = SportsGame(id: "\(league.id)#\(id)", leagueID: league.id, eventID: eventID, start: start, state: state)
        game.pause = pause
        game.detail = detail
        game.hasTime = flag(competition["timeValid"]) != false && detail != "TBD" && text(type["name"]) != "STATUS_TBD"
        game.period = number(status["period"]) ?? 0
        game.clock = text(status["displayClock"]).flatMap { ["", "-"].contains($0) ? nil : $0 }
        game.regulation = number(((competition["format"] as? JSON)?["regulation"] as? JSON)?["periods"])
        game.link = link(event["links"])
        return game
    }

    /// Nil for a state this version does not know: the game is left out.
    private static func state(_ type: JSON) -> (SportsGame.State, SportsGame.Pause?)? {
        let name = text(type["name"]) ?? ""
        if name.contains("POSTPONED") || text(type["id"]) == "6" && name.isEmpty { return (.postponed, nil) }
        if name.contains("CANCEL") || name.contains("ABANDONED") { return (.cancelled, nil) }
        switch text(type["state"]) {
        case "pre":
            return (.scheduled, name.contains("DELAY") ? .delayed : nil)
        case "in":
            if name.contains("HALFTIME") { return (.live, .halftime) }
            if name.contains("END_PERIOD") || name.contains("END_OF") { return (.live, .endOfPeriod) }
            if name.contains("DELAY") || name.contains("SUSPENDED") { return (.live, .delayed) }
            // Football between quarters is still "in progress"; only the words say so.
            let words = (text(type["detail"]) ?? text(type["shortDetail"]) ?? "").lowercased()
            if words.hasPrefix("halftime") { return (.live, .halftime) }
            if words.hasPrefix("end of") { return (.live, .endOfPeriod) }
            return (.live, nil)
        case "post":
            // Stopped, to go on another day.
            if name.contains("SUSPENDED") { return (.postponed, nil) }
            return (.final, nil)
        default:
            return nil
        }
    }

    /// Only pages of ESPN itself: some events come with a ticket shop first.
    private static func link(_ value: Any?) -> URL? {
        for link in value as? [JSON] ?? [] {
            guard let href = text(link["href"]), let url = URL(string: href), url.scheme == "https", let host = url.host,
                  host == "espn.com" || host.hasSuffix(".espn.com") || host.hasSuffix(".espncricinfo.com") else { continue }
            return url
        }
        return nil
    }

    // MARK: Rankings

    private static func ranking(_ sessions: [JSON], event: JSON, league: SportsLeague) -> SportsGame? {
        guard let eventID = text(event["id"]) else { return nil }
        // Practice, qualifying, race: the one running, else the next, else the last.
        let readable: [(json: JSON, game: SportsGame)] = sessions.compactMap { session in
            guard let start = date(session["date"]) ?? date(event["date"]), let status = session["status"] as? JSON ?? event["status"] as? JSON,
                  let game = base(id: eventID, eventID: eventID, start: start, status: status, competition: session, event: event, league: league) else { return nil }
            return (session, game)
        }
        guard let chosen = readable.first(where: { $0.game.isLive }) ?? readable.first(where: { $0.game.state == .scheduled }) ?? readable.last else { return nil }
        var game = chosen.game
        game.title = text(event["name"]) ?? text(event["shortName"]) ?? league.short
        game.end = date(chosen.json["endDate"]) ?? (sessions.count > 1 ? nil : date(event["endDate"]))
        game.note = text((chosen.json["type"] as? JSON)?["abbreviation"])
        // A tournament's date is only its first day.
        if league.sport == "golf" { game.hasTime = false }
        if game.state != .scheduled {
            let order = (chosen.json["competitors"] as? [JSON] ?? []).sorted { (number($0["order"]) ?? 999) < (number($1["order"]) ?? 999) }
            game.entries = order.prefix(20).enumerated().compactMap { index, json in
                let player = json["athlete"] as? JSON
                guard let name = text(player?["shortName"]) ?? text(player?["displayName"]) ?? text((json["team"] as? JSON)?["displayName"]) else { return nil }
                return SportsEntry(position: number(json["order"]) ?? index + 1, name: name, value: text(json["score"]))
            }
        }
        return game
    }

    // MARK: Detail

    static func detail(_ data: Data, game: SportsGame) throws -> SportsDetail {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? JSON,
              let competition = ((root["header"] as? JSON)?["competitions"] as? [JSON])?.first else { throw SportsClientError.unreadable }
        var detail = SportsDetail()
        let competitors = competition["competitors"] as? [JSON] ?? []
        if game.sport != "cricket" {
            let lines = game.sides.map { side in
                periods(competitors.first { (text($0["id"]) ?? text(($0["team"] as? JSON)?["id"])) == side.id }?["linescores"])
            }
            if lines.contains(where: { !$0.isEmpty }) { detail.periods = lines }
        }
        let hostIsFirst = competitors.first { text($0["homeAway"]) == "home" }.map { text($0["id"]) == game.sides.first?.id } ?? false
        func plays(_ value: Any?, _ keep: (JSON) -> Bool = { _ in true }) -> [SportsPlay] {
            (value as? [JSON] ?? []).filter(keep).enumerated().compactMap { play($1, index: $0, game: game, hostIsFirst: hostIsFirst) }
        }
        if let events = root["keyEvents"] as? [JSON] {
            detail.plays = plays(events) { flag($0["scoringPlay"]) == true || ["card", "penalty"].contains(where: type($0).contains) }
        } else if let scores = root["scoringPlays"] as? [JSON] {
            detail.plays = plays(scores)
        } else if let scores = competition["details"] as? [JSON] {
            detail.plays = plays(scores)
        } else if let all = root["plays"] as? [JSON] {
            if SportsRules.reportsScores(game.sport) {
                detail.plays = plays(all) { flag($0["scoringPlay"]) == true }
            } else {
                detail.plays = plays(all.suffix(16).map { $0 }) { text($0["text"]) != nil }
                detail.isLatestOnly = true
            }
        }
        detail.plays.reverse()
        return detail
    }

    /// The play's type, in lower case.
    private static func type(_ play: JSON) -> String {
        let type = play["type"] as? JSON
        return "\(text(type?["type"]) ?? "") \(text(type?["text"]) ?? "")".lowercased()
    }

    private static func play(_ json: JSON, index: Int, game: SportsGame, hostIsFirst: Bool) -> SportsPlay? {
        let kind = type(json)
        let people = (json["participants"] as? [JSON] ?? []).compactMap { text(($0["athlete"] as? JSON)?["displayName"]) }
        let label = text((json["type"] as? JSON)?["text"])
        let words: String?
        if ["soccer", "rugby", "rugby-league"].contains(game.sport), let person = people.first {
            // "Goal" goes without saying next to its mark; "Penalty - Scored" does not.
            let plain = ["goal", "yellow card", "red card"].contains(label?.lowercased() ?? "")
            words = plain ? person : [person, label].compactMap { $0 }.joined(separator: " · ")
        } else {
            words = text(json["text"]) ?? label
        }
        guard let words, !words.isEmpty else { return nil }
        let period = number((json["period"] as? JSON)?["number"]) ?? number(json["set"]) ?? 0
        let clock = text((json["clock"] as? JSON)?["displayValue"]).flatMap { $0.isEmpty ? nil : $0 }
        var play = SportsPlay(id: "\(index)-\(text(json["id"]) ?? "")", time: SportsText.playTime(period: period, clock: clock, game: game), text: words)
        if kind.contains("red") && kind.contains("card") {
            play.mark = .redCard
        } else if kind.contains("yellow") && kind.contains("card") {
            play.mark = .yellowCard
        } else if flag(json["scoringPlay"]) == true || json["scoringPlay"] == nil {
            play.mark = .score
        } else if kind.contains("penalty") {
            play.mark = .missed
        }
        let teamID = text((json["team"] as? JSON)?["id"])
        play.side = game.sides.firstIndex { $0.id == teamID }
        if let home = number(json["homeScore"]), let away = number(json["awayScore"]) {
            play.score = hostIsFirst ? "\(home)–\(away)" : "\(away)–\(home)"
        }
        return play
    }

    // MARK: Teams

    static func teams(_ data: Data, league: SportsLeague) throws -> [SportsTeam] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? JSON,
              let list = ((root["sports"] as? [JSON])?.first?["leagues"] as? [JSON])?.first?["teams"] as? [JSON] else { throw SportsClientError.unreadable }
        return list.compactMap { item in
            guard let team = item["team"] as? JSON, let id = text(team["id"]), let name = text(team["displayName"]) else { return nil }
            return SportsTeam(leagueID: league.id, teamID: id, abbreviation: text(team["abbreviation"]) ?? String(name.prefix(3)).uppercased(),
                              name: name, colour: SportsColour.visible(text(team["color"]), text(team["alternateColor"])))
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Nil when the answer names no game still to come.
    static func nextGame(_ data: Data, league: SportsLeague) throws -> SportsGame? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? JSON, let team = root["team"] as? JSON else { throw SportsClientError.unreadable }
        return upcoming(team["nextEvent"], league: league)
    }

    static func scheduledGame(_ data: Data, league: SportsLeague) throws -> SportsGame? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? JSON, root["events"] != nil else { throw SportsClientError.unreadable }
        return upcoming(root["events"], league: league)
    }

    private static func upcoming(_ value: Any?, league: SportsLeague) -> SportsGame? {
        (value as? [JSON] ?? []).compactMap { event -> SportsGame? in
            var home = league
            // A cup game of a team followed in its league.
            if SportsLeague.sharesTeams(league.sport), let slug = text((event["league"] as? JSON)?["slug"]) {
                home = SportsCatalog.league("\(league.sport)/\(slug)")
            }
            guard let competition = (event["competitions"] as? [JSON])?.first else { return nil }
            return game(competition, event: event, league: home)
        }
        .filter { !$0.isOver }
        .min { $0.start < $1.start }
    }

    // MARK: Values

    /// Strings and numbers both, never "" for a missing one.
    private static func text(_ value: Any?) -> String? {
        if let text = value as? String { return text.isEmpty ? nil : text }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.stringValue
    }

    private static func number(_ value: Any?) -> Int? {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            let value = number.doubleValue
            return value.isFinite && abs(value) < 1e9 ? Int(value) : nil
        }
        return (value as? String).flatMap { Int($0) }
    }

    /// Cricket writes "true" and "false" as text.
    private static func flag(_ value: Any?) -> Bool? {
        if let number = value as? NSNumber { return number.boolValue }
        switch (value as? String)?.lowercased() {
        case "true": return true
        case "false": return false
        default: return nil
        }
    }

    /// "2026-12-23T00:00Z", with or without seconds.
    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        let parts = text.split { !$0.isNumber }.compactMap { Int($0) }
        guard text.hasSuffix("Z"), parts.count >= 5 else { return nil }
        var components = DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: parts[3], minute: parts[4])
        components.timeZone = TimeZone(secondsFromGMT: 0)
        return Calendar(identifier: .gregorian).date(from: components)
    }
}

// MARK: - Colours

/// Team colours are made for paper; some are black. On the notch they must show.
enum SportsColour {
    static let minimumLuma = 0.27

    /// The team's own colour, lifted when it is dark; black, white and grey
    /// make way for the second colour, which tells teams apart better.
    static func visible(_ first: String?, _ second: String?) -> UInt32? {
        let colours = [first, second].compactMap(parse)
        guard let base = colours.first(where: hasHue) ?? colours.first(where: { luma($0) >= minimumLuma }) else {
            return colours.isEmpty ? nil : 0x9A9A9A
        }
        var white = 0.0
        while luma(mixed(base, white)) < minimumLuma, white < 1 { white += 0.05 }
        return mixed(base, white)
    }

    private static func hasHue(_ colour: UInt32) -> Bool {
        let (r, g, b) = channels(colour)
        return max(r, g, b) - min(r, g, b) > 0.15
    }

    static func parse(_ text: String?) -> UInt32? {
        guard let text else { return nil }
        let hex = text.hasPrefix("#") ? String(text.dropFirst()) : text
        return hex.count == 6 ? UInt32(hex, radix: 16) : nil
    }

    static func luma(_ colour: UInt32) -> Double {
        let (r, g, b) = channels(colour)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    static func channels(_ colour: UInt32) -> (Double, Double, Double) {
        (Double(colour >> 16 & 255) / 255, Double(colour >> 8 & 255) / 255, Double(colour & 255) / 255)
    }

    private static func mixed(_ colour: UInt32, _ white: Double) -> UInt32 {
        let (r, g, b) = channels(colour)
        func lift(_ value: Double) -> UInt32 { UInt32((value + (1 - value) * white) * 255) }
        return lift(r) << 16 | lift(g) << 8 | lift(b)
    }
}
