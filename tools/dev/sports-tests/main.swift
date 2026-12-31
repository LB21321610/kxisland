// Tests of the score logic (see run.sh). Samples are real answers of ESPN and
// Tencent Sports from 2026-12-22 to 24, cut down to a few games and the fields that are read.

import Foundation

let samples = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let catalog = try! JSONDecoder().decode([SportsLeague].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))
var passed = 0
var failed: [String] = []

func check(_ name: String, _ condition: Bool, _ got: @autoclosure () -> Any = "") {
    if condition { passed += 1 } else { failed.append(name); print("FAIL \(name) \(got())") }
}

func equal<T: Equatable>(_ name: String, _ a: T, _ b: T) { check(name, a == b, "got \(a), wanted \(b)") }

func data(_ name: String) -> Data { try! Data(contentsOf: samples.appendingPathComponent(name)) }
func league(_ id: String) -> SportsLeague { catalog.first { $0.id == id } ?? SportsLeague(id: id, name: id, short: id) }
func games(_ name: String, _ id: String) -> [SportsGame] {
    do { return try SportsESPNParser.games(data(name), league: league(id)) } catch { failed.append("\(name) unreadable"); return [] }
}
func date(_ text: String) -> Date { SportsESPNParser.date(text)! }
let toronto = TimeZone(identifier: "America/Toronto")!
let shanghai = TimeZone(identifier: "Asia/Shanghai")!

/// A made-up change to a real game.
func with(_ game: SportsGame, _ change: (inout SportsGame) -> Void) -> SportsGame { var game = game; change(&game); return game }
func score(_ game: SportsGame, _ a: Int, _ b: Int, _ state: SportsGame.State = .live, period: Int = 1, pause: SportsGame.Pause? = nil) -> SportsGame {
    with(game) { $0.sides[0].score = "\(a)"; $0.sides[1].score = "\(b)"; $0.state = state; $0.period = period; $0.pause = pause }
}

// MARK: Catalogue

check("league list is complete", catalog.count > 250)
equal("league IDs are unique", Set(catalog.map(\.id)).count, catalog.count)
check("common leagues come first", catalog.prefix(12).allSatisfy { $0.common == true })
check("common leagues have Chinese names", catalog.filter { $0.common == true }.allSatisfy { $0.zh != nil })
check("no CBA, no CFL", !catalog.contains { $0.id.hasSuffix("/cba") || $0.id == "football/cfl" })
check("college basketball asks for every game", league("basketball/mens-college-basketball").group == "50")

// MARK: Reading

let nba = games("nba-scheduled.json", "basketball/nba")
equal("NBA games", nba.count, 3)
equal("NBA visitors first", nba[0].sides.map(\.abbreviation), ["TOR", "WSH"])
equal("NBA scheduled", nba[0].state, .scheduled)
equal("no score before the start", nba[0].sides[0].score, nil)
equal("NBA start", nba[0].start, date("2026-12-23T00:00Z"))
equal("NBA periods", nba[0].regulation, 4)
equal("game ID", nba[0].id, "basketball/nba#401910169")
check("link to ESPN", nba[0].link?.host == "www.espn.com")

let nfl = games("nfl-week.json", "football/nfl")
equal("NFL final", nfl[0].state, .final)
equal("NFL score", nfl[0].sides.map(\.score), ["31", "21"])
equal("NFL quarters", nfl[0].sides[0].periods.map(\.text), ["14", "7", "7", "3"])
equal("NFL leader", nfl[0].leader, 0)
equal("a finished game has a winner", nfl[0].winner, 0)
var unfinished = nfl[0]
unfinished.state = .live
equal("a live game has a leader", unfinished.leader, 0)
equal("but no winner yet", unfinished.winner, nil)

let soccer = games("soccer-final.json", "soccer/eng.1")[0]
equal("soccer hosts first", soccer.sides.map(\.abbreviation), ["CHE", "AVL"])
equal("soccer FT", soccer.state, .final)
equal("soccer final text", SportsText.final(soccer), "Final")

let penalties = games("soccer-penalties.json", "soccer/concacaf.champions")[0]
equal("penalties text", SportsText.final(penalties), "Final · Penalties")
check("shootout score", penalties.sides.allSatisfy { $0.shootout != nil })
check("level after 120 minutes, still a leader", penalties.sides[0].score == penalties.sides[1].score && penalties.leader != nil)

func only(_ name: String) -> SportsGame {
    let id = (try! JSONSerialization.jsonObject(with: data(name)) as! [String: Any])["league"] as! String
    return games(name, id)[0]
}
equal("overtime", SportsText.final(only("overtime.json")), "Final · OT")
equal("second overtime", SportsText.final(only("overtime2.json")), "Final · 2OT")
equal("extra time", SportsText.final(only("extra-time.json")), "Final · Extra time")
equal("postponed", only("postponed.json").state, .postponed)
equal("cancelled", only("cancelled.json").state, .cancelled)
// Football between quarters: the state still says "in progress".
let quarterOver = games("football-period-end.json", "football/college-football")[0]
check("end of a quarter seen in the wording", quarterOver.isLive && quarterOver.pause == .endOfPeriod && quarterOver.period == 1)
check("overtime column", { let game = only("overtime.json"); return SportsText.column(game.regulation ?? 4, of: game) == "OT" }())

let volleyball = games("volleyball.json", "volleyball/womens-college-volleyball")[0]
equal("sets won", volleyball.sides.map(\.score), ["1", "3"])
equal("points per set", volleyball.sides[1].periods.map(\.text), ["25", "25", "19", "25"])

let cricket = games("cricket-live.json", "cricket/8674")[0]
equal("cricket live", cricket.state, .live)
check("cricket score without overs", cricket.sides.contains { $0.score == "378/5" } && cricket.sides.allSatisfy { !($0.score ?? "").contains("(") }, cricket.sides)
equal("no leader while cricket runs", cricket.leader, nil)
check("cricket winner written as text", !cricket.sides.contains(where: \.isWinner))
equal("one empty event is an empty day", games("empty-event.json", "cricket/8048").count, 0)

let tennis = games("tennis.json", "tennis/wta")
equal("tennis matches", tennis.count, 42)
check("tennis grouped by tournament", Set(tennis.map(\.groupID)).count == 1 && tennis[0].title == "Open BLS de Limoges")
check("tennis score is sets won", tennis.contains { $0.sides.map(\.score) == ["2", "1"] })
check("doubles have two names", tennis.contains { $0.sides[0].abbreviation.contains("/") })
let bouts = games("mma.json", "mma/pfl")
check("bouts have names and no score", bouts.count > 5 && bouts.allSatisfy { $0.sides.allSatisfy { !$0.abbreviation.isEmpty && $0.score == nil } })
check("bouts have winners", bouts.contains { $0.leader != nil })
let f1 = games("f1.json", "racing/f1")
check("F1 shows the race", f1.count == 1 && f1[0].note == "Race" && f1[0].entries.first?.familyName == "Verstappen" && f1[0].period == 58, f1)
let golf = games("golf.json", "golf/pga")[0]
check("golf order and score", golf.entries.first?.value == "-14" && golf.entries.count == 20 && golf.period == 4)
check("ticket shop is not a link", games("nascar.json", "racing/nascar-premier")[0].link == nil)
check("indoor golf is two teams", games("tgl.json", "golf/tgl").first?.sides.map(\.abbreviation) == ["BOS", "MC"])

let everything = (try? SportsESPNParser.games(data("soccer-all.json"), league: SportsCatalog.everything("soccer"))) ?? []
check("page of all competitions: each game in its own", everything.count == 6 && Set(everything.map(\.leagueID)).count > 2 && everything.contains { $0.leagueID == "soccer/ita.super_cup" }, everything.map(\.leagueID))
check("numbers are known for soccer and rugby", catalog.filter { SportsLeague.sharesTeams($0.sport) }.allSatisfy { $0.number != nil })

