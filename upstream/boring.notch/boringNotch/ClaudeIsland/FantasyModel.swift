//
//  FantasyModel.swift
//  boringNotch
//
//  kxisland: the Fantasy page's data and when it is asked for. Requests are
//  made only while the page is on screen: the league about once a minute
//  during NBA games and rarely otherwise (FantasyRules), the players only
//  while a team or a matchup is open. Failures wait longer each time and keep
//  what was there. The log never names a league, a team or a person.
//

import AppKit
import Combine
import Foundation

@MainActor
final class FantasyModel: ObservableObject {
    static let shared = FantasyModel()

    @Published private(set) var phase = FantasyPhase.starting
    @Published private(set) var board: FantasyBoard?
    @Published private(set) var updatedAt: Date?
    /// The last try failed; `board`, when there is one, is from before.
    @Published private(set) var lastError: FantasyError?
    /// By team ID; empty until a team or a matchup is opened.
    @Published private(set) var rosters: [Int: FantasyRoster] = [:]
    @Published private(set) var rostersError: FantasyError?
    /// When `rosters` came: can be before `updatedAt`.
    var rostersAt: Date? { rostersFeed.answeredAt }
    @Published private(set) var isRefreshing = false
    @Published private(set) var route = FantasyRoute.home

    /// Whose league is shown.
    private struct Session: Equatable {
        let league: FantasyLeagueRef
        let credentials: FantasyCredentials
    }

    private var session: Session?
    private var boardFeed = FantasyFeed()
    private var rostersFeed = FantasyFeed()
    private var startsFeed = FantasyFeed()
    /// The list of leagues. FantasyAccount asks for it; this says when to try again.
    private var listFeed = FantasyFeed()
    private var listAskedAt: Date?
    /// NBA games of `startsSeason`; nil until known.
    private var starts: [Date]?
    private var startsSeason: Int?

    private var isStarted = false
    /// The tabs showing the page, one for each display's notch.
    private var viewers: Set<UUID> = []
    private var isVisible: Bool { !viewers.isEmpty }
    private var isAsleep = false
    /// Made-up data is on screen.
    private var isFrozen = false
    /// Someone waits for the answer: the button, or nothing on screen yet.
    private var isAwaited = false
    private var refreshedAt: Date?
    private var timer: Task<Void, Never>?
    private var requests: [AnyKeyPath: Task<Void, Never>] = [:]
    /// Bumped with another league or session and on sleep: older answers are dropped.
    private var generation = 0
    /// Right after waking up nothing is asked before this: no network yet.
    private var networkReadyAt = Date.distantPast
    private var observers: [NSObjectProtocol] = []
    private var accountChanges: AnyCancellable?

    private init() {}

    private static func log(_ text: String) {
        ClaudeIslandModel.logger.info("fantasy: \(text, privacy: .public)")
    }

