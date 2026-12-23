//
//  SportsSource.swift
//  boringNotch
//
//  kxisland: where scores are asked for. The user chooses ESPN or Tencent
//  Sports; the other one stands in while the chosen one does not answer. ESPN
//  has two addresses with the same answers: some networks in China are refused
//  by the first and served by the second. Tencent covers the best known leagues
//  only; the rest always come from ESPN. Foundation only, so it can be tested.
//

import Foundation

enum SportsSource: String, Codable, CaseIterable, Sendable {
    case espn, tencent

    static let key = "kxisland.sports.source"

    /// The user's choice.
    static var main: SportsSource {
        UserDefaults.standard.string(forKey: key).flatMap(SportsSource.init) ?? .espn
    }

    var name: String {
        switch self {
        case .espn: return "ESPN"
        case .tencent: return String(localized: "Tencent Sports")
        }
    }
}

enum SportsHost: String, CaseIterable, Sendable {
    case espn, espnWeb, tencent

    var source: SportsSource { self == .tencent ? .tencent : .espn }
}

/// Which address to ask first, from how the last requests went.
struct SportsRoute: Equatable, Sendable {
    private struct Key: Hashable {
        let host: SportsHost
        /// Nil: everything at that address.
        let scope: String?
    }

    private struct Rest: Equatable {
        var failures: Int
        var until: Date
    }

    static let longestRest: TimeInterval = 15 * 60

    private var rests: [Key: Rest] = [:]

    static func hosts(_ main: SportsSource, hasTencent: Bool) -> [SportsHost] {
        let espn: [SportsHost] = [.espn, .espnWeb]
        guard hasTencent else { return espn }
        return main == .espn ? espn + [.tencent] : [.tencent] + espn
    }

    /// In the user's order; those that failed a short while ago come last, so
    /// they are asked again only if nothing else answers either.
    func order(_ main: SportsSource, scope: String, hasTencent: Bool, now: Date) -> [SportsHost] {
        let all = Self.hosts(main, hasTencent: hasTencent)
        return all.filter { !isResting($0, scope, now) } + all.filter { isResting($0, scope, now) }
    }

    private func isResting(_ host: SportsHost, _ scope: String, _ now: Date) -> Bool {
        [nil, scope].contains { rests[Key(host: host, scope: $0)].map { $0.until > now } ?? false }
    }

    mutating func answered(_ host: SportsHost, scope: String) {
        rests[Key(host: host, scope: nil)] = nil
        rests[Key(host: host, scope: scope)] = nil
    }

    /// 1, 2, 4 ... 15 minutes; 15 at once when refused. An answer that makes no
    /// sense, or none for this league, says nothing about the other leagues.
    mutating func failed(_ host: SportsHost, scope: String, error: SportsClientError, now: Date) {
        let isWide: Bool, isRefusal: Bool
        switch error {
        case .offline, .cancelled: return
        case .network: (isWide, isRefusal) = (true, false)
        case let .http(code): (isWide, isRefusal) = (code == 403 || code == 429 || code >= 500, code == 403 || code == 429)
        case .unreadable: (isWide, isRefusal) = (false, false)
        }
        let key = Key(host: host, scope: isWide ? nil : scope)
        // Requests sent together fail together: that is one failure.
        if let rest = rests[key], rest.until > now { return }
        let failures = (rests[key]?.failures ?? 0) + 1
        let pause = isRefusal ? Self.longestRest : min(60 * pow(2, Double(min(failures, 10) - 1)), Self.longestRest)
        rests[key] = Rest(failures: failures, until: now.addingTimeInterval(pause))
    }
}

/// Asks one address after the other until one answers.
actor SportsFeeds {
    static let shared = SportsFeeds()

    typealias Answer<Value: Sendable> = Result<SportsClient.Answer<Value>, SportsClientError>

    private var route = SportsRoute()
    #if DEBUG
    /// Addresses that act as if they were blocked.
    private var blocked: Set<SportsHost> = []

    func debugBlock(_ hosts: Set<SportsHost>) {
        blocked = hosts
        route = SportsRoute()
    }
    #endif

    /// The user chose another source, or the network may be another one.
    func forget() { route = SportsRoute() }

    func scoreboard(_ league: SportsLeague, day: String, teams: [SportsTeam]) async -> Answer<[SportsGame]> {
        let columns = SportsTencent.leagues(for: league, teams: teams)
        // Tencent has no page of all competitions, and not every cup: ESPN first.
        return await first("scores \(league.id)", hasTencent: !columns.isEmpty, main: league.slug == "all" ? .espn : .main) { host in
            host == .tencent ? await SportsTencent.scoreboard(columns, day: day) : await SportsClient.scoreboard(league, day: day, host: host)
        }
    }

    func nextGame(_ team: SportsTeam) async -> Answer<SportsGame?> {
        let columns = SportsTencent.leagues(for: team)
        let hasCups = SportsLeague.sharesTeams(SportsCatalog.league(team.leagueID).sport)
        return await first("team \(team.leagueID)", hasTencent: !columns.isEmpty, main: hasCups ? .espn : .main) { host in
            host == .tencent ? await SportsTencent.nextGame(team, in: columns) : await SportsClient.nextGame(team, host: host)
        }
    }

    /// Every team of a league, for the picker. The list for Tencent's leagues
    /// comes with the app, so it is there even if ESPN is not.
    func teams(_ league: SportsLeague) async -> Answer<[SportsTeam]> {
        let own = SportsTencent.teams(league)
        return await first("teams \(league.id)", hasTencent: !own.isEmpty, main: .espn) { host in
            host == .tencent ? .success(.init(value: own, bytes: 0, host: .tencent)) : await SportsClient.teams(league, host: host)
        }
    }

    /// Periods and plays: only ESPN has them.
    func detail(_ game: SportsGame) async -> Answer<SportsDetail> {
        await first("detail \(game.leagueID)", hasTencent: false) { await SportsClient.detail(game, host: $0) }
    }

    private func first<Value: Sendable>(
        _ scope: String, hasTencent: Bool, main: SportsSource = .main, ask: @Sendable (SportsHost) async -> Answer<Value>
    ) async -> Answer<Value> {
        var errors: [SportsClientError] = []
        for host in route.order(main, scope: scope, hasTencent: hasTencent, now: Date()) {
            #if DEBUG
            let answer: Answer<Value> = blocked.contains(host) ? .failure(.http(403)) : await ask(host)
            #else
            let answer = await ask(host)
            #endif
            switch answer {
            case .success:
                route.answered(host, scope: scope)
                return answer
            case let .failure(error):
                // Nothing was sent, or nobody waits for it: no use going on.
                if error == .cancelled { return answer }
                if case .offline = error { return answer }
                route.failed(host, scope: scope, error: error, now: Date())
                errors.append(error)
            }
        }
        // A refusal makes the caller wait longer; say so only if all refused.
        return .failure(errors.first { $0 != .http(403) && $0 != .http(429) } ?? errors.first ?? .unreadable)
    }
}
