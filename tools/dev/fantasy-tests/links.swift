// Tests of FantasyLinkParser; called from main.swift.

import Foundation

func fantasyLinkTests() {
    typealias League = FantasyLinkParser.League
    let links: [(String, League?)] = [
        ("https://fantasy.espn.com/basketball/league?leagueId=123&seasonId=2027", League(leagueID: 123, season: 2027)),
        ("https://fantasy.espn.com/basketball/team?leagueId=123&seasonId=2027&teamId=4", League(leagueID: 123, season: 2027)),
        ("https://fantasy.espn.com/basketball/team?teamId=4&view=x&seasonId=2026&leagueId=123#top", League(leagueID: 123, season: 2026)),
        ("http://fantasy.espn.com/basketball/league/standings?leagueId=123", League(leagueID: 123, season: nil)),
        ("fantasy.espn.com/basketball/league?leagueId=123", League(leagueID: 123, season: nil)),
        ("  \n https://FANTASY.ESPN.COM/Basketball/league?LeagueID=123 \n", League(leagueID: 123, season: nil)),
        ("123456789", League(leagueID: 123456789, season: nil)),
        (" 123 ", League(leagueID: 123, season: nil)),
        ("https://fantasy.espn.com/football/league?leagueId=123", nil),
        ("https://fantasy.espn.com/basketball/league", nil),
        ("https://fantasy.espn.com/basketball/league?leagueId=abc", nil),
        ("https://fantasy.espn.com/?leagueId=123", nil),
        ("https://www.espn.com/basketball/league?leagueId=123", nil),
        ("https://fantasy.espn.com.example.com/basketball/league?leagueId=123", nil),
        ("https://fantasy.espn.com@example.com/basketball/league?leagueId=123", nil),
        ("https://notfantasy.espn.com/basketball/league?leagueId=123", nil),
        ("ftp://fantasy.espn.com/basketball/league?leagueId=123", nil),
        ("", nil), ("   ", nil), ("0", nil), ("-5", nil), ("+5", nil), ("12.5", nil), ("my league", nil),
        ("99999999999999999999999", nil),
    ]
    for (text, expected) in links {
        equal("fantasy link: \(text.debugDescription)", FantasyLinkParser.league(in: text), expected)
    }
    let days: [(String, Int)] = [
        ("2026-12-24T12:00:00Z", 2027), ("2027-01-01T12:00:00Z", 2027), ("2027-04-10T12:00:00Z", 2027),
        ("2027-06-30T12:00:00Z", 2027), ("2027-07-01T12:00:00Z", 2028), ("2027-10-20T12:00:00Z", 2028),
        // Still June in New York.
        ("2027-07-01T02:00:00Z", 2027),
    ]
    for (day, season) in days {
        equal("fantasy season on \(day)", FantasyLinkParser.season(at: ISO8601DateFormatter().date(from: day)!), season)
    }
    let july = ISO8601DateFormatter().date(from: "2027-07-05T12:00:00Z")!
    equal("only a number in summer: last season's too", FantasyLinkParser.seasons(of: League(leagueID: 1, season: nil), at: july), [2028, 2027])
    equal("a link's own season only", FantasyLinkParser.seasons(of: League(leagueID: 1, season: 2026), at: july), [2026])
}