    /// Published values redraw the views on every write, the same value included.
    private func set<Value: Equatable>(_ path: ReferenceWritableKeyPath<FantasyModel, Value>, _ value: Value) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }

    // MARK: - Page

    /// The Fantasy page is on screen. Nothing is asked for otherwise.
    /// Hidden only when the last viewer has gone: with a notch on every display,
    /// one closes just after the next one opened.
    func setVisible(_ visible: Bool, for viewer: UUID) {
        let wasVisible = isVisible
        if visible { viewers.insert(viewer) } else { viewers.remove(viewer) }
        guard isVisible != wasVisible else { return }
        if visible {
            start()
            if FantasyRules.mayRefresh(last: listAskedAt, now: Date()) { retryList() }
        } else {
            set(\.route, .home)
        }
        update()
    }

    /// Opening a team or a matchup also reads the players.
    func open(_ route: FantasyRoute) {
        set(\.route, route)
        update()
    }

    /// The refresh button.
    func refresh() {
        let now = Date()
        guard isVisible, !isFrozen, session != nil || listError != nil, FantasyRules.mayRefresh(last: refreshedAt, now: now) else { return }
        refreshedAt = now
        isAwaited = true
        retryList()
        boardFeed.force()
        if route != .home { rostersFeed.force() }
        update()
    }

    #if DEBUG
    /// Made-up data on screen, no requests until `debugShow(nil, [:])`.
    func debugShow(_ board: FantasyBoard?, _ rosters: [Int: FantasyRoster]) {
        isFrozen = board != nil
        reset()
        session = nil
        guard let board else {
            if isVisible { start() }
            return accountDidChange()
        }
        update() // stops the timer
        self.board = board
        self.rosters = rosters
        updatedAt = Date()
        phase = board.format == .headToHeadPoints ? .ready : .unsupported
    }
    #endif

    // MARK: - Account

    /// Not before the page is first shown: this reads the Keychain.
    private func start() {
        guard !isFrozen else { return }
        let account = FantasyAccount.shared
        if !isStarted {
            isStarted = true
            // These are sent before the value changes: read on the next turn.
            accountChanges = Publishers.Merge3(account.$state.map { _ in }, account.$selected.map { _ in }, account.$leagueList.map { _ in })
                .receive(on: DispatchQueue.main)
                .sink { MainActor.assumeIsolated { FantasyModel.shared.accountDidChange() } }
            let workspace = NSWorkspace.shared.notificationCenter
            observers = [
                workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { FantasyModel.shared.willSleep() }
                },
                workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { FantasyModel.shared.didWake() }
                },
            ]
        }
        account.start()
    }

    private func accountDidChange() {
        guard !isFrozen else { return }
        let account = FantasyAccount.shared
        // This runs for other changes too: a failure counts once, and only after a try.
        switch account.leagueList {
        case .loading: listFeed.ask()
        case let .failed(error): if listFeed.isAsking { listFeed.failed(error, Date()) }
        case .loaded: if listFeed.isAsking || listFeed.answeredAt == nil { listFeed.answered(Date()) }
        case .idle: listFeed = FantasyFeed()
        }
        var new: Session?
        if account.state == .signedIn, let credentials = account.credentials, let league = account.selected {
            new = Session(league: league, credentials: credentials)
        }
        if let old = session, let new, old.league.id == new.league.id, FantasyParser.isSamePerson(old.credentials.swid, new.credentials.swid) {
            // The same person signed in again: what is shown stays, but is read afresh.
            if old.credentials != new.credentials {
                stopRequests()
                boardFeed = FantasyFeed()
                rostersFeed = FantasyFeed()
                set(\.lastError, nil)
                set(\.rostersError, nil)
            }
        } else if session != new {
            reset()
        }
        session = new
        update()
    }

    /// Forgets the league.
    private func reset() {
        stopRequests()
        boardFeed = FantasyFeed()
        rostersFeed = FantasyFeed()
        refreshedAt = nil
        set(\.board, nil)
        set(\.updatedAt, nil)
        set(\.lastError, nil)
        set(\.rosters, [:])
        set(\.rostersError, nil)
        set(\.route, .home)
    }

    /// Why there is no league to choose from. Nil when there is one, and until ESPN has answered.
    private var listError: FantasyError? {
        let account = FantasyAccount.shared
        guard account.state == .signedIn, account.selected == nil, account.leagues.isEmpty,
              case let .failed(error) = account.leagueList else { return nil }
        return error
    }

    private func updatePhase() {
        let account = FantasyAccount.shared
        let phase: FantasyPhase
        switch account.state {
        case .unknown: phase = .starting
        case .signedOut: phase = .signedOut
        case .signedIn:
            if let board, session != nil {
                phase = board.format == .headToHeadPoints ? .ready : .unsupported
            } else if let error = listError {
                // The list is asked for without the session: signing in again would not help.
                phase = .failed(error == .refused ? .network : error)
            } else if account.selected == nil {
                phase = account.leagueList == .loading ? .loading : .noLeague
            } else {
                phase = lastError.map(FantasyPhase.failed) ?? .loading
            }
        }
        set(\.phase, phase)
    }

    // MARK: - Sleep

    private func willSleep() {
        isAsleep = true
        stopRequests()
        update()
        Self.log("asleep, stopped")
    }

    private func didWake() {
        guard isAsleep else { return }
        isAsleep = false
        // The network needs a moment.
        networkReadyAt = Date().addingTimeInterval(3)
        // Perhaps on another network now. A refusal would be the same.
        if let error = boardFeed.error, error != .refused { boardFeed.force() }
        if let error = rostersFeed.error, error != .refused { rostersFeed.force() }
        retryList()
        update()
    }

    // MARK: - Requests

    private func stopRequests() {
        generation += 1
        requests.values.forEach { $0.cancel() }
        requests = [:]
        boardFeed.cancel()
        rostersFeed.cancel()
        startsFeed.cancel()
        isAwaited = false
    }

    /// Asks for what is due and sets the timer for the next. Called after every change.
    private func update() {
        timer?.cancel()
        timer = nil
        guard !isFrozen else { return set(\.isRefreshing, false) }
        updatePhase()
        defer {
            if !boardFeed.isAsking, !rostersFeed.isAsking { isAwaited = false }
            set(\.isRefreshing, isAwaited)
        }
        guard isVisible, !isAsleep else { return }
        let now = Date()
        guard now >= networkReadyAt else { return wake(at: networkReadyAt, now) }
        if let due = listDue, due <= now { askList(now) }
        guard let session else {
            if let due = listDue { wake(at: due, now) }
            return
        }

        askStarts(session.league.season, now)
        if let due = boardDue, due <= now { askBoard(session) }
        // After the board, which says what day it is.
        if !boardFeed.isAsking, let due = rostersDue, due <= now { askRosters(session) }
        // Whatever is being asked calls this again when it is done.
        if let next = [listDue, boardDue, rostersDue].compactMap({ $0 }).min() { wake(at: next, now) }
    }

    private func wake(at date: Date, _ now: Date) {
        guard date != .distantFuture else { return }
        let delay = max(1, date.timeIntervalSince(now))
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.update()
        }
    }

    /// Also with a league chosen: it may go on in a new season.
    private var listDue: Date? {
        guard FantasyAccount.shared.state == .signedIn else { return nil }
        return listFeed.due { $0.addingTimeInterval(FantasyRules.listInterval) }
    }

    private var boardDue: Date? {
        // A league that is not shown has no scores to follow.
        let isShown = board.map { $0.format == .headToHeadPoints } ?? true
        return boardFeed.due { $0.addingTimeInterval(isShown ? FantasyRules.delay(starts, now: $0) : FantasyRules.quietInterval) }
    }

    /// Together with the board, while someone looks.
    private var rostersDue: Date? {
        guard route != .home, let board, board.format == .headToHeadPoints else { return nil }
        let boardAt = boardFeed.answeredAt ?? .distantPast
        return rostersFeed.due { $0 < boardAt ? .distantPast : .distantFuture }
    }

    private func ask<Value: Sendable>(
        _ feed: ReferenceWritableKeyPath<FantasyModel, FantasyFeed>, _ name: String,
        _ request: @escaping @Sendable () async -> Result<Value, FantasyError>,
        then: @escaping @MainActor (Result<Value, FantasyError>) -> Void
    ) {
        self[keyPath: feed].ask()
        let generation = generation
        requests[feed] = Task { @MainActor [weak self] in
            var result = await request()
            guard let self, self.generation == generation else { return }
            self.requests[feed] = nil
            // Nobody here cancelled it.
            if case .failure(.cancelled) = result { result = .failure(.network) }
            switch result {
            case .success: self[keyPath: feed].answered(Date())
            case let .failure(error):
                self[keyPath: feed].failed(error, Date())
                Self.log("\(name) failed: \(error.reason)")
            }
            then(result)
            self.update()
        }
    }

    /// After a failure the list is asked for again without waiting.
    private func retryList() {
        if listFeed.error != nil { listFeed.force() }
    }

    /// Whatever comes of it goes through `accountDidChange`.
    private func askList(_ now: Date) {
        listAskedAt = now
        listFeed.ask()
        FantasyAccount.shared.reloadLeagues()
    }

    private func askBoard(_ session: Session) {
        if board == nil { isAwaited = true }
        ask(\.boardFeed, "league", { await FantasyClient.board(session.league, session.credentials) }) { [weak self] result in
            guard let self else { return }
            self.set(\.lastError, self.boardFeed.error)
            guard case let .success(new) = result else { return }
            if let old = self.board, old.day != new.day || old.round != new.round {
                // Yesterday's players are not today's.
                self.rostersFeed = FantasyFeed()
                self.set(\.rosters, [:])
                self.set(\.rostersError, nil)
            }
            self.set(\.board, new)
            self.updatedAt = self.boardFeed.answeredAt
            // A new round has other matchups.
            switch self.route {
            case .home: break
            case let .team(id): if new.team(id) == nil { self.set(\.route, .home) }
            case let .matchup(id): if !new.matchups.contains(where: { $0.id == id }) { self.set(\.route, .home) }
            }
        }
    }

    private func askRosters(_ session: Session) {
        guard let board else { return }
        ask(\.rostersFeed, "players", { await FantasyClient.rosters(session.league, day: board.day, session.credentials) }) { [weak self] result in
            guard let self else { return }
            guard case var .success(new) = result else { return self.set(\.rostersError, self.rostersFeed.error) }
            // The day may have changed while this was on its way: asked again.
            guard self.board?.day == board.day, self.board?.round == board.round else { return self.rostersFeed = FantasyFeed() }
            // A team ESPN has no list for has an empty one, not one still to come.
            for team in board.teams where new[team.id] == nil {
                new[team.id] = FantasyRoster(teamID: team.id, day: board.day, today: [], round: [])
            }
            self.set(\.rosters, new)
            self.set(\.rostersError, nil)
        }
    }

    /// The NBA schedule only decides how often the rest is asked for: once a
    /// day will do, and nothing waits for it or fails with it.
    private func askStarts(_ season: Int, _ now: Date) {
        if startsSeason != season, !startsFeed.isAsking {
            startsSeason = season
            starts = nil
            startsFeed = FantasyFeed()
        }
        let due = startsFeed.due(retryAtLeast: FantasyRules.scheduleRetry) { $0.addingTimeInterval(FantasyRules.scheduleInterval) }
        guard let due, due <= now else { return }
        ask(\.startsFeed, "NBA schedule", { await FantasyClient.gameStarts(season: season) }) { [weak self] result in
            if case let .success(new) = result { self?.starts = new }
        }
    }
}