// Missing and changed fields.
func broken(_ change: (inout [String: Any], inout [String: Any]) -> Void) -> Result<[SportsGame], Error> {
    var root = try! JSONSerialization.jsonObject(with: data("nba-scheduled.json")) as! [String: Any]
    var events = root["events"] as! [[String: Any]]
    var competitions = events[0]["competitions"] as! [[String: Any]]
    change(&events[0], &competitions[0])
    if events[0]["competitions"] != nil { events[0]["competitions"] = competitions }
    root["events"] = events
    let changed = try! JSONSerialization.data(withJSONObject: root)
    return Result { try SportsESPNParser.games(changed, league: league("basketball/nba")) }
}
func count(_ result: Result<[SportsGame], Error>) -> Int { (try? result.get().count) ?? -1 }
equal("no status: that game is left out", count(broken { $0["status"] = nil; $1["status"] = nil }), 2)
equal("no competitors: left out", count(broken { $1["competitors"] = nil }), 2)
equal("one competitor: left out", count(broken { $1["competitors"] = [($1["competitors"] as! [Any])[0]] }), 2)
equal("no date: left out", count(broken { $0["date"] = nil; $1["date"] = nil }), 2)
equal("unknown state: left out", count(broken { $1["status"] = ["type": ["state": "new"]] }), 2)
equal("wrong types: left out", count(broken { $1["competitors"] = "none"; $0["links"] = 3 }), 2)
let bare = try? broken { _, competition in
    competition["competitors"] = (competition["competitors"] as! [[String: Any]]).map { side in
        var side = side
        side["team"] = ["displayName": "Some Team"]
        side["score"] = nil
        return side
    }
    competition["format"] = nil
    competition["status"] = ["type": ["state": "in"]]
}.get()
check("no abbreviation, colour, clock or score still shows", bare?.first?.sides[0].abbreviation == "SOM" && SportsText.status(bare![0], now: Date(), timeZone: toronto) == "In progress")
for text in ["", "[]", "{}", "{\"events\":{}}", "{\"code\":404}", "<html>", "{\"events\":[{\"id\":\"1\",\"competitions\":[{}]}]}"] {
    check("unreadable: \(text.prefix(20))", (try? SportsESPNParser.games(Data(text.utf8), league: league("basketball/nba"))) == nil)
}
equal("no games is not an error", try? SportsESPNParser.games(Data("{\"events\":[]}".utf8), league: league("basketball/nba")).count, 0)

// Colours.
check("black gives way to the second colour", SportsColour.visible("000000", "fdb71a") == 0xFDB71A)
check("two blacks are grey", SportsColour.visible("000000", "000000") == 0x9A9A9A)
check("dark blue is lifted, not replaced", { let c = SportsColour.visible("003e7e", "ffffff")!; return SportsColour.luma(c) >= 0.27 && c & 255 > c >> 16 }())
check("# in front, missing, nonsense", SportsColour.visible("#5086ce", nil) == 0x5086CE && SportsColour.visible(nil, nil) == nil && SportsColour.visible("xyz", "") == nil)
check("every colour is visible", (nba + nfl).flatMap(\.sides).allSatisfy { $0.colour.map { SportsColour.luma($0) >= 0.2 } ?? true })

// Teams.
equal("teams", try? SportsESPNParser.teams(data("teams.json"), league: league("basketball/nba")).count, 8)
equal("next game, cup or league", (try? SportsESPNParser.nextGame(data("team-next.json"), league: league("soccer/eng.1")))??.leagueID, "soccer/eng.1")
check("last week's game is not the next one", (try? SportsESPNParser.nextGame(data("team-next-is-last.json"), league: league("football/nfl"))) == .some(nil))
equal("the schedule has it", (try? SportsESPNParser.scheduledGame(data("team-schedule.json"), league: league("football/nfl")))??.start, date("2026-12-25T21:30Z"))

// Details.
func detail(_ name: String, _ game: SportsGame) -> SportsDetail { (try? SportsESPNParser.detail(data(name), game: game)) ?? SportsDetail() }
let goals = detail("detail-soccer.json", soccer)
check("soccer: goals and cards only", goals.plays.filter { $0.mark == .score }.count == 2 && goals.plays.contains { $0.mark == .redCard } && goals.plays.count == 9, goals.plays.map(\.text))
check("soccer: newest first, with minute and scorer", goals.plays.last?.time == "9'" && goals.plays.last?.side == 1 && goals.plays.last?.text.hasPrefix("Alysson") == true, goals.plays.last as Any)
equal("soccer halves", goals.periods.map { $0.map(\.text) }, [["0", "0"], ["2", "0"]])
check("NFL scoring plays", detail("detail-nfl.json", nfl[0]).plays.count == 8 && detail("detail-nfl.json", nfl[0]).plays.last?.score == "7–0")
let hockey = games("nhl-final.json", "hockey/nhl")[0]
check("hockey goals only", detail("detail-nhl.json", hockey).plays.count == 3 && detail("detail-nhl.json", hockey).plays.last?.time == "P2 7:31", detail("detail-nhl.json", hockey).plays.map(\.time))
let rugby = games("rugby-final.json", "rugby/17567")[0]
check("rugby tries", detail("detail-rugby.json", rugby).plays.count > 5 && detail("detail-rugby.json", rugby).plays.last?.text == "Jamie Dobie · try", detail("detail-rugby.json", rugby).plays.last as Any)
let basketball = games("nba-final.json", "basketball/nba")[0]
check("basketball: latest plays", detail("detail-nba.json", basketball).isLatestOnly && !detail("detail-nba.json", basketball).plays.isEmpty)
check("detail without anything", (try? SportsESPNParser.detail(Data("{\"header\":{\"competitions\":[{}]}}".utf8), game: soccer)) == SportsDetail())
check("detail unreadable", (try? SportsESPNParser.detail(Data("{}".utf8), game: soccer)) == nil)

// MARK: Days and times

let noon = date("2026-12-22T17:00Z") // 12:00 in Toronto, 01:00 on the 23rd in Shanghai
equal("source days in Toronto", SportsCalendar.feedDays(now: noon, timeZone: toronto), ["20261222"])
equal("late games just after midnight", SportsCalendar.feedDays(now: date("2026-12-22T06:00Z"), timeZone: toronto), ["20261221", "20261222"])
equal("two source days for Shanghai", SportsCalendar.feedDays(now: noon, timeZone: shanghai), ["20261222", "20261223"])
check("tonight's NBA is today in Toronto", SportsRules.isToday(nba[0], now: noon, timeZone: toronto))
check("and the 23rd in Shanghai", SportsRules.isToday(nba[0], now: noon, timeZone: shanghai) && !SportsRules.isToday(nba[0], now: date("2026-12-22T12:00Z"), timeZone: shanghai))
equal("local time", SportsText.start(nba[0], now: noon, timeZone: toronto), "19:00")
equal("local time in Shanghai", SportsText.start(nba[0], now: noon, timeZone: shanghai), "08:00")
let mlb = games("mlb-next-season.json", "baseball/mlb")
check("next season is not today", mlb.allSatisfy { !SportsRules.isToday($0, now: noon, timeZone: toronto) })
check("last month is not today", games("csl-off-season.json", "soccer/chn.1").allSatisfy { !SportsRules.isToday($0, now: noon, timeZone: toronto) })
check("no invented time", !mlb[0].hasTime && SportsText.start(mlb[0], now: noon, timeZone: toronto) == "Feb 19 Time TBD", SportsText.start(mlb[0], now: noon, timeZone: toronto))
equal("nor the day before further west", SportsText.start(mlb[0], now: noon, timeZone: TimeZone(identifier: "America/Vancouver")!), "Feb 19 Time TBD")
let late = with(basketball) { $0.start = date("2026-12-22T03:30Z"); $0.state = .live }
check("a game past midnight is still today", SportsRules.isToday(late, now: date("2026-12-22T06:30Z"), timeZone: toronto))
check("and for a while once it is over", SportsRules.isToday(with(late) { $0.state = .final }, now: date("2026-12-22T06:30Z"), timeZone: toronto))
check("not the next noon", !SportsRules.isToday(with(late) { $0.state = .final }, now: noon, timeZone: toronto))

