// Tests of the Fantasy page's reading, timing and requests (see run.sh).
// board.json, rosters.json and leagues.json are NOT saved answers: they are
// made by hand from the documented shape, with made-up leagues, teams, owners
// and points. nba-schedule.json is ESPN's public schedule, cut to three days.

import Foundation

let samples = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
var passed = 0
var failed: [String] = []

func check(_ name: String, _ condition: Bool, _ got: @autoclosure () -> Any = "") {
    if condition { passed += 1 } else { failed.append(name); print("FAIL \(name) \(got())") }
}

func equal<T: Equatable>(_ name: String, _ a: T, _ b: T) { check(name, a == b, "got \(a), wanted \(b)") }

typealias Fields = [String: Any]
func data(_ name: String) -> Data { try! Data(contentsOf: samples.appendingPathComponent(name)) }
func json(_ name: String) -> Fields { try! JSONSerialization.jsonObject(with: data(name)) as! Fields }
func encode(_ value: Any) -> Data { try! JSONSerialization.data(withJSONObject: value) }
func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

let league = FantasyLeagueRef(leagueID: 1_234_567, season: 2027, teamID: nil, name: "Name from the list")
let me = "{00000003-0000-4000-8000-000000000000}"
func board(_ data: Data, league: FantasyLeagueRef = league, swid: String = me) -> FantasyBoard? {
    try? FantasyParser.board(data, league: league, swid: swid)
}
/// The sample board with something changed.
func board(swid: String = me, league: FantasyLeagueRef = league, _ change: (inout Fields) -> Void) -> FantasyBoard? {
    var root = json("board.json")
    change(&root)
    return board(encode(root), league: league, swid: swid)
}
func edit(_ root: inout Fields, _ list: String, _ index: Int, _ change: (inout Fields) -> Void) {
    var rows = root[list] as! [Fields]
    change(&rows[index])
    root[list] = rows
}
func editSide(_ row: inout Fields, _ side: String, _ change: (inout Fields) -> Void) {
    var value = row[side] as! Fields
    change(&value)
    row[side] = value
}

// MARK: Board

let home = board(data("board.json"))!
equal("ten teams", home.teams.count, 10)
equal("five matchups", home.matchups.count, 5)
equal("everyone plays", Set(home.matchups.flatMap(\.sides).map(\.teamID)), Set(home.teams.map(\.id)))
equal("round", home.round, 10)
equal("day", home.day, 66)
equal("league name", home.name, "Sample League")
equal("format", home.format, .headToHeadPoints)
equal("team IDs with gaps, in ESPN's order", home.teams.map(\.id), [1, 2, 3, 6, 10, 11, 13, 14, 15, 16])
equal("record", home.team(1)?.record, .init(wins: 9, losses: 4, ties: 0, pointsFor: 11000))
equal("record with a tie", home.team(6)?.record.map(FantasyText.record), "7-5-1")
equal("rank", home.team(11)?.rank, 1)
equal("live points win", home.points(1), 519.5)
equal("points of the days", home.matchup(of: 1)?.side(1)?.days, [63: 150, 64: 180.5, 65: 171, 66: 18])
equal("opponent", home.matchup(of: 1)?.opponent(of: 1)?.teamID, 2)
check("regular season", home.matchups.allSatisfy { !$0.isPlayoff })
check("no owner in what is kept", !"\(home)".contains("0000-4000") && !"\(home)".contains("Owner"))

