//
//  FantasyData.swift
//  boringNotch
//
//  kxisland: what the app knows about an ESPN fantasy basketball league: the
//  teams, this round's matchups and each team's players. Shared by the reader
//  (FantasyClient), the account (FantasyAccount), the model and the views.
//  Read only: nothing here can describe a change to a league. Foundation only
//  (tested on saved answers).
//

import Foundation

// MARK: - Account

/// The signed-in session. `espnS2` is as good as a password for the league, so
/// it goes to the Keychain and to one host only; neither value is ever logged
/// (printing this shows nothing).
struct FantasyCredentials: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let espnS2: String
    /// With its braces: "{…}".
    let swid: String

    var description: String { "FantasyCredentials(hidden)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// A league the user can look at. Safe for UserDefaults.
struct FantasyLeagueRef: Codable, Hashable, Identifiable, Sendable {
    let leagueID: Int
    /// The year the season ends in: 2027 for 2026-27.
    let season: Int
    /// The user's own team, when ESPN's list of leagues said so. Nil for a pasted link.
    var teamID: Int?
    var name: String

    var id: String { "\(season)#\(leagueID)" }
}

// MARK: - League

/// One answer of the home page: every team and this round's matchups.
struct FantasyBoard: Equatable, Sendable {
    enum Format: Equatable, Sendable {
        /// Two teams a round, the higher total wins. The only one shown for now.
        case headToHeadPoints
        /// ESPN's own name for it, such as "H2H_CATEGORY".
        case other(String)
    }

    let leagueID: Int
    let season: Int
    var name: String
    var format: Format
    /// `status.currentMatchupPeriod`. Some rounds last two weeks.
    var round: Int
    /// ESPN's number for today (`scoringPeriodId`); a day starts at 03:00 Eastern.
    var day: Int
    /// In ESPN's order.
    var teams: [FantasyTeam]
    /// This round only.
    var matchups: [FantasyMatchup]
    /// The team the user owns or co-manages.
    var myTeamID: Int?

    func team(_ id: Int) -> FantasyTeam? { teams.first { $0.id == id } }
    func matchup(of teamID: Int) -> FantasyMatchup? { matchups.first { $0.side(teamID) != nil } }
    /// This round's points; nil when the team does not play this round.
    func points(_ teamID: Int) -> Double? { matchup(of: teamID)?.side(teamID)?.points }
}

struct FantasyTeam: Identifiable, Equatable, Sendable {
    struct Record: Equatable, Sendable {
        var wins: Int
        var losses: Int
        var ties: Int
        /// Points over the season.
        var pointsFor: Double
    }

    let id: Int
    var name: String
    var abbreviation: String
    var record: Record?
    /// Place in the season's table, 1 is first; nil before it means anything.
    var rank: Int?
}

struct FantasyMatchup: Identifiable, Equatable, Sendable {
    struct Side: Equatable, Sendable {
        let teamID: Int
        /// As ESPN added it up, corrections by the league's manager included.
        var points: Double
        /// Day number -> points of that day; today's with the games in progress.
        var days: [Int: Double] = [:]
    }

    let id: Int
    var home: Side
    /// Nil: no opponent this round.
    var away: Side?
    var isPlayoff = false

    var sides: [Side] { [home, away].compactMap { $0 } }
    func side(_ teamID: Int) -> Side? { sides.first { $0.teamID == teamID } }
    func opponent(of teamID: Int) -> Side? { side(teamID) == nil ? nil : sides.first { $0.teamID != teamID } }
}

// MARK: - Players

/// A place in the lineup, by ESPN's number.
struct FantasySlot: Hashable, Sendable {
    let id: Int

    static let bench = FantasySlot(id: 12)
    static let injured = FantasySlot(id: 13)

    /// Points of the bench and the injured do not go into the team's total.
    var counts: Bool { self != .bench && self != .injured }

    /// Nil for a place this version does not know. The same in every language.
    var name: String? {
        ["PG", "SG", "SF", "PF", "C", "G", "F"].indices.contains(id) ? ["PG", "SG", "SF", "PF", "C", "G", "F"][id]
            : [7: "SG/SF", 8: "G/F", 9: "PF/C", 10: "F/C", 11: "UTIL", 12: "BE", 13: "IR"][id]
    }
}

struct FantasyPlayer: Identifiable, Equatable, Sendable {
    /// What the player did, over one day or the round.
    struct Line: Equatable, Sendable {
        var points = 0, rebounds = 0, assists = 0, steals = 0, blocks = 0, turnovers = 0
        var fieldGoals = 0, fieldGoalAttempts = 0, freeThrows = 0, freeThrowAttempts = 0, threes = 0
    }

    let id: Int
    var name: String
    /// Nil over a whole round: ESPN gives no meaningful place there.
    var slot: FantasySlot?
    /// Fantasy points as ESPN counted them (on the bench too, see `FantasySlot.counts`).
    var points: Double
    /// ESPN's word when the player is not simply active: "OUT", "DAY_TO_DAY", …
    var injury: String?
    /// Nil: no game, or not started.
    var line: Line?

    var counts: Bool { slot?.counts ?? true }
}

enum FantasySpan: String, CaseIterable, Sendable { case today, round }

struct FantasyRoster: Equatable, Sendable {
    let teamID: Int
    /// The day `today` is about.
    var day: Int
    /// Everyone on the team, in lineup order: starters, bench, injured.
    var today: [FantasyPlayer]
    /// Only who scored for the team this round, best first. May include
    /// players the team no longer has.
    var round: [FantasyPlayer]

    func players(_ span: FantasySpan) -> [FantasyPlayer] { span == .today ? today : round }
}

// MARK: - State

enum FantasyError: Error, Equatable, Sendable {
    /// 401: the sign-in ran out, or this account is not in the league. ESPN
    /// answers the same for both.
    case refused
    /// The league is not there (404).
    case notFound
    case offline
    case network
    case http(Int)
    /// Answered, but not in a form this version understands.
    case unreadable
    case cancelled

    /// For the log: never an address or anything of the user's.
    var reason: String {
        switch self {
        case .refused: return "refused"
        case .notFound: return "not found"
        case .offline: return "offline"
        case .network: return "network"
        case let .http(code): return "HTTP \(code)"
        case .unreadable: return "unreadable answer"
        case .cancelled: return "cancelled"
        }
    }
}

/// What the Fantasy page has to show. The views decide by this alone.
enum FantasyPhase: Equatable, Sendable {
    /// The saved sign-in is still being read.
    case starting
    case signedOut
    /// Signed in, no league chosen (or none found).
    case noLeague
    case loading
    /// Nothing to show and the last try failed.
    case failed(FantasyError)
    /// A kind of league this version does not show.
    case unsupported
    /// `FantasyModel.board` is there; `lastError` says whether it is old.
    case ready
}

/// Where the Fantasy page is.
enum FantasyRoute: Equatable, Sendable {
    case home
    /// One team's players.
    case team(Int)
    /// Both teams of a matchup side by side, by `FantasyMatchup.id`.
    case matchup(Int)
}

// MARK: - Links and text

enum FantasyLink {
    /// Pages for the browser. The app itself only ever reads.
    static func league(_ leagueID: Int, season: Int) -> URL? {
        page("league", [("leagueId", leagueID), ("seasonId", season)])
    }

    static func matchup(_ leagueID: Int, season: Int, round: Int, teamID: Int) -> URL? {
        page("boxscore", [("leagueId", leagueID), ("matchupPeriodId", round), ("seasonId", season), ("teamId", teamID)])
    }

    private static func page(_ name: String, _ items: [(String, Int)]) -> URL? {
        var components = URLComponents(string: "https://fantasy.espn.com/basketball/\(name)")
        components?.queryItems = items.map { URLQueryItem(name: $0.0, value: String($0.1)) }
        return components?.url
    }
}

enum FantasyText {
    /// "1132", "98.5", "−4": whole when it is, else one decimal.
    static func points(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        let text = rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
        return text.replacingOccurrences(of: "-", with: "\u{2212}")
    }

    /// "9-4", with ties "9-4-1".
    static func record(_ record: FantasyTeam.Record) -> String {
        "\(record.wins)-\(record.losses)" + (record.ties > 0 ? "-\(record.ties)" : "")
    }
}