// 10 to 13 December, over: on its last day the order stays, wherever that day ends.
func golfIsToday(_ now: String, _ zone: TimeZone) -> Bool { SportsRules.isToday(golf, now: date(now), timeZone: zone) }
let losAngeles = TimeZone(identifier: "America/Los_Angeles")!
equal("a finished tournament stays through its last day", ["2026-12-13T15:00Z", "2026-12-13T23:00Z", "2026-12-14T04:59Z"].map { golfIsToday($0, toronto) }, [true, true, true])
check("not the day after", !golfIsToday("2026-12-14T05:01Z", toronto))
check("until midnight further west", golfIsToday("2026-12-14T07:59Z", losAngeles) && !golfIsToday("2026-12-14T08:01Z", losAngeles))
check("it ends on Monday in Shanghai", golfIsToday("2026-12-13T23:00Z", shanghai) && !golfIsToday("2026-12-14T16:01Z", shanghai))

// Began on the 22nd, no last day given, seen to end on the 24th.
let test = with(cricket) { $0.state = .final }
func testIsToday(_ now: String, endedAt: String?) -> Bool { SportsRules.isToday(test, now: date(now), timeZone: toronto, endedAt: endedAt.map(date)) }
check("a Test stays for a while once it is over", testIsToday("2026-12-24T15:00Z", endedAt: "2026-12-24T15:00Z") && testIsToday("2026-12-24T20:59Z", endedAt: "2026-12-24T15:00Z"))
check("and then goes", !testIsToday("2026-12-24T21:01Z", endedAt: "2026-12-24T15:00Z"))
check("not when nobody saw it end", !testIsToday("2026-12-24T15:00Z", endedAt: nil))
check("last night's game, seen over this morning, is not today", !SportsRules.isToday(with(late) { $0.state = .final }, now: noon, timeZone: toronto, endedAt: noon))

// MARK: Status text

func text(_ game: SportsGame) -> String { SportsText.status(game, now: noon, timeZone: toronto) }
let live = with(score(nba[0], 98, 102, period: 3)) { $0.clock = "5:20" }
equal("quarter and clock", text(live), "Q3 5:20")
equal("overtime clock", text(with(live) { $0.period = 6 }), "2OT 5:20")
equal("halftime", text(with(live) { $0.pause = .halftime; $0.period = 2 }), "Halftime")
equal("end of a quarter", text(with(live) { $0.pause = .endOfPeriod }), "End of Q3")
equal("soccer minute", text(with(score(soccer, 1, 0)) { $0.clock = "67'" }), "67'")
equal("baseball", text(with(score(mlb[1], 1, 0, period: 3)) { $0.detail = "Bot 3rd"; $0.clock = "0:00" }), "Bot 3")
equal("volleyball has no clock", text(with(score(volleyball, 1, 1, period: 3)) { $0.clock = "0:00" }), "Set 3")

// MARK: Order

let raptors = SportsTeam(leagueID: "basketball/nba", teamID: "28", abbreviation: "TOR", name: "Toronto Raptors")
let warriors = SportsTeam(leagueID: "basketball/nba", teamID: "9", abbreviation: "GS", name: "Golden State Warriors")
let mixed = [nfl[0], nba[0], nba[2], score(nba[1], 10, 12)]
equal("live, coming, over", SportsRules.sorted(mixed, teams: []).map(\.id), [nba[1], nba[0], nba[2], nfl[0]].map(\.id))
equal("teams first, in their order", SportsRules.sorted(mixed, teams: [warriors, raptors]).map(\.id), [nba[2], nba[0], nba[1], nfl[0]].map(\.id))
check("same ID in another league is another team", !SportsTeam(leagueID: "basketball/mens-college-basketball", teamID: "28", abbreviation: "", name: "").plays(in: nba[0]))
check("a club in a cup is the same club", SportsTeam(leagueID: "soccer/eng.1", teamID: "363", abbreviation: "CHE", name: "Chelsea").plays(in: with(soccer) { _ in }) && SportsTeam(leagueID: "soccer/uefa.champions", teamID: "363", abbreviation: "CHE", name: "Chelsea").plays(in: soccer))

// MARK: Closed notch

func closed(_ games: [SportsGame], pick: SportsGame? = nil, teams: [SportsTeam] = [], hidden: Set<String> = [], finished: [String: Date] = [:], now: Date = noon) -> String? {
    SportsRules.closedGame(games, pick: pick?.id, teams: teams, hidden: hidden, finishedAt: finished, now: now)?.id
}
let torLive = score(nba[0], 98, 102, period: 4), detLive = score(nba[1], 50, 48, period: 2), gsLive = score(nba[2], 3, 0)
equal("nothing followed, nothing shown", closed([torLive, detLive]), nil)
equal("team's game once it runs", closed([torLive, detLive], teams: [raptors]), torLive.id)
equal("not before", closed([nba[0]], teams: [raptors]), nil)
equal("picked game first", closed([torLive, detLive], pick: detLive, teams: [raptors]), detLive.id)
equal("picked but not started: the team's game", closed([torLive, nba[1]], pick: nba[1], teams: [raptors]), torLive.id)
equal("order of the teams", closed([torLive, gsLive], teams: [warriors, raptors]), gsLive.id)
equal("this one hidden, the next team's shows", closed([torLive, gsLive], teams: [raptors, warriors], hidden: [torLive.id]), gsLive.id)
let torFinal = score(nba[0], 110, 112, .final, period: 4)
equal("nine minutes after the end", closed([torFinal], teams: [raptors], finished: [torFinal.id: noon.addingTimeInterval(-540)]), torFinal.id)
equal("eleven minutes after", closed([torFinal], teams: [raptors], finished: [torFinal.id: noon.addingTimeInterval(-660)]), nil)
equal("an end nobody saw", closed([torFinal], teams: [raptors]), nil)
equal("called off", closed([with(torLive) { $0.state = .cancelled }], pick: torLive), nil)
equal("a race with a lap", closed([with(f1[0]) { $0.state = .live }], pick: f1[0]), f1[0].id)
equal("a race without one", closed([with(f1[0]) { $0.state = .live; $0.period = 0 }], pick: f1[0]), nil)
func choice(_ game: SportsGame, pick: SportsGame? = nil, teams: [SportsTeam] = [], hidden: Set<String> = [], shown: SportsGame? = nil) -> SportsRules.ClosedChoice {
    SportsRules.closedChoice(game, pick: pick, teams: teams, hidden: hidden, shown: shown?.id)
}
equal("button off", choice(torLive), .off)
equal("button on when picked", choice(torLive, pick: torLive), .on)
equal("button on for a team's game", choice(nba[0], teams: [raptors]), .on)
equal("button off when hidden", choice(nba[0], teams: [raptors], hidden: [nba[0].id]), .off)
equal("the picked game runs: another one is off, it can be brought forward", choice(nba[0], pick: gsLive, teams: [raptors]), .off)
equal("the picked game is over: the team's next one is on", choice(nba[0], pick: with(gsLive) { $0.state = .final }, teams: [raptors]), .on)
equal("button off while another one shows", choice(gsLive, teams: [raptors, warriors], shown: torLive), .off)