equal("total without live points", board { edit(&$0, "schedule", 0) { editSide(&$0, "home") { $0["totalPointsLive"] = nil } } }?.points(1), 501.5)
equal("no points at all", board { edit(&$0, "schedule", 0) { editSide(&$0, "home") { $0["totalPointsLive"] = nil; $0["totalPoints"] = nil } } }?.points(1), 0)
equal("live points of 0 are points", board { edit(&$0, "schedule", 0) { editSide(&$0, "home") { $0["totalPointsLive"] = 0; $0["totalPoints"] = 0 } } }?.points(1), 0)
equal("a live total behind the settled one is old", board { edit(&$0, "schedule", 0) { editSide(&$0, "home") { $0["totalPoints"] = 519.5; $0["totalPointsLive"] = 501.5 } } }?.points(1), 519.5)
equal("whole numbers", board { edit(&$0, "schedule", 0) { editSide(&$0, "home") { $0["totalPointsLive"] = 7; $0["totalPoints"] = 7 } } }?.points(1), 7)
equal("corrected totals are ESPN's, not added up", board { edit(&$0, "schedule", 1) { editSide(&$0, "home") { $0["totalPointsLive"] = 999 } } }?.points(3), 999)

// Today, with games in progress or not
/// Team 1's days after changing its side; the sample has 501.5 settled, 519.5 live and 0 for today.
func days(_ change: (inout Fields) -> Void) -> [Int: Double]? {
    board { edit(&$0, "schedule", 0) { editSide(&$0, "home", change) } }?.matchup(of: 1)?.side(1)?.days
}
func filed(_ today: Any?) -> Fields {
    var days: Fields = ["63": 150.0, "64": 180.5, "65": 171.0]
    days["66"] = today
    return days
}
let before = [63: 150, 64: 180.5, 65: 171]
func with(_ today: Double) -> [Int: Double] { before.merging([66: today]) { $1 } }
equal("in progress, today not listed yet", days { $0["pointsByScoringPeriod"] = filed(nil) }, with(18))
equal("in progress, part of today settled", days { $0["pointsByScoringPeriod"] = filed(30.0); $0["totalPoints"] = 531.5; $0["totalPointsLive"] = 549.5 }, with(48))
equal("settled", days { $0["pointsByScoringPeriod"] = filed(18.0); $0["totalPoints"] = 519.5 }, with(18))
equal("today moved, the settled total did not", days { $0["pointsByScoringPeriod"] = filed(18.0) }, with(18))
equal("today moved a little behind the live total", days { $0["pointsByScoringPeriod"] = filed(15.0) }, with(15))
equal("a correction is not today's", days { $0["adjustment"] = 10.0; $0["totalPoints"] = 511.5; $0["totalPointsLive"] = 529.5 }, with(18))
equal("nor one that the totals leave out", days { $0["adjustment"] = 10.0 }, with(18))
equal("nor without games", days { $0["adjustment"] = -10.0; $0["totalPoints"] = 491.5; $0["totalPointsLive"] = 491.5 }, with(0))
equal("no live total: today as listed", days { $0["totalPointsLive"] = nil }, with(0))
equal("no settled total: today as listed", days { $0["totalPoints"] = nil }, with(0))
equal("unreadable total: today as listed", days { $0["totalPoints"] = "?" }, with(0))
equal("live total behind the settled one", days { $0["pointsByScoringPeriod"] = filed(18.0); $0["totalPoints"] = 519.5; $0["totalPointsLive"] = 501.5 }, with(18))
equal("no games and today not listed: still missing", days { $0["pointsByScoringPeriod"] = filed(nil); $0["totalPointsLive"] = 501.5 }, before)
equal("a rounding error is no day", days { $0["pointsByScoringPeriod"] = filed(nil); $0["totalPointsLive"] = 501.50000000000006 }, before)
equal("no rounding error in today", days { $0["pointsByScoringPeriod"] = ["65": 0.1]; $0["totalPoints"] = 0.1; $0["totalPointsLive"] = 0.4 }, [65: 0.1, 66: 0.3])
equal("nor from adding the days", days { $0["pointsByScoringPeriod"] = ["64": 0.1, "65": 0.2]; $0["totalPoints"] = 0.3; $0["totalPointsLive"] = 5.3 }, [64: 0.1, 65: 0.2, 66: 5])
equal("first day of a round", days { $0["pointsByScoringPeriod"] = nil; $0["totalPoints"] = 0; $0["totalPointsLive"] = 5.5 }, [66: 5.5])
equal("second week of a round", board {
    $0["scoringPeriodId"] = 127
    edit(&$0, "schedule", 0) { editSide(&$0, "home") {
        $0["pointsByScoringPeriod"] = Dictionary(uniqueKeysWithValues: (119...126).map { (String($0), 10.5) })
        $0["totalPoints"] = 84; $0["totalPointsLive"] = 91.5
    } }
}?.matchup(of: 1)?.side(1)?.days, Dictionary(uniqueKeysWithValues: (119...126).map { ($0, 10.5) } + [(127, 7.5)]))

// My team
equal("my team", home.myTeamID, 3)
equal("bare ID", board(data("board.json"), swid: "00000003-0000-4000-8000-000000000000")?.myTeamID, 3)
equal("percent-encoded ID", board(data("board.json"), swid: "%7B00000003-0000-4000-8000-000000000000%7D")?.myTeamID, 3)
equal("co-manager, other letters", board(data("board.json"), swid: "{abcdef01-0000-4000-8000-00000000beef}")?.myTeamID, 3)
equal("only the main owner named", board { edit(&$0, "teams", 2) { $0["owners"] = nil } }?.myTeamID, 3)
let stranger = "{FFFFFFFF-0000-4000-8000-000000000000}"
var listed = league
listed.teamID = 13
equal("team from the list of leagues", board(data("board.json"), league: listed, swid: stranger)?.myTeamID, 13)
equal("the owner counts more than the list", board(data("board.json"), league: listed)?.myTeamID, 3)
listed.teamID = 99
equal("team that is not there", board(data("board.json"), league: listed, swid: stranger)?.myTeamID, nil)
equal("not in this league", board(data("board.json"), swid: stranger)?.myTeamID, nil)

// Rounds
let noAway = board { edit(&$0, "schedule", 0) { $0["away"] = nil } }
check("bye", noAway?.matchup(of: 1)?.away == nil && noAway?.points(1) == 519.5 && noAway?.points(2) == nil)
let noHome = board { edit(&$0, "schedule", 0) { $0["home"] = nil } }
check("bye with only the visitors", noHome?.matchup(of: 2)?.home.teamID == 2 && noHome?.matchup(of: 2)?.away == nil && noHome?.matchups.count == 5)
let long = board {
    edit(&$0, "schedule", 0) { editSide(&$0, "home") { $0["pointsByScoringPeriod"] = Dictionary(uniqueKeysWithValues: (119...132).map { (String($0), 10.5) }) } }
}
equal("round of two weeks", long?.matchup(of: 1)?.side(1)?.days.count, 14)
let playoffs = board { edit(&$0, "schedule", 0) { $0["playoffTierType"] = "WINNERS_BRACKET" }; edit(&$0, "schedule", 1) { $0["playoffTierType"] = nil } }
equal("playoffs", playoffs?.matchups.map(\.isPlayoff), [true, false, false, false, false])
let season = board {
    let rows = $0["schedule"] as! [Fields]
    $0["schedule"] = (1...20).flatMap { round in rows.map { row in var row = row; row["matchupPeriodId"] = round; row["id"] = round * 100 + (row["id"] as! Int); return row } }
}
check("filter ignored: this round only", season?.matchups.count == 5 && season?.matchups.allSatisfy { $0.id / 100 == 10 } == true, season?.matchups.count as Any)

// New league, other kinds
let undrafted = board { root in
    for index in 0..<10 { edit(&root, "teams", index) { $0["record"] = ["overall": ["wins": 0, "losses": 0, "ties": 0, "pointsFor": 0]] } }
    for index in 0..<5 {
        edit(&root, "schedule", index) { row in for side in ["home", "away"] { editSide(&row, side) { $0["totalPoints"] = 0; $0["totalPointsLive"] = 0; $0["pointsByScoringPeriod"] = nil } } }
    }
}
check("nothing decided yet: no ranks", undrafted?.teams.allSatisfy { $0.rank == nil && $0.record?.wins == 0 } == true)
check("undrafted: all zero", undrafted?.matchups.flatMap(\.sides).allSatisfy { $0.points == 0 && $0.days.isEmpty } == true)
equal("seed 0 is no rank", board { edit(&$0, "teams", 0) { $0["playoffSeed"] = 0 } }?.team(1)?.rank, nil)
for type in ["H2H_CATEGORY", "H2H_MOST_CATEGORIES", "ROTO", "TOTAL_SEASON_POINTS"] {
    equal("format \(type)", board { $0["settings"] = ["scoringSettings": ["scoringType": type]] }?.format, .other(type))
}
let bare = board { $0["settings"] = nil }
check("no settings: unknown kind, name from the list", bare?.format == .other("") && bare?.name == "Name from the list")