// MARK: Asking again

func wait(_ games: [SportsGame], bytes: Int = 60_000, onScreen: Bool = false) -> Int { Int(SportsRules.delay(games, bytes: bytes, isOnScreen: onScreen, now: noon)) }
func starting(in seconds: TimeInterval) -> SportsGame { with(nba[0]) { $0.start = noon.addingTimeInterval(seconds) } }
equal("live: 10 s", wait([torLive, nba[1]]), 10)
equal("live, large answer: 30 s", wait([torLive], bytes: 1_500_000), 30)
equal("a minute before the start", wait([starting(in: 2 * 3600)]), 7140)
equal("on screen, half an hour at most", wait([starting(in: 2 * 3600)], onScreen: true), 1800)
equal("due any moment", wait([starting(in: 20)]), 20)
equal("late by ten minutes", wait([starting(in: -600)]), 20)
equal("late by an hour", wait([starting(in: -3600)]), 300)
equal("all over: hours", wait([torFinal]), 10800)
equal("no games: hours", wait([]), 10800)
equal("the planned wait of a late game still reports its start", SportsRules.isComparable(starting(in: -3600), gap: TimeInterval(wait([starting(in: -3600)]))), true)
equal("same without a start time", SportsRules.isComparable(mlb[0], gap: TimeInterval(wait([mlb[0]]))), true)
equal("a start after hours asleep is not news", SportsRules.isComparable(starting(in: -3600), gap: 3 * 3600), false)
equal("a live game is compared within 75 s", [75, 76].map { SportsRules.isComparable(torLive, gap: $0) }, [true, false])
equal("rain delay: a minute", wait([with(torLive) { $0.pause = .delayed }]), 60)
equal("no time yet: half an hour", wait([mlb[0]]), 1800)
func due(_ games: [SportsGame], _ ids: Set<String>?, onScreen: Bool = false) -> Int {
    Int(SportsRules.due(answeredAt: noon, games: games, ids: ids, bytes: 60_000, isOnScreen: onScreen).timeIntervalSince(noon))
}
equal("a second team's live game brings the page forward", [due([torLive, nba[1]], []), due([torLive, nba[1]], [torLive.id])], [10800, 10])
equal("so does the tab, before a start", [due([starting(in: 300)], []), due([starting(in: 300)], nil, onScreen: true)], [10800, 240])
equal("last night's live game is followed to its end", [6, 23, 25].map { SportsRules.mayStillRun(torLive, now: torLive.start.addingTimeInterval($0 * 3600)) }, [true, true, false])
check("once over it is not", !SportsRules.mayStillRun(torFinal, now: torFinal.start.addingTimeInterval(3600)))
check("a tournament's days answer the same", !tennis.isEmpty && SportsRules.repeats(tennis, in: tennis))
check("a fight night is only on its own day", !bouts.isEmpty && !SportsRules.repeats(bouts, in: []))
check("a match only the earlier day has", !SportsRules.repeats(tennis, in: Array(tennis.dropFirst())))
check("an empty day says nothing", !SportsRules.repeats([], in: tennis))
equal("Sunday morning in Shanghai still asks for Saturday's fights", SportsCalendar.feedDays(now: date("2026-12-13T02:00Z"), timeZone: shanghai), ["20261212", "20261213"])
equal("failures wait longer", (1...6).map { Int(SportsRules.retryDelay(failures: $0, limited: false)) }, [20, 40, 80, 160, 300, 300])
equal("without a connection, keep trying", SportsRules.failures(4, after: .offline("")), 1)
equal("other failures add up", SportsRules.failures(4, after: .network("timed out")), 5)
equal("told to slow down", Int(SportsRules.retryDelay(failures: 1, limited: true)), 300)

// MARK: News

func news(_ frames: [SportsGame], from marks: SportsMarks = SportsMarks(), every seconds: TimeInterval = 10) -> [SportsNews.Kind] {
    var marks = marks
    return zip(frames, frames.dropFirst()).enumerated().compactMap { index, pair in
        marks.news(from: pair.0, to: pair.1, now: noon.addingTimeInterval(Double(index) * seconds))?.kind
    }
}
let before = with(soccer) { $0.state = .scheduled; $0.period = 0; $0.sides[0].score = nil; $0.sides[1].score = nil }
equal("a whole soccer game", news([before, score(soccer, 0, 0), score(soccer, 0, 1), score(soccer, 0, 1, pause: .halftime), score(soccer, 0, 1, period: 2), score(soccer, 1, 1, period: 2), score(soccer, 1, 1, .final, period: 2)]),
      [.start, .score(side: 1), .periodEnd(1), .score(side: 0), .final])
equal("two goals between looks are one", news([score(soccer, 0, 0), score(soccer, 1, 1)]), [.score(side: nil)])
equal("goal and halftime are one", news([score(soccer, 0, 0), score(soccer, 1, 0, pause: .halftime)]), [.periodEnd(1)])
equal("goal and final whistle are one", news([score(soccer, 0, 0, period: 2), score(soccer, 1, 0, .final, period: 2)]), [.final])
equal("taken back: nothing", news([score(soccer, 1, 0), score(soccer, 0, 0)]), [])
equal("the source repeats itself", news([score(soccer, 0, 0), score(soccer, 1, 0), score(soccer, 0, 0), score(soccer, 1, 0)]), [.score(side: 0)])
equal("a new goal after one taken back", news([score(soccer, 0, 0), score(soccer, 1, 0), score(soccer, 0, 0), score(soccer, 0, 0), score(soccer, 1, 0)], every: 60), [.score(side: 0), .score(side: 0)])
let nbaBefore = nba[0]
equal("basketball: start, ends, final", news([nbaBefore, score(nba[0], 2, 0), score(nba[0], 30, 28, pause: .endOfPeriod), score(nba[0], 33, 28, period: 2), score(nba[0], 60, 55, period: 2, pause: .halftime), score(nba[0], 62, 55, period: 3), score(nba[0], 90, 85, period: 4), score(nba[0], 100, 98, .final, period: 4)]),
      [.start, .periodEnd(1), .periodEnd(2), .periodEnd(3), .final])
equal("overtime", news([score(nba[0], 100, 100, period: 4), score(nba[0], 100, 100, period: 4, pause: .endOfPeriod), score(nba[0], 102, 100, period: 5), score(nba[0], 110, 104, .final, period: 5)]), [.periodEnd(4), .final])
equal("baseball: no innings", news([score(mlb[1], 0, 0), score(mlb[1], 0, 0, period: 2), score(mlb[1], 1, 0, period: 2)]), [.score(side: 0)])
equal("end of a quarter in the wording is told at once", news([with(quarterOver) { $0.pause = nil }, quarterOver, with(quarterOver) { $0.pause = nil; $0.period = 2 }]), [.periodEnd(1)])
equal("the last period with a winner is the final", news([score(nba[0], 98, 100, period: 4), score(nba[0], 98, 100, period: 4, pause: .endOfPeriod), score(nba[0], 98, 100, .final, period: 4)]), [.final])
equal("volleyball: sets, not points", news([score(volleyball, 0, 0), score(volleyball, 0, 1, period: 2), score(volleyball, 1, 1, period: 3)]), [.periodEnd(1), .periodEnd(2)])
equal("postponed or stopped: nothing", news([before, with(before) { $0.state = .postponed }]), [])
equal("found running: no start", news([score(soccer, 1, 0, period: 2), score(soccer, 1, 0, period: 2)]), [])
var kept = SportsMarks()
_ = kept.news(from: before, to: score(soccer, 0, 0), now: noon)
equal("not again after a relaunch", news([before, score(soccer, 0, 0)], from: SportsMarks(kept.entries)), [])
kept.prune(noon.addingTimeInterval(4 * 86400))
check("old marks go", kept.entries.isEmpty)