// Names and broken entries
equal("name in two parts", board { edit(&$0, "teams", 0) { $0["name"] = nil; $0["location"] = "Old"; $0["nickname"] = "Style" } }?.team(1)?.name, "Old Style")
equal("no name", board { edit(&$0, "teams", 0) { $0["name"] = " " } }?.team(1)?.name, "T1")
let messy = board {
    edit(&$0, "teams", 0) { $0["id"] = nil }
    edit(&$0, "teams", 1) { $0["record"] = "?" }
    $0["teams"] = ($0["teams"] as! [Any]) + ["?", 7]
    edit(&$0, "schedule", 1) { $0["id"] = "?" }
    edit(&$0, "schedule", 2) { editSide(&$0, "home") { $0["totalPointsLive"] = 1e300; $0["totalPoints"] = "?"; $0["pointsByScoringPeriod"] = ["x": 1, "65": "?", "64": 5] } }
    edit(&$0, "schedule", 3) { $0["home"] = nil; $0["away"] = nil }
    $0["schedule"] = ($0["schedule"] as! [Any]) + [NSNull()]
}
check("broken entries are left out", messy?.teams.count == 9 && messy?.team(2)?.record == nil && messy?.matchups.count == 3, messy as Any)
check("impossible numbers", messy?.points(10) == 0 && messy?.matchup(of: 10)?.side(10)?.days == [64: 5])
check("huge IDs do not crash", board { edit(&$0, "teams", 0) { $0["id"] = 1e40 } }?.teams.count == 9)
check("no teams", board { $0["teams"] = [Any]() } == nil && board { $0["teams"] = nil } == nil)
check("no status", board { $0["status"] = nil } == nil)
check("no schedule: teams still show", board { $0["schedule"] = nil }?.matchups == [])
for text in ["", "<html>", "[]", "null", #"{"teams": NaN}"#] { check("not a league: \(text)", board(Data(text.utf8)) == nil) }

// MARK: Players

let rosters = try! FantasyParser.rosters(data("rosters.json"), day: 65)
equal("both sides of every matchup", Set(rosters.keys), [1, 2, 3, 6])
let mine = rosters[1]!
equal("lineup order", mine.today.map { $0.slot?.name }, ["PG", "SG", "SF", "PF", "C", "UTIL", "UTIL", "BE", "IR"])
equal("two in the same place keep ESPN's order", mine.today[5...6].map(\.name), ["Mikal Bridges", "Naz Reid"])
equal("starters add up to the team's day", mine.today.filter(\.counts).reduce(0) { $0 + $1.points }, 171)
check("the bench has points that do not count", mine.today.contains { $0.slot == .bench && $0.points == 44 && !$0.counts })
let flagg = mine.today.first { $0.id == 9004 }!
equal("points", flagg.points, 81)
equal("what he did", flagg.line, .init(points: 39, rebounds: 7, assists: 15, steals: 1, blocks: 1, turnovers: 5, fieldGoals: 9, fieldGoalAttempts: 18, freeThrows: 19, freeThrowAttempts: 23, threes: 2))
equal("only a projection: no line", mine.today.first { $0.id == 9007 }?.line, nil)
equal("played, all zero", mine.today.first { $0.id == 9008 }?.line, .init())
equal("injuries", mine.today.map(\.injury), ["DAY_TO_DAY", nil, nil, nil, nil, nil, nil, nil, "OUT"])
equal("another day has no line", try! FantasyParser.rosters(data("rosters.json"), day: 66)[1]?.today.compactMap(\.line).count, 0)

equal("round: best first, then by name", mine.round.map(\.name), ["Cooper Flagg", "Dropped Player", "Rudy Gobert", "Trae Young"])
check("round: no places", mine.round.allSatisfy { $0.slot == nil && $0.counts })
check("dropped player stays in the round", !mine.today.contains { $0.name == "Dropped Player" })
equal("round line without season totals", mine.round[0].line?.points, 88)

func rosters(_ change: (inout [Fields]) -> Void, side: String = "rosterForCurrentScoringPeriod") -> [FantasyPlayer]? {
    var root = json("rosters.json")
    edit(&root, "schedule", 0) { editSide(&$0, "home") { team in
        var roster = team[side] as! Fields, entries = roster["entries"] as! [Fields]
        change(&entries)
        roster["entries"] = entries
        team[side] = roster
    } }
    return (try? FantasyParser.rosters(encode(root), day: 65))?[1]?.today
}
func editPlayer(_ entry: inout Fields, _ change: (inout Fields) -> Void) {
    editSide(&entry, "playerPoolEntry") { pool in editSide(&pool, "player", change) }
}
equal("two games on a day", rosters { editPlayer(&$0[2]) { $0["stats"] = ($0["stats"] as! [Any]) + ($0["stats"] as! [Any]) } }?.first { $0.id == 9003 }?.line?.points, 18)
equal("empty stats: no line", rosters { editPlayer(&$0[2]) { $0["stats"] = [["scoringPeriodId": 65, "statSourceId": 0, "stats": Fields()]] } }?.first { $0.id == 9003 }?.line, nil)
equal("broken players are left out", rosters { $0[0] = ["lineupSlotId": 1]; editPlayer(&$0[1]) { $0["fullName"] = nil } }?.count, 7)
equal("no injury word", rosters { editPlayer(&$0[4]) { $0["injuryStatus"] = "NORMAL" } }?.first?.injury, nil)
equal("place this version does not know: before UTIL", rosters { $0[0]["lineupSlotId"] = 21 }?.firstIndex { $0.id == 9001 }, 5)
var empty = json("rosters.json")
edit(&empty, "schedule", 0) { editSide(&$0, "home") { $0["rosterForCurrentScoringPeriod"] = nil; $0["rosterForMatchupPeriod"] = ["entries": [Any]()] }; $0["away"] = nil }
let emptied = try? FantasyParser.rosters(encode(empty), day: 65)
check("undrafted, and a bye", emptied?[1] == FantasyRoster(teamID: 1, day: 65, today: [], round: []) && emptied?[2] == nil && emptied?.count == 3)
var whole = json("rosters.json")
edit(&whole, "schedule", 1) { $0["matchupPeriodId"] = 9 }
equal("filter ignored: this round's players only", Set((try! FantasyParser.rosters(encode(whole), day: 65)).keys), [1, 2])
check("not players", (try? FantasyParser.rosters(Data("{}".utf8), day: 65)) == nil)

// MARK: Leagues and schedule

let leagues = try! FantasyParser.leagues(data("leagues.json"))
equal("basketball only, newest season of each", leagues, [
    FantasyLeagueRef(leagueID: 1_234_567, season: 2027, teamID: 3, name: "Sample League"),
    FantasyLeagueRef(leagueID: 2_345_678, season: 2026, teamID: 5, name: "Finished League"),
])
check("not a list of leagues", (try? FantasyParser.leagues(Data("{}".utf8))) == nil)

let starts = try! FantasyParser.gameStarts(data("nba-schedule.json"))
equal("each game once", starts.count, 28)
equal("in order", starts, starts.sorted())
let noon = date("2026-12-25T17:00:00Z")
check("Christmas starts at noon Eastern", starts.contains(noon))
var undecided = json("nba-schedule.json")
undecided["settings"] = ["proTeams": [["proGamesByScoringPeriod": ["1": [["id": 1, "date": 1000, "startTimeTBD": true], ["id": 2, "date": 2000.0, "startTimeTBD": false], ["id": 3], 5]]], "?"]]
equal("no time yet, broken games", try! FantasyParser.gameStarts(encode(undecided)), [Date(timeIntervalSince1970: 2)])
check("not a schedule", (try? FantasyParser.gameStarts(Data("{}".utf8))) == nil)

// MARK: When to ask

func after(_ seconds: TimeInterval) -> Date { noon.addingTimeInterval(seconds) }
let one = [noon]
equal("during a game", FantasyRules.delay(one, now: after(3600)), 60)
equal("at the start", FantasyRules.delay(one, now: noon), 60)
equal("right before the start", FantasyRules.delay(one, now: after(-30)), 60)
equal("until the next game", FantasyRules.delay(one, now: after(-600)), 600)
equal("at most 30 minutes", FantasyRules.delay(one, now: after(-7200)), 1800)
equal("points are settled after the end", FantasyRules.delay(one, now: after(3 * 3600)), 60)
equal("game over", FantasyRules.delay(one, now: after(3.5 * 3600)), 1800)
equal("games one after the other", FantasyRules.delay([noon, after(9000)], now: after(4 * 3600)), 60)
equal("over, the next one soon", FantasyRules.delay([noon, after(4 * 3600)], now: after(3.75 * 3600)), 900)
equal("no games left", FantasyRules.delay([], now: noon), 1800)
equal("schedule unknown", FantasyRules.delay(nil, now: noon), 300)

equal("longer after each failure", [1, 2, 3, 4, 5, 6, 7, 500].map { FantasyRules.retryDelay(failures: $0, error: .network) }, [30, 60, 120, 240, 480, 900, 900, 900])
equal("refused: not soon again", FantasyRules.retryDelay(failures: 1, error: .refused), 900)
check("refresh pressed twice", !FantasyRules.mayRefresh(last: noon, now: after(4)) && FantasyRules.mayRefresh(last: noon, now: after(5)) && FantasyRules.mayRefresh(last: nil, now: noon))

var feed = FantasyFeed()
let hour: (Date) -> Date = { $0.addingTimeInterval(3600) }
equal("never asked: now", feed.due(hour), .distantPast)
feed.ask()
equal("nothing while asking", feed.due(hour), nil)
feed.answered(noon)
equal("after an answer", feed.due(hour), after(3600))
for _ in 0..<3 { feed.ask(); feed.failed(.offline, noon) }
equal("offline does not add up", feed.due(hour), after(30))
feed.failed(.http(500), noon)
feed.failed(.http(500), noon)
equal("failures add up", feed.due(hour), after(120))
equal("schedule: not before 15 minutes", feed.due(retryAtLeast: FantasyRules.scheduleRetry, hour), after(900))
equal("the last answer is remembered", feed.answeredAt, noon)
feed.force()
equal("refresh does not wait", feed.due(hour), .distantPast)
feed.ask()
feed.force()
feed.cancel()
equal("refresh while asking does not ask again", feed.due(hour), after(120))
feed.answered(after(1))
check("an answer clears the failures", feed.error == nil && feed.due(hour) == after(3601))

// MARK: Requests (a stub in place of the network)

final class Stub: URLProtocol {
    static let lock = NSLock()
    private static var seen: [URLRequest] = []
    static var status = 200
    static var body = Data()
    static var error: URLError.Code?
    static var redirect: URL?

    static func take() -> [URLRequest] { lock.withLock { defer { seen = [] }; return seen } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.lock.withLock { Self.seen.append(request) }
        if let code = Self.error { client?.urlProtocol(self, didFailWithError: URLError(code)); return }
        let headers = Self.redirect.map { ["Location": $0.absoluteString] } ?? ["Set-Cookie": "planted=1; Domain=espn.com"]
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: headers)!
        if let target = Self.redirect, request.url?.host != target.host {
            // As the system does for a real server: offered with the same headers.
            var next = request
            next.url = target
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
FantasyClient.testProtocols = [Stub.self]
let session = FantasyCredentials(espnS2: "secret%2Bvalue", swid: me)
let reads = "lm-api-reads.fantasy.espn.com", fans = "fan.api.espn.com"
var all: [URLRequest] = []
func only() -> URLRequest {
    let seen = Stub.take()
    all += seen
    check("one request", seen.count == 1, seen.count)
    return seen.first ?? URLRequest(url: URL(string: "about:blank")!)
}

Stub.body = data("board.json")
equal("league answer", await FantasyClient.board(league, session), .success(home))
let boardRequest = only()
equal("league address", boardRequest.url?.absoluteString, "https://\(reads)/apis/v3/games/fba/seasons/2027/segments/0/leagues/1234567?view=mMatchupScore&view=mTeam&view=mStatus&view=mSettings")
equal("league filter", boardRequest.value(forHTTPHeaderField: "x-fantasy-filter"), #"{"schedule":{"filterCurrentMatchupPeriod":{"value":true}}}"#)
equal("league session", boardRequest.value(forHTTPHeaderField: "Cookie"), "espn_s2=secret%2Bvalue")

Stub.body = data("rosters.json")
equal("players answer", await FantasyClient.rosters(league, day: 65, session), .success(rosters))
let rostersRequest = only()
equal("players address", rostersRequest.url?.query, "view=mMatchupScore&view=mMatchup&scoringPeriodId=65")
check("players filter and session", rostersRequest.value(forHTTPHeaderField: "x-fantasy-filter") == boardRequest.value(forHTTPHeaderField: "x-fantasy-filter")
    && rostersRequest.value(forHTTPHeaderField: "Cookie") == "espn_s2=secret%2Bvalue" && rostersRequest.url?.host == reads)

Stub.body = data("nba-schedule.json")
equal("schedule answer", await FantasyClient.gameStarts(season: 2027), .success(starts))
let startsRequest = only()
equal("schedule address", startsRequest.url?.absoluteString, "https://\(reads)/apis/v3/games/fba/seasons/2027?view=proTeamSchedules_wl")
equal("schedule without session or planted cookies", startsRequest.value(forHTTPHeaderField: "Cookie"), nil)

Stub.body = data("leagues.json")
for swid in [me, "00000003-0000-4000-8000-000000000000", "%7B00000003-0000-4000-8000-000000000000%7D"] {
    equal("leagues answer", await FantasyClient.leagues(swid: swid), .success(leagues))
    let request = only()
    equal("leagues address", request.url?.absoluteString, "https://\(fans)/apis/v2/fans/%7B00000003-0000-4000-8000-000000000000%7D?displayHiddenPrefs=true&context=fantasy")
    equal("leagues without session", request.value(forHTTPHeaderField: "Cookie"), nil)
}
equal("an ID that is none is not sent", await FantasyClient.leagues(swid: "../../x?y"), .failure(.refused))
equal("nor an empty one", await FantasyClient.leagues(swid: "{}"), .failure(.refused))
equal("nothing was sent", Stub.take().count, 0)

check("read requests only", all.count == 6 && all.allSatisfy {
    $0.httpMethod == "GET" && $0.httpBody == nil && $0.httpBodyStream == nil && $0.url?.scheme == "https" && [reads, fans].contains($0.url?.host)
})
check("nothing about the user in the client's name", all.allSatisfy { $0.value(forHTTPHeaderField: "User-Agent") == "sports-scores/1.0" }, all.map { $0.allHTTPHeaderFields as Any })
check("other hosts are refused", ["fantasy.espn.com", "www.espn.com", "espn.com", "example.com", "\(reads).example.com", ""].allSatisfy { FantasyClient.testRequest($0, session: nil) == nil })
check("the session goes to one host", FantasyClient.testRequest(fans, session: session) == nil && FantasyClient.testRequest(fans, session: nil) != nil && FantasyClient.testRequest(reads, session: session) != nil)

// Answers that are errors
Stub.body = data("board.json")
for (status, error) in [(401, FantasyError.refused), (403, .refused), (404, .notFound), (429, .http(429)), (500, .http(500)), (204, .http(204))] {
    Stub.status = status
    equal("HTTP \(status)", await FantasyClient.board(league, session), .failure(error))
}
Stub.status = 404
equal("no leagues", await FantasyClient.leagues(swid: me), .success([]))
Stub.status = 401
equal("leagues refused", await FantasyClient.leagues(swid: me), .failure(.refused))
Stub.status = 200
Stub.body = Data("<html>".utf8)
equal("not JSON", await FantasyClient.board(league, session), .failure(.unreadable))
for (code, error) in [(URLError.Code.notConnectedToInternet, FantasyError.offline), (.cancelled, .cancelled), (.timedOut, .network), (.cannotFindHost, .network)] {
    Stub.error = code
    equal("no answer \(code.rawValue)", await FantasyClient.board(league, session), .failure(error))
}
Stub.error = nil
_ = Stub.take()
Stub.body = data("board.json")
for (status, target) in [(302, "https://example.com/x"), (307, "https://\(fans)/x"), (301, "http://\(reads).example.com/")] {
    Stub.status = status
    Stub.redirect = URL(string: target)
    equal("redirect \(status) is an error", await FantasyClient.board(league, session), .failure(.http(status)))
    equal("redirect \(status) is not followed", Stub.take().map { $0.url?.host }, [reads])
}

// MARK: Before the league's first day (seen in a real league on 2026-12-24)

/// The matchups have no players yet, the list of teams has. Its total is of the last game.
func teamList(_ day: Int) -> Data {
    func player(_ id: Int, _ slot: Int, _ total: Double) -> Fields {
        let game: Fields = ["scoringPeriodId": 65, "statSourceId": 0, "statSplitTypeId": 5, "appliedTotal": total, "stats": ["0": 20.0, "6": 8.0]]
        let season: Fields = ["scoringPeriodId": 0, "statSourceId": 0, "statSplitTypeId": 0, "appliedTotal": 1522.0, "stats": ["0": 23.3]]
        return ["lineupSlotId": slot, "playerPoolEntry": ["id": id, "appliedStatTotal": total, "player": ["fullName": "Player \(id)", "injuryStatus": "ACTIVE", "stats": [season, game]] as Fields] as Fields]
    }
    let sides: Fields = ["id": 1, "matchupPeriodId": 10, "home": ["teamId": 1, "totalPoints": 0.0] as Fields, "away": ["teamId": 2, "totalPoints": 0.0] as Fields]
    let teams: [Fields] = [1, 2, 3].map { ["id": $0, "roster": ["entries": [player($0 * 10, 12, 7), player($0 * 10 + 1, 0, 46)]] as Fields] }
    return encode(["status": ["currentMatchupPeriod": 10], "schedule": [sides], "teams": teams] as Fields)
}
let early = try! FantasyParser.rosters(teamList(66), day: 66)
equal("players before the first day", early[1]?.today.map(\.id), [11, 10])
equal("with their places", early[1]?.today.map(\.slot), [FantasySlot(id: 0), .bench])
equal("the last game's points are not today's", early[1]?.today.map(\.points), [0, 0])
equal("nor its numbers", early[1]?.today.compactMap(\.line).count, 0)
equal("no round points yet", early[1]?.round.count, 0)
equal("a team without a matchup has its players", early[3]?.today.count, 2)
let earlyDay = try! FantasyParser.rosters(teamList(65), day: 65)
equal("the day's own points", earlyDay[1]?.today.map(\.points), [46, 7])
equal("the day's own numbers", earlyDay[1]?.today.first?.line?.rebounds, 8)

fantasyLinkTests()

// MARK: Secrets

var dumped = ""
dump(session, to: &dumped)
check("printing the session shows nothing", ["\(session)", String(reflecting: session), dumped, "\(Optional(session) as Any)", "\([session])"].allSatisfy {
    !$0.contains("secret") && !$0.contains("00000003")
}, dumped)

print("\(passed) passed, \(failed.count) failed")
exit(failed.isEmpty ? 0 : 1)