// MARK: Tencent

let table = SportsTencentTable.shared!
check("every league of Tencent's is in the list", table.leagues.keys.allSatisfy(SportsCatalog.isKnown), table.leagues.keys)
check("its teams have all five parts", table.teams.values.allSatisfy { $0.values.allSatisfy { $0.count == 5 && !$0[0].isEmpty && !$0[1].isEmpty && !$0[2].isEmpty } })
check("no team twice in a league", table.teams.allSatisfy { Set($0.value.values.map { $0[0] }).count == $0.value.count })
equal("teams for the picker", ["basketball/nba", "football/nfl", "soccer/eng.1"].map { table.teams(league($0)).count }, [30, 32, 20])

func tencent(_ name: String, _ id: String) -> [SportsGame] {
    do { return try SportsTencentParser.games(data(name), league: league(id), table: table) } catch { failed.append("\(name) unreadable"); return [] }
}
let qqNBA = tencent("tencent-nba.json", "basketball/nba")
let qqToronto = qqNBA.first { $0.start == date("2026-12-23T00:00Z") }!
equal("no replays, no shows", qqNBA.count, 5)
equal("same teams, same order as ESPN", qqToronto.sides.map(\.id), nba[0].sides.map(\.id))
equal("same short names", qqToronto.sides.map(\.abbreviation), ["TOR", "WSH"])
equal("score", qqToronto.sides.map(\.score), ["102", "109"])
equal("winner", qqToronto.leader, 1)
equal("overtimes", qqNBA.prefix(2).map(SportsText.final), ["Final · OT", "Final · 2OT"])
let qqCollege = tencent("tencent-college.json", "basketball/mens-college-basketball")
let qqLive = qqCollege.first { $0.isLive }!
equal("to be decided is left out", qqCollege.map(\.state), [.postponed, .live])
equal("host on the left there: visitors first here", qqLive.sides.map(\.abbreviation), ["NJIT", "WAG"])
equal("live without a clock", SportsText.status(qqLive, now: noon, timeZone: toronto), "1st half")
let qqSoccer = tencent("tencent-soccer.json", "soccer/usa.1").last!
equal("penalties", [SportsText.final(qqSoccer), "\(qqSoccer.sides.map { $0.shootout ?? -1 })", "\(qqSoccer.leader ?? -1)"], ["Final · Penalties", "[2, 4]", "1"])
equal("cancelled", tencent("tencent-mlb.json", "baseball/mlb").map(\.state), [.cancelled])

/// The college game with other words for its period.
func words(_ quarter: String, _ time: String = "", _ sport: String = "basketball/nba") -> SportsGame? {
    let column = table.leagues[sport]!.column
    let game: [String: Any] = ["mid": "1", "competitionId": column, "matchPeriod": "1", "startTime": "2026-12-23 08:00:00", "leftId": "x1", "leftName": "甲", "leftGoal": "1",
                               "rightId": "x2", "rightName": "乙", "rightGoal": "0", "quarter": quarter, "quarterTime": time]
    let answer = try! JSONSerialization.data(withJSONObject: ["code": 0, "data": ["2026-12-23": [game]]])
    return try? SportsTencentParser.games(answer, league: league(sport), table: table).first
}
func shown(_ game: SportsGame?) -> String { game.map { SportsText.status($0, now: noon, timeZone: toronto) } ?? "-" }
equal("periods in words", ["第3节", "第三节", "第1节结束", "中场休息", "加时1", "加时2", "", "什么"].map { shown(words($0)) },
      ["Q3", "Q3", "End of Q1", "Halftime", "OT", "2OT", "In progress", "In progress"])
equal("a clock, should one come", [shown(words("第3节", "05:20")), shown(words("第3节", "00:00")), shown(words("下半场", "67:12", "soccer/eng.1")), shown(words("下半场", "", "soccer/eng.1"))], ["Q3 5:20", "Q3", "67'", "2nd half"])
check("an unknown team never passes for ESPN's", words("第3节")!.sides.allSatisfy { $0.id.hasPrefix("qq:") })

func reads(_ text: String) -> Int? { try? SportsTencentParser.games(Data(text.utf8), league: league("basketball/nba"), table: table).count }
equal("no games is an empty day", reads(#"{"code":0,"data":{}}"#), 0)
equal("an error, a web page or games without the known fields are not", [reads(#"{"code":51,"data":null}"#), reads("<html>"), reads(#"{"code":0,"data":{"2026-12-23":[{"competitionId":"100000"}]}}"#)], [nil, nil, nil])

// Asking: Beijing's days that hold ESPN's day.
let sourceDay = SportsCalendar.date(sourceDay: "20261222")!
equal("a source day starts at midnight Eastern", sourceDay, date("2026-12-22T05:00Z"))
equal("asks for both days", SportsTencent.url("100000", from: sourceDay, to: sourceDay.addingTimeInterval(86399))?.query, "startTime=2026-12-22&endTime=2026-12-23&columnId=100000&index=1")
equal("ESPN's two addresses", [SportsHost.espn, .espnWeb].map { SportsClient.scoreboardURL(league("basketball/nba"), day: "20261222", host: $0)?.host }, ["site.api.espn.com", "site.web.api.espn.com"])
let arsenal = SportsTeam(leagueID: "soccer/eng.1", teamID: "359", abbreviation: "ARS", name: "Arsenal")
equal("a club's competitions", SportsTencent.leagues(for: arsenal).map(\.id), ["soccer/eng.1", "soccer/uefa.champions", "soccer/uefa.europa", "soccer/afc.champions"])
equal("a league Tencent does not have", SportsTencent.leagues(for: league("hockey/nhl"), teams: []).count, 0)
let galatasaray = SportsTeam(leagueID: "soccer/tur.1", teamID: "432", abbreviation: "GAL", name: "Galatasaray")
func allSoccer(_ teams: [SportsTeam]) -> [String] { SportsTencent.leagues(for: SportsCatalog.everything("soccer"), teams: teams).map(\.id) }
equal("the page of all competitions: the teams' leagues and the cups", allSoccer([arsenal, raptors]), ["soccer/eng.1", "soccer/uefa.champions", "soccer/uefa.europa", "soccer/afc.champions"])
equal("Tencent does not stand in when it lacks a followed team's league", [allSoccer([galatasaray]), allSoccer([arsenal, galatasaray])], [[], []])

// One game, two sources.
let kept1 = SportsRules.keepingIDs([qqToronto], known: nba, pick: nil)[0]
check("keeps ESPN's ID, stays Tencent's", kept1.id == nba[0].id && kept1.eventID == qqToronto.eventID && kept1.source == .tencent)
equal("and the other way round", SportsRules.keepingIDs(nba, known: [qqToronto], pick: nil).map(\.id), [qqToronto.id, nba[1].id, nba[2].id])
equal("the picked game's ID wins", SportsRules.keepingIDs([nba[0]], known: nba, pick: qqToronto)[0].id, qqToronto.id)
equal("the next day's game is another", SportsRules.keepingIDs([with(qqToronto) { $0.start += 86400 }], known: nba, pick: nil)[0].id, qqToronto.id)
// Teams still to be decided: ESPN gives them all the same two numbers.
let undecided = games("undecided.json", "basketball/mens-college-basketball")
equal("undecided teams share their numbers", undecided.map { $0.sides.map(\.id) }, [["-2", "-1"], ["-2", "-1"], ["-2", "-1"]])
equal("one of them picked: the others keep their IDs", SportsRules.keepingIDs(undecided, known: [], pick: undecided[0]).map(\.id), undecided.map(\.id))
equal("or opened", SportsRules.keepingIDs(undecided, known: [undecided[2]], pick: nil).map(\.id), undecided.map(\.id))
let halfDecided = [(0, "2305"), (1, "150")].map { index, team in with(undecided[index]) { $0.sides[1] = SportsSide(id: team, abbreviation: team, name: team); $0.start += Double(index) * 1800 } }
equal("one team known, the other not", SportsRules.keepingIDs(halfDecided, known: [], pick: halfDecided[0]).map(\.id), halfDecided.map(\.id))
let cupTies = ["401950953", "401950954"].map { id in with(nba[0]) { $0.id = "soccer/eng.trophy#\(id)"; $0.sides[0] = SportsSide(id: "131556", abbreviation: "TBD", name: "TBD Home"); $0.sides[1] = SportsSide(id: id, abbreviation: "X", name: id) } }
    .map { game in SportsGame(id: game.id, leagueID: "soccer/eng.trophy", eventID: game.eventID, start: game.start, state: .scheduled, sides: game.sides) }
equal("football has another number for them", SportsRules.keepingIDs(cupTies, known: [], pick: cupTies[0]).map(\.id), cupTies.map(\.id))
let sameTeamSoon = with(nba[1]) { $0.sides[0] = nba[0].sides[0]; $0.start = nba[0].start + 3600 }
equal("two games of one source are two games", SportsRules.keepingIDs([sameTeamSoon], known: [nba[0]], pick: nba[0])[0].id, nba[1].id)
equal("a game first known by Tencent keeps that ID in ESPN's next answers", SportsRules.keepingIDs([nba[0]], known: [with(nba[0]) { $0.id = qqToronto.id }], pick: nil)[0].id, qqToronto.id)
equal("a followed team is found", SportsTeam(leagueID: "basketball/nba", teamID: "28", abbreviation: "TOR", name: "Toronto Raptors").plays(in: qqToronto), true)
let savedPick = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(SportsPick(game: nba[0]))) as! [String: Any]
check("a pick saved by an older version still opens", (savedPick["game"] as! [String: Any])["source"] == nil && (try? JSONDecoder().decode(SportsPick.self, from: JSONSerialization.data(withJSONObject: savedPick)))?.game == nba[0])

// Which address first.
func order(_ route: SportsRoute, _ main: SportsSource = .espn, scope: String = "a", tencent: Bool = true, after seconds: TimeInterval = 1) -> [SportsHost] {
    route.order(main, scope: scope, hasTencent: tencent, now: noon.addingTimeInterval(seconds))
}
var route = SportsRoute()
equal("ESPN chosen", order(route), [.espn, .espnWeb, .tencent])
equal("Tencent chosen", order(route, .tencent), [.tencent, .espn, .espnWeb])
equal("Tencent chosen, but it does not have the league", order(route, .tencent, tencent: false), [.espn, .espnWeb])
route.failed(.espn, scope: "a", error: .http(403), now: noon)
equal("refused: last for a quarter of an hour, for every league", [order(route), order(route, scope: "b"), order(route, after: 899), order(route, after: 901)],
      [[.espnWeb, .tencent, .espn], [.espnWeb, .tencent, .espn], [.espnWeb, .tencent, .espn], [.espn, .espnWeb, .tencent]])
route.failed(.espnWeb, scope: "a", error: .network("timed out"), now: noon)
equal("both of ESPN's fail: Tencent", [order(route), order(route, after: 61)], [[.tencent, .espn, .espnWeb], [.espnWeb, .tencent, .espn]])
route.failed(.espnWeb, scope: "b", error: .network("timed out"), now: noon.addingTimeInterval(1))
equal("failing together counts once", order(route, after: 61), [.espnWeb, .tencent, .espn])
route.failed(.espnWeb, scope: "a", error: .network("timed out"), now: noon.addingTimeInterval(61))
equal("again: longer", [order(route, after: 180), order(route, after: 182)], [[.tencent, .espn, .espnWeb], [.espnWeb, .tencent, .espn]])
route.answered(.espnWeb, scope: "a")
equal("an answer clears it", order(route, after: 62), [.espnWeb, .tencent, .espn])
route = SportsRoute()
route.failed(.tencent, scope: "a", error: .unreadable, now: noon)
equal("unreadable: this league only", [order(route, .tencent), order(route, .tencent, scope: "b")], [[.espn, .espnWeb, .tencent], [.tencent, .espn, .espnWeb]])
let calm = route
route.failed(.espn, scope: "a", error: .offline(""), now: noon)
route.failed(.espn, scope: "a", error: .cancelled, now: noon)
equal("offline or no longer wanted is nobody's fault", route, calm)

// MARK: Real frames

let frames = ((try? FileManager.default.contentsOfDirectory(atPath: samples.appendingPathComponent("live").path)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
if !frames.isEmpty {
    var looks: [String: SportsGame] = [:]
    var marks = SportsMarks()
    var told: [String: [SportsNews.Kind]] = [:]
    for (index, name) in frames.enumerated() {
        for game in games("live/\(name)", name.hasPrefix("nhl") ? "hockey/nhl" : "basketball/mens-college-basketball") {
            if let old = looks[game.id], let news = marks.news(from: old, to: game, now: noon.addingTimeInterval(Double(index) * 20)) { told[game.id, default: []].append(news.kind) }
            looks[game.id] = game
        }
    }
    for (id, kinds) in told.sorted(by: { $0.key < $1.key }) { print("  recorded \(id): \(kinds.map { "\($0)" }.joined(separator: ", "))") }
    check("recorded games bring news", !told.isEmpty)
    // ESPN says "End of 2nd half" half a minute before "Final": told once.
    equal("a real game: halftime and final", told["basketball/mens-college-basketball#401919013"] ?? [], [.periodEnd(1), .final])
    check("nothing twice", told.values.allSatisfy { kinds in kinds.filter { $0 == .start }.count <= 1 && kinds.filter { $0 == .final }.count <= 1 })
}

// MARK: Pages on another website

// A made-up website: its rules, and a schedule in its own words. A game finds
// its row by league, both teams and the start — the teams in either order,
// since a game's sides put the hosts first in soccer and the visitors first in
// the North American sports.
let pack = SportsLinkPack(
    schedule: URL(string: "https://games.example/")!, hosts: ["games.example", "www.games.example"],
    page: "https://games.example/g/{id}", userAgent: "tests", zone: "Asia/Shanghai", tolerance: 900,
    row: "<tr ", dayRow: "class=\"day\"", gameRow: "class=\"game\"",
    day: #"(\d{4}-\d{2}-\d{2})"#, id: #"data-n="(\d+)""#, clock: #"<b>([\d:]+)"#, league: #"<i>([^<]+)"#,
    side: #"<td([^>]*)>([^<]*)</td>"#, sideTitle: #"title="([^"]*)""#,
    leagues: ["basketball/nba": "NBA", "soccer/eng.1": "英超"],
    teams: ["cleveland cavaliers": ["骑士"], "washington wizards": ["奇才"], "boston celtics": ["凯尔特人"],
            "new york knicks": ["尼克斯"], "aston villa": ["阿斯顿维拉"], "leeds united": ["利兹联"]],
    text: ["en": ["find": "Find"], "zh-Hans": ["find": "查找"]])

func row(_ id: String, _ clock: String, league: String = "NBA", home: String = "奇才", away: String = "骑士") -> String {
    "<tr class=\"game\" data-n=\"\(id)\"><b>\(clock)</b><i>\(league) </i><td title=\"\(home)\">short</td><td> \(away) </td></tr>"
}
func shortSchedule(_ rows: String, day: String = "2026-12-24") -> [SportsLinkPack.Match] {
    pack.matches("<table><tr class=\"day\">\(day)</tr>\(rows)</table>")
}
let schedule = shortSchedule(row("134688", "08:00") + row("7", "") + "<tr class=\"other\"></tr>")
    + shortSchedule(row("133610", "20:30", league: "英超第17轮", home: "阿斯顿维拉", away: "利兹联"), day: "2026-12-26")
equal("links: rows read, one without a clock left out", schedule.map(\.id), ["134688", "133610"])
equal("links: the title is the name, else the text", schedule.first.map { [$0.home, $0.away, $0.league] } ?? [], ["奇才", "骑士", "NBA"])
equal("links: the clock is in the site's zone", schedule.first?.start, date("2026-12-24T00:00Z"))

// Sealed: opens with its password only, and not once a byte has changed.
let sealed = pack.sealed(password: "correct horse battery")!
equal("links: opens with the password", SportsLinkPack.open(sealed, password: "correct horse battery"), pack)
equal("links: not with another one", SportsLinkPack.open(sealed, password: "correct horse batterz"), nil)
equal("links: not when damaged", SportsLinkPack.open(sealed.dropLast() + [sealed.last! ^ 1], password: "correct horse battery"), nil)
equal("links: not when empty", SportsLinkPack.open(Data(), password: "correct horse battery"), nil)
check("links: sealed twice is not the same file", pack.sealed(password: "correct horse battery") != sealed)
check("links: nothing to read in the file", sealed.range(of: Data("games.example".utf8)) == nil)
equal("links: words by language, English otherwise", [pack.text("find", language: "zh-Hans"), pack.text("find", language: "fr"), pack.text("none", language: "en")], ["查找", "Find", ""])

func page(_ game: SportsGame, _ rows: [SportsLinkPack.Match] = schedule) -> String? {
    guard let row = pack.match(game, in: rows) else { return nil }
    return pack.pageURL(row.id)?.absoluteString
}

// A real game on both sides: Cleveland at Washington, 08:00 in Beijing on the
// 24th. The page is the row's own number.
let cleveland = with(nba[0]) {
    $0.sides = [SportsSide(id: "5", abbreviation: "CLE", name: "Cleveland Cavaliers"),
                SportsSide(id: "27", abbreviation: "WSH", name: "Washington Wizards")]
    $0.start = date("2026-12-24T00:00Z")
    $0.state = .scheduled
}
let clevelandPage = URL(string: "https://games.example/g/134688")!
equal("links: a game finds its page", page(cleveland), clevelandPage.absoluteString)
equal("links: the sides the other way round are the same game",
      page(with(cleveland) { $0.sides = [cleveland.sides[1], cleveland.sides[0]] }), clevelandPage.absoluteString)
equal("links: the page is the row's number", pack.pageURL("134688")?.absoluteString, clevelandPage.absoluteString)
equal("links: no number, no page", pack.pageURL("13x4"), nil)

// Football: the hosts come first in the game too, and the same match is on
// the site under "阿斯顿维拉" at 20:30 in Beijing.
let villa = with(soccer) {
    $0.sides = [SportsSide(id: "363", abbreviation: "AVL", name: "Aston Villa"),
                SportsSide(id: "345", abbreviation: "LEE", name: "Leeds United")]
    $0.start = date("2026-12-26T12:30Z")
    $0.state = .scheduled
}
let villaPage = URL(string: "https://games.example/g/133610")!
equal("links: football hosts first on both sides", page(villa), villaPage.absoluteString)

equal("links: eight hours off is not the game", page(with(cleveland) { $0.start = date("2026-12-24T08:00Z") }), nil)
equal("links: an unknown team is not guessed", page(with(cleveland) {
    $0.sides[0] = SportsSide(id: "9", abbreviation: "DAY", name: "Dayton Flyers")
}), nil)
equal("links: Chinese names are used as they are", page(with(cleveland) {
    $0.sides = [SportsSide(id: "5", abbreviation: "骑士", name: "骑士"),
                SportsSide(id: "27", abbreviation: "奇才", name: "奇才")]
}), clevelandPage.absoluteString)
equal("links: a league the site does not list", page(SportsGame(id: "hockey/nhl#1", leagueID: "hockey/nhl", eventID: "1",
    start: date("2026-12-24T00:00Z"), state: .scheduled,
    sides: [SportsSide(id: "1", abbreviation: "BOS", name: "Boston Celtics"),
            SportsSide(id: "2", abbreviation: "NYK", name: "New York Knicks")])), nil)
equal("links: no start time, no row", page(with(cleveland) { $0.hasTime = false }), nil)
equal("links: one side is not a game", page(with(cleveland) { $0.sides = [cleveland.sides[0]] }), nil)

// Rows written by hand, so the times and match numbers can be exactly what a
// case needs. Two rows are one game's two pages, or two games of the same
// teams a breath apart: the closest start wins, and an equal distance from
// two starts is two games, and this file will not guess between them.
/// The page of the Cleveland game as it starts at this Beijing clock.
func at(_ clock: String, _ schedule: [SportsLinkPack.Match]) -> String? {
    page(with(cleveland) { $0.start = pack.start(day: "2026-12-24", time: clock)! }, schedule)
}
let twice = shortSchedule(row("1", "08:00") + row("2", "08:20"))
equal("links: two games of the same teams find each their row",
      [at("08:00", twice), at("08:20", twice)], ["https://games.example/g/1", "https://games.example/g/2"])
equal("links: the closest start wins", at("08:05", twice), "https://games.example/g/1")
equal("links: halfway between two starts is not one", at("08:10", twice), nil)
equal("links: past the window on either side", [at("07:40", twice), at("08:45", twice)], [nil, nil])
equal("links: the window is fifteen minutes", at("07:45", shortSchedule(row("1", "08:00"))), "https://games.example/g/1")
equal("links: two pages of one game are one game",
      at("08:00", shortSchedule(row("2", "08:00") + row("10", "08:00"))), "https://games.example/g/2")

// MARK: Opening the page

// What a tap does with the answers, on a provider the tests drive by hand:
// every call waits for `open()` and is counted, so the memory, the
// three-second wait and a tap no longer wanted are all seen without the
// network and without the clock. Times are handed in as `now`, never read.
final class FakeLiveProvider: SportsLinkProvider, @unchecked Sendable {
    let allowedHosts: Set<String> = pack.hosts
    /// What each game answers, every time it is asked.
    private let results: [String: SportsLinkResult]
    private let state = State()

    init(_ results: [String: SportsLinkResult] = [:]) { self.results = results }

    func find(_ game: SportsGame) async -> SportsLinkResult {
        await state.called()
        await state.wait()
        // A call cancelled while it waits is a fetch cut short: it learned
        // nothing, so it says so.
        return Task.isCancelled ? .failed : (results[game.id] ?? .notFound)
    }

    /// How often the site has been asked.
    func finds() async -> Int { await state.calls }

    /// Lets every call answer now; later calls pass at once.
    func open() async { await state.open() }

    private actor State {
        private(set) var calls = 0
        private var isOpen = false
        private var waiters: [String: CheckedContinuation<Void, Never>] = [:]

        func called() { calls += 1 }

        func wait() async {
            guard !isOpen else { return }
            let id = UUID().uuidString
            await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    // A cancelled call must not wait for a gate nobody opens.
                    if isOpen || Task.isCancelled { continuation.resume() } else { waiters[id] = continuation }
                }
            } onCancel: {
                Task { await self.dropped(id) }
            }
        }

        private func dropped(_ id: String) { waiters.removeValue(forKey: id)?.resume() }

        func open() {
            isOpen = true
            let waiting = waiters
            waiters = [:]
            for (_, continuation) in waiting { continuation.resume() }
        }
    }
}

/// Runs other tasks until `condition` holds: the tests wait for a fact, not
/// for a guess. Answers false rather than hanging when it never does.
func waiting(_ condition: () async -> Bool) async -> Bool {
    for _ in 0..<500 {
        if await condition() { return true }
        await Task.yield()
        try? await Task.sleep(nanoseconds: 1_000_000) // a millisecond, so others run
    }
    return false
}

var tabVisible = true // the score page is open
let looked = date("2026-12-23T20:00Z") // any clock will do; never Date()

// 1) Found: the tap opens the page, and the answer is remembered.
let found = FakeLiveProvider([cleveland.id: .found(clevelandPage)])
let foundLinks = SportsGameLinks(provider: found)
let foundTap = Task { await foundLinks.tap(cleveland, now: looked) { tabVisible } }
check("links tap: the site is asked", await waiting { await found.finds() == 1 })
await found.open()
let foundAction = await foundTap.value
equal("links tap: found opens the page", foundAction, SportsLinkAction.page(clevelandPage))
equal("links tap: the second tap is answered from memory",
      await foundLinks.tap(cleveland, now: looked) { tabVisible }, SportsLinkAction.page(clevelandPage))
equal("links tap: remembered, not asked again", await found.finds(), 1)

// 2) No page: the detail, and no asking again for ten minutes.
let missing = FakeLiveProvider()
await missing.open()
let missingLinks = SportsGameLinks(provider: missing)
equal("links tap: no page is the detail", await missingLinks.tap(cleveland, now: looked) { tabVisible }, SportsLinkAction.details)
equal("links tap: no page is remembered",
      await missingLinks.tap(cleveland, now: looked.addingTimeInterval(599)) { tabVisible }, SportsLinkAction.details)
equal("links tap: for ten minutes nothing is asked", await missing.finds(), 1)
equal("links tap: after ten minutes it is asked again",
      await missingLinks.tap(cleveland, now: looked.addingTimeInterval(600)) { tabVisible }, SportsLinkAction.details)
equal("links tap: asked again", await missing.finds(), 2)

// 3) Failure: the detail, and nothing is remembered.
let failing = FakeLiveProvider([cleveland.id: .failed])
await failing.open()
let failingLinks = SportsGameLinks(provider: failing)
equal("links tap: a failure is the detail", await failingLinks.tap(cleveland, now: looked) { tabVisible }, SportsLinkAction.details)
equal("links tap: a failure is not remembered", await failingLinks.tap(cleveland, now: looked) { tabVisible }, SportsLinkAction.details)
equal("links tap: a failure is asked again at once", await failing.finds(), 2)

// 4) Timeout: the detail, and nothing is remembered. The gate stays shut: the
// tap is over when the seconds are, whatever the site is still doing.
let slow = FakeLiveProvider([cleveland.id: .found(clevelandPage)])
let slowLinks = SportsGameLinks(provider: slow)
equal("links tap: three seconds and the detail",
      await slowLinks.tap(cleveland, timeout: 0.1, now: looked) { tabVisible }, SportsLinkAction.details)
equal("links tap: a timeout is not remembered",
      await slowLinks.tap(cleveland, timeout: 0.1, now: looked) { tabVisible }, SportsLinkAction.details)
equal("links tap: a timeout is asked again", await slow.finds(), 2)

// 5) Two taps at once: the first is cancelled when the second begins (that is
// what the model does), and a cancelled tap opens nothing at all.
let twofold = FakeLiveProvider([cleveland.id: .found(clevelandPage), villa.id: .found(villaPage)])
let twofoldLinks = SportsGameLinks(provider: twofold)
let firstTap = Task { await twofoldLinks.tap(cleveland, now: looked) { tabVisible } }
check("links tap: the first is asking", await waiting { await twofold.finds() == 1 })
firstTap.cancel()
let secondTap = Task { await twofoldLinks.tap(villa, now: looked) { tabVisible } }
check("links tap: the second is asking", await waiting { await twofold.finds() == 2 })
await twofold.open()
equal("links tap: the cancelled tap opens nothing", await firstTap.value, nil)
equal("links tap: the other game opens its page", await secondTap.value, SportsLinkAction.page(villaPage))

// 6) The score page closes while the site is asked: the answer is remembered,
// but nothing opens for a page that is gone.
let closing = FakeLiveProvider([cleveland.id: .found(clevelandPage)])
let closingLinks = SportsGameLinks(provider: closing)
tabVisible = true
let closingTap = Task { await closingLinks.tap(cleveland, now: looked) { tabVisible } }
check("links tap: the site is being asked", await waiting { await closing.finds() == 1 })
tabVisible = false
await closing.open()
equal("links tap: nothing opens once the score page is closed", await closingTap.value, nil)
tabVisible = true
equal("links tap: the answer is remembered all the same",
      await closingLinks.tap(cleveland, now: looked) { tabVisible }, SportsLinkAction.page(clevelandPage))
equal("links tap: remembered, not asked again", await closing.finds(), 1)

// The detail view may wait as long as it takes, but a game that moved is
// asked about again: the row it had is not the row it has.
let moving = FakeLiveProvider([cleveland.id: .found(clevelandPage)])
await moving.open()
let movingLinks = SportsGameLinks(provider: moving)
equal("links: found", await movingLinks.link(for: cleveland, now: looked), clevelandPage)
equal("links: the page is known at once", movingLinks.page(of: cleveland), clevelandPage)
equal("links: a game that moved has no known page", movingLinks.page(of: with(cleveland) { $0.start += 3600 }), nil)
equal("links: found again", await movingLinks.link(for: cleveland, now: looked), clevelandPage)
equal("links: a game that moved is asked again",
      await movingLinks.link(for: with(cleveland) { $0.start += 3600 }, now: looked), clevelandPage)
equal("links: asked once each time it moved", await moving.finds(), 3)
equal("links: a game that did not move is answered from memory",
      await movingLinks.link(for: cleveland, now: looked), clevelandPage)

// Two more questions the model asks: is this game one to look for, and is this
// an address the site may be opened at?
check("links: two named teams are one to look for", SportsGameLinks.hasPage(nba[0]) && SportsGameLinks.hasPage(cleveland))
check("links: a tournament is not one page", !SportsGameLinks.hasPage(tennis[0]))
check("links: a team still to be decided is no team",
      !SportsGameLinks.hasPage(undecided[0]) && !SportsGameLinks.hasPage(cupTies[0]))
check("links: a live game is one to look for", SportsGameLinks.hasPage(with(cleveland) { $0.state = .live }))
check("links: a game that is over or called off is not", [.final, .cancelled, .postponed].allSatisfy { (state: SportsGame.State) in
    !SportsGameLinks.hasPage(with(cleveland) { $0.state = state })
})
check("links: a race has no two teams", !SportsGameLinks.hasPage(f1[0]))
let siteLinks = SportsGameLinks(provider: pack)
check("links: https only", !siteLinks.accepts(URL(string: "http://games.example/g/134688")!))
check("links: the site's own hosts only", !siteLinks.accepts(URL(string: "https://example.com/g/134688")!))
check("links: every mirror is the site", pack.hosts.allSatisfy {
    siteLinks.accepts(URL(string: "https://\($0)/g/134688")!)
})

print("\(passed) passed, \(failed.count) failed")
exit(failed.isEmpty ? 0 : 1)
