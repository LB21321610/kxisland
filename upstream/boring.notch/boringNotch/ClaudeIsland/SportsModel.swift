//
//  SportsModel.swift
//  boringNotch
//
//  kxisland: scores for the open notch's Scores tab, the closed notch and the
//  score alerts. One timer asks for the next league that is due and nothing
//  else: a league is asked for only while its games are on screen, shown in
//  the closed notch or watched for alerts (`needs`). With no tab open, no
//  followed team and no picked game there is no request at all.
//
//  How often is decided in SportsRules (10 s while a game that matters is
//  live, just before the start otherwise, a few hours when nothing is on).
//  Failures wait longer each time and keep the last scores, marked as old.
//

import AppKit
import Combine
import Foundation
import SwiftUI

enum SportsSettings {
    /// Comma-separated league IDs, in the order they were chosen.
    static let leaguesKey = "kxisland.sports.leagues"
    /// JSON of [SportsTeam], in the user's order.
    static let teamsKey = "kxisland.sports.teams"
    static let showsClosedKey = "kxisland.sports.showClosed"
    static let alertsKey = "kxisland.sports.alerts"
    /// JSON of a SportsPick.
    static let pickKey = "kxisland.sports.pick"
    /// [String: Double]: followed teams' games the user took out of the closed
    /// notch -> when (seconds since 1970).
    static let hiddenKey = "kxisland.sports.hiddenGames"
    /// [String: Double], see `SportsMarks`.
    static let marksKey = "kxisland.sports.marks"
    static let sourceKey = SportsSource.key
    /// The two switches of SportsExtras: ask for a game's page, and open it when a card is clicked.
    static let findLinksKey = "kxisland.sports.findLinks"
    static let openLinksKey = "kxisland.sports.openLinks"

    static let allKeys = [leaguesKey, teamsKey, showsClosedKey, alertsKey, pickKey, hiddenKey, marksKey, sourceKey, findLinksKey, openLinksKey]

    private static func bool(_ key: String, _ fallback: Bool) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? fallback }

    static var showsClosed: Bool { bool(showsClosedKey, true) }
    static var alertsOn: Bool { bool(alertsKey, true) }
    static var findsLinks: Bool { bool(findLinksKey, true) }
    static var opensLinks: Bool { bool(openLinksKey, false) }

    static var leagues: [String] {
        (UserDefaults.standard.string(forKey: leaguesKey) ?? "").split(separator: ",").map(String.init).filter(SportsCatalog.isKnown)
    }

    static func load<Value: Decodable>(_ type: Value.Type, _ key: String) -> Value? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    static func save<Value: Encodable>(_ value: Value?, _ key: String) {
        if let value, let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

/// The game in the closed notch. Its own object: the notch's outer view is
/// redrawn only when this changes, not with every answer.
@MainActor
final class SportsClosedModel: ObservableObject {
    static let shared = SportsClosedModel()

    struct Shown: Equatable {
        let game: SportsGame
        let fetchedAt: Date
        /// The source has not answered for a while.
        let isOld: Bool
    }

    /// News told in place, on the score itself.
    struct Flash: Equatable {
        let id = UUID()
        let gameID: String
        /// Nil: the whole score.
        let side: Int?
    }

    @Published fileprivate(set) var shown: Shown?
    @Published private(set) var flash: Flash?

    private init() {}

    /// The score is what the closed notch shows on this screen right now, or
    /// would be if Claude did not need the user (`ignoringClaude`). ContentView
    /// and the alerts both ask here, so they agree.
    func isShowing(in vm: BoringViewModel, ignoringClaude: Bool = false) -> Bool {
        let coordinator = BoringViewCoordinator.shared
        guard shown != nil, vm.notchState == .closed, !vm.hideOnClosed, !coordinator.helloAnimationRunning else { return false }
        if coordinator.expandingView.show, coordinator.expandingView.type != .music { return false }
        return ignoringClaude || !ClaudeIslandModel.shared.closedActivityNeedsAttention
    }

    func highlight(_ news: SportsNews) {
        var side: Int?
        if case let .score(scorer) = news.kind { side = scorer }
        flash = Flash(gameID: news.game.id, side: side)
    }
}

@MainActor
final class SportsModel: ObservableObject {
    static let shared = SportsModel()

    // MARK: What the views read

    @Published private(set) var leagues = SportsSettings.leagues
    @Published private(set) var teams = SportsSettings.load([SportsTeam].self, SportsSettings.teamsKey) ?? []
    @Published private(set) var pick = SportsSettings.load(SportsPick.self, SportsSettings.pickKey)
    @Published private(set) var hidden = Set((UserDefaults.standard.dictionary(forKey: SportsSettings.hiddenKey) as? [String: Double] ?? [:]).keys)
    /// Today's games, in order.
    @Published private(set) var today: [SportsGame] = []
    /// Followed teams' next games on another day.
    @Published private(set) var upcoming: [SportsGame] = []
    @Published private(set) var status = Status()
    /// Game whose detail is open in the tab.
    @Published private(set) var openGame: SportsGame?
    @Published private(set) var detail: SportsDetail?
    @Published private(set) var detailFailed = false
    @Published private(set) var isRefreshing = false
    /// Pages found by `gameLinks`, by game.id. They are kept here and not
    /// in the game: a score refresh writes a new SportsGame over the old one.
    @Published private(set) var links: [String: URL] = [:]
    /// The clicked card whose page is being looked up.
    @Published private(set) var lookingUp: String?

    struct Status: Equatable {
        /// Something has been answered since the choice of leagues.
        var hasAnswer = false
        /// Every league needed right now fails.
        var allFail = false
        /// The oldest answer among leagues that fail, else the newest one.
        var updatedAt: Date?
        var hasFailure = false
        /// Where the games on screen come from.
        var sources: [SportsSource] = []
        /// Leagues whose live games are out of date -> last answer.
        var old: [String: Date] = [:]
    }

    var hasChoice: Bool { !leagues.isEmpty || !teams.isEmpty }

    // MARK: Requests

    private struct FeedKey: Hashable {
        let league: String
        let day: String
    }

    private struct Feed {
        var games: [SportsGame] = []
        var answeredAt: Date?
        var askedAt: Date?
        var bytes = 0
        var source = SportsSource.espn
        var failures = 0
        var error: SportsClientError?
        var due = Date.distantPast
        var isAsking = false
    }

    private struct TeamCheck {
        var next: SportsGame?
        var answeredAt: Date?
        var failures = 0
        var due = Date.distantPast
        var isAsking = false
    }

    private var feeds: [FeedKey: Feed] = [:]
    private var checks: [String: TeamCheck] = [:]
    /// Last look at each watched game, for news; one for each source, because
    /// one is a little ahead of the other and must not be compared with it.
    private var lastLook: [String: [SportsSource: (game: SportsGame, at: Date)]] = [:]
    /// When the app saw a game end.
    private var finishedAt: [String: Date] = [:]
    /// The same for every game that ran for days, followed or not: its start
    /// does not say when it was over.
    private var longEndedAt: [String: Date] = [:]
    /// The tabs showing the scores, one for each display's notch.
    private var tabViewers: Set<UUID> = []
    private var isTabVisible: Bool { !tabViewers.isEmpty }
    private var isAsleep = false
    private var isStarted = false
    private var timer: Task<Void, Never>?
    private var timerDue: Date?
    private var detailTask: Task<Void, Never>?
    private var linkTask: Task<Void, Never>?
    /// Keeps the answers and the misses. Nil while SportsExtras is closed: nothing is asked then.
    private var gameLinks: SportsGameLinks?
    private var extras: AnyCancellable?
    /// Bumped on sleep: answers to older requests are dropped.
    private var generation = 0
    /// Right after waking up nothing is asked before this: no network yet.
    private var networkReadyAt = Date.distantPast
    private var observers: [NSObjectProtocol] = []
    private var showsClosed = SportsSettings.showsClosed
    private var alertsOn = SportsSettings.alertsOn
    private var findsLinks = SportsSettings.findsLinks
    private var source = SportsSource.main
    private var isIdleLogged = false

    static let concurrentRequests = 3
    static let detailInterval: TimeInterval = 20

    private init() {}

    private static func log(_ text: String) {
        ClaudeIslandModel.logger.info("sports: \(text, privacy: .public)")
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        let workspace = NSWorkspace.shared.notificationCenter
        observers = [
            NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { SportsModel.shared.settingsDidChange() }
            },
            workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { SportsModel.shared.willSleep() }
            },
            workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { SportsModel.shared.didWake() }
            },
            NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { SportsModel.shared.update() }
            },
        ]
        pruneSaved()
        SportsAlertModel.shared.start()
        extras = SportsExtras.shared.$pack.dropFirst().sink { [weak self] in self?.extrasDidChange($0) }
        SportsExtras.shared.start()
        update()
    }

    private func pruneSaved(now: Date = Date()) {
        let defaults = UserDefaults.standard
        if let stored = defaults.dictionary(forKey: SportsSettings.hiddenKey) as? [String: Double] {
            let kept = stored.filter { now.timeIntervalSince1970 - $0.value < 30 * 86400 }
            if kept.count != stored.count { defaults.set(kept, forKey: SportsSettings.hiddenKey) }
        }
        var marks = SportsMarks(defaults.dictionary(forKey: SportsSettings.marksKey) as? [String: Double] ?? [:])
        let before = marks.entries.count
        marks.prune(now)
        if marks.entries.count != before { defaults.set(marks.entries, forKey: SportsSettings.marksKey) }
    }

    private func willSleep() {
        isAsleep = true
        generation += 1
        timer?.cancel()
        timer = nil
        timerDue = nil
        detailTask?.cancel()
        stopLookup()
        for key in feeds.keys { feeds[key]?.isAsking = false }
        for key in checks.keys { checks[key]?.isAsking = false }
        isRefreshing = false
        Self.log("asleep, stopped")
    }

    private func didWake() {
        guard isAsleep else { return }
        isAsleep = false
        Self.log("awake")
        // What happened meanwhile is not news.
        lastLook = [:]
        // Perhaps on another network, with other addresses open.
        Task { await SportsFeeds.shared.forget() }
        // The network needs a moment.
        let soon = Date().addingTimeInterval(3)
        networkReadyAt = soon
        for key in feeds.keys {
            feeds[key]?.due = soon
            feeds[key]?.failures = 0
        }
        for key in checks.keys where (checks[key]?.answeredAt ?? .distantPast).timeIntervalSinceNow < -SportsRules.teamInterval { checks[key]?.due = soon }
        update()
        loadDetail()
        loadLink()
    }

    // MARK: - Choices

    private func settingsDidChange() {
        let defaults = UserDefaults.standard
        let leagues = SportsSettings.leagues
        let teams = SportsSettings.load([SportsTeam].self, SportsSettings.teamsKey) ?? []
        let pick = SportsSettings.load(SportsPick.self, SportsSettings.pickKey)
        let hidden = Set((defaults.dictionary(forKey: SportsSettings.hiddenKey) as? [String: Double] ?? [:]).keys)
        let showsClosed = SportsSettings.showsClosed
        let alertsOn = SportsSettings.alertsOn
        if SportsSource.main != source {
            source = SportsSource.main
            Self.log("main source \(source.rawValue)")
            Task { @MainActor [weak self] in
                await SportsFeeds.shared.forget()
                self?.askAgain()
            }
        }
        if SportsSettings.findsLinks != findsLinks {
            findsLinks = SportsSettings.findsLinks
            if !findsLinks { links = [:] }
            loadLink() // only stops what is under way when it is off
        }
        guard leagues != self.leagues || teams != self.teams || pick != self.pick || hidden != self.hidden
            || showsClosed != self.showsClosed || alertsOn != self.alertsOn else { return }
        if leagues != self.leagues { self.leagues = leagues }
        if teams != self.teams { self.teams = teams }
        if pick != self.pick { self.pick = pick }
        if hidden != self.hidden { self.hidden = hidden }
        self.showsClosed = showsClosed
        if alertsOn != self.alertsOn {
            self.alertsOn = alertsOn
            if !alertsOn { SportsAlertModel.shared.clear() }
        }
        update()
    }

    func setLeague(_ id: String, _ isOn: Bool) {
        var ids = SportsSettings.leagues.filter { $0 != id }
        if isOn { ids.append(id) }
        UserDefaults.standard.set(ids.joined(separator: ","), forKey: SportsSettings.leaguesKey)
        settingsDidChange()
    }

    func setTeam(_ team: SportsTeam, _ isOn: Bool) {
        var teams = teams.filter { $0.id != team.id }
        if isOn { teams.append(team) }
        SportsSettings.save(teams, SportsSettings.teamsKey)
        settingsDidChange()
    }

    func moveTeam(_ team: SportsTeam, by offset: Int) {
        guard let from = teams.firstIndex(of: team), teams.indices.contains(from + offset) else { return }
        var teams = teams
        teams.remove(at: from)
        teams.insert(team, at: from + offset)
        SportsSettings.save(teams, SportsSettings.teamsKey)
        settingsDidChange()
    }

    // MARK: "Show in notch"

    func closedChoice(_ game: SportsGame) -> SportsRules.ClosedChoice {
        // The pick as it is now: what was saved with it is from when it was picked.
        SportsRules.closedChoice(game, pick: pick.map { current($0.game.id) ?? $0.game }, teams: teams, hidden: hidden, shown: SportsClosedModel.shared.shown?.game.id)
    }

    /// Off: this game leaves the closed notch (a followed team's too, until its
    /// next game). On: it replaces whatever was picked before.
    func toggleClosed(_ game: SportsGame) {
        let isOn = closedChoice(game) == .on
        var stored = UserDefaults.standard.dictionary(forKey: SportsSettings.hiddenKey) as? [String: Double] ?? [:]
        if isOn {
            if teams.contains(where: { $0.plays(in: game) }) { stored[game.id] = Date().timeIntervalSince1970 }
            if pick?.game.id == game.id { SportsSettings.save(nil as SportsPick?, SportsSettings.pickKey) }
        } else {
            stored[game.id] = nil
            SportsSettings.save(SportsPick(game: game), SportsSettings.pickKey)
        }
        UserDefaults.standard.set(stored, forKey: SportsSettings.hiddenKey)
        Self.log("closed notch \(isOn ? "off" : "on") \(game.id)")
        settingsDidChange()
    }

    private func dropPick(_ reason: String) {
        guard let pick else { return }
        Self.log("pick \(pick.game.id) cleared (\(reason))")
        // First, so the change notice finds nothing to do.
        self.pick = nil
        SportsSettings.save(nil as SportsPick?, SportsSettings.pickKey)
    }

    // MARK: - Tab

    /// Hidden only when the last viewer has gone: with a notch on every display,
    /// one closes just after the next one opened.
    func setTabVisible(_ visible: Bool, for viewer: UUID) {
        let wasVisible = isTabVisible
        if visible { tabViewers.insert(viewer) } else { tabViewers.remove(viewer) }
        guard isTabVisible != wasVisible else { return }
        if visible {
            // Shown from memory at once; asked again only if that is old.
            let now = Date()
            for (key, feed) in feeds where feed.failures == 0 {
                let age = feed.answeredAt.map { now.timeIntervalSince($0) } ?? .infinity
                let isLive = feed.games.contains(where: \.isLive)
                if age > (isLive ? SportsRules.liveInterval : 5 * 60) { feeds[key]?.due = now }
            }
        } else {
            // Also with no game open: open(nil) alone stops nothing.
            stopLookup()
            open(nil)
            // Leagues only the tab wanted are asked again when it comes back.
        }
        update()
    }

    /// The refresh button: everything on screen, but not twice within 10 s.
    func refresh() {
        let now = Date()
        for key in needs(now).keys where (feeds[key]?.askedAt ?? .distantPast).timeIntervalSince(now) < -SportsRules.liveInterval {
            feeds[key, default: Feed()].due = now
        }
        for team in teams where checks[team.id]?.answeredAt == nil { checks[team.id]?.due = now }
        loadDetail()
        // With no detail open, a clicked card may be waiting: leave it alone.
        if openGame != nil { loadLink() }
        update()
    }

    /// Everything needed, now: the user chose another source.
    private func askAgain() {
        for key in feeds.keys { feeds[key]?.due = .distantPast }
        for key in checks.keys { checks[key]?.due = .distantPast }
        update()
    }

    func open(_ game: SportsGame?) {
        guard game?.id != openGame?.id else { return }
        detailTask?.cancel()
        detail = nil
        detailFailed = false
        openGame = game
        loadDetail()
        loadLink()
    }

    /// The alert's line was clicked: its game, also while the tab is hidden.
    func open(_ game: SportsGame, in vm: BoringViewModel) {
        BoringViewCoordinator.shared.currentView = .sports
        open(current(game.id) ?? game)
        withAnimation(.spring(response: 0.42, dampingFraction: 0.8)) { vm.open() }
    }

    /// Asked for only while the detail is open; again every 20 s of a live game.
    private func loadDetail() {
        detailTask?.cancel()
        // Only ESPN has periods and plays; what it said before goes out of date.
        if openGame?.source == .tencent, detail != nil || detailFailed {
            detail = nil
            detailFailed = false
        }
        guard let game = openGame, game.source != .tencent, game.league.style == .teams, game.state == .live || game.state == .final, !isAsleep else { return }
        detailTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, let game = self.openGame else { return }
                let result = await self.fetchDetail(game)
                guard !Task.isCancelled, self.openGame?.id == game.id else { return }
                switch result {
                case let .success(answer):
                    if self.detail != answer.value { self.detail = answer.value }
                    self.detailFailed = false
                    Self.log("detail \(game.id) \(answer.bytes / 1024) KB plays=\(answer.value.plays.count)")
                case let .failure(error):
                    self.detailFailed = true
                    Self.log("detail \(game.id) failed: \(error.reason)")
                }
                guard self.openGame?.isLive == true else { return }
                try? await Task.sleep(for: .seconds(self.detailFailed ? 60 : Self.detailInterval))
            }
        }
    }

    // MARK: - Game pages

    private func extrasDidChange(_ pack: SportsLinkPack?) {
        gameLinks = pack.map { SportsGameLinks(provider: $0) }
        links = [:]
        loadLink() // only stops what is under way when it is closed
    }

    /// Drops the lookup under way, a card's or the detail's.
    private func stopLookup() {
        linkTask?.cancel()
        linkTask = nil
        if lookingUp != nil { lookingUp = nil }
    }

    /// The game's page, asked for when its detail opens. `SportsGameLinks`
    /// holds the answers and the misses and knows when a game moved, so it is
    /// asked every time; `links` is only what is shown.
    private func loadLink() {
        stopLookup()
        guard let gameLinks, SportsSettings.findsLinks, !isAsleep, let game = openGame, SportsGameLinks.hasPage(game) else { return }
        let known = gameLinks.page(of: game)
        if links[game.id] != known { links[game.id] = known }
        guard known == nil else { return }
        // Just woken up: no network yet.
        let wait = networkReadyAt.timeIntervalSinceNow
        linkTask = Task { @MainActor [weak self] in
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled, let self else { return }
            let url = await gameLinks.link(for: game)
            guard !Task.isCancelled, self.openGame?.id == game.id, let url else { return }
            self.links[game.id] = url
        }
    }

    /// A game card was clicked. With `opensLinks` on, its page opens
    /// in the browser and the detail stays one click away on the card's info
    /// button; the tap waits at most a moment and falls back to the detail
    /// here. Nothing opens once the click is superseded or the Scores tab is
    /// closed meanwhile.
    func openFromCard(_ game: SportsGame) {
        // Clicked again while it is being looked up: that click still counts.
        guard lookingUp != game.id else { return }
        stopLookup()
        guard let gameLinks, SportsSettings.findsLinks, SportsSettings.opensLinks, SportsGameLinks.hasPage(game) else { return open(game) }
        lookingUp = game.id
        linkTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let action = await gameLinks.tap(game) { self.isTabVisible }
            // Whoever cancelled has cleared `lookingUp`; it may be another game's now.
            guard !Task.isCancelled else { return }
            self.lookingUp = nil
            // The tab may close while the tap is waiting.
            guard self.isTabVisible, let action else { return }
            // The score may have moved on meanwhile, or the game ended.
            let latest = self.current(game.id) ?? game
            // Only the website's own pages are safe to open.
            if case let .page(url) = action, SportsGameLinks.hasPage(latest), gameLinks.accepts(url) {
                self.links[game.id] = url
                NSWorkspace.shared.open(url)
            } else {
                self.open(latest)
            }
        }
    }

    // MARK: - What is needed

    private var allGames: [String: SportsGame] {
        var games: [String: (SportsGame, Date)] = [:]
        for feed in feeds.values {
            guard let at = feed.answeredAt else { continue }
            for game in feed.games where games[game.id].map({ $0.1 < at }) ?? true { games[game.id] = (game, at) }
        }
        return games.mapValues(\.0)
    }

    /// Every game that already has an ID here.
    private var knownGames: [SportsGame] {
        feeds.values.flatMap(\.games) + checks.values.compactMap(\.next) + (openGame.map { [$0] } ?? [])
    }

    /// The day a game's page is filed under, also past midnight.
    private func pageDay(_ game: SportsGame) -> String {
        feeds.first { $0.value.games.contains { $0.id == game.id } }?.key.day ?? SportsCalendar.sourceDay(game.start)
    }

    private func current(_ id: String) -> SportsGame? { allGames[id] }

    /// Followed teams' games and the picked one: those the closed notch or the
    /// alerts need while the tab is not open.
    private func watched(_ games: [String: SportsGame], now: Date) -> [SportsGame] {
        guard showsClosed || alertsOn || isTabVisible else { return [] }
        var result: [String: SportsGame] = [:]
        for team in teams {
            if let next = checks[team.id]?.next { result[next.id] = games[next.id] ?? next }
            for game in games.values where team.plays(in: game) { result[game.id] = game }
        }
        if let pick, showsClosed || SportsRules.hasAlerts(pick.game) { result[pick.game.id] = games[pick.game.id] ?? pick.game }
        return result.values.filter { !$0.isOver }
    }

    /// Leagues and days worth a request, with the games that decide how often;
    /// nil means every game of the day.
    private func needs(_ now: Date) -> [FeedKey: Set<String>?] {
        var needs: [FeedKey: Set<String>?] = [:]
        let games = allGames
        if showsClosed || alertsOn {
            // A team's own page names the game after the one being played, so
            // the day's page is read too, every few hours: it finds a game
            // that was already running when the app started.
            for team in teams {
                let sport = SportsCatalog.league(team.leagueID).sport
                let id = SportsLeague.sharesTeams(sport) ? SportsCatalog.everything(sport).id : team.leagueID
                for day in feedDays(id, now: now) { needs[FeedKey(league: id, day: day)] = .some([]) }
            }
        }
        for game in watched(games, now: now) {
            let key = FeedKey(league: game.leagueID, day: pageDay(game))
            // Far off: the team check brings it, or the picked game waits.
            let startsIn = game.start.timeIntervalSince(now)
            if startsIn > 12 * 3600, feeds[key] == nil, pick?.game.id != game.id { continue }
            needs[key] = .some(((needs[key] ?? nil) ?? []).union([game.id]))
        }
        if isTabVisible {
            var ids = leagues
            for team in teams where !ids.contains(team.leagueID) { ids.append(team.leagueID) }
            var onPages: Set<String> = []
            for id in ids {
                for day in feedDays(id, now: now) {
                    let key = FeedKey(league: id, day: day)
                    needs[key] = .some(nil)
                    onPages.formUnion(feeds[key]?.games.map(\.id) ?? [])
                }
            }
            // Live when last seen, on a page of a day that is over: asked for
            // until it ends, or it would stay live here.
            for game in games.values where ids.contains(game.leagueID) && !onPages.contains(game.id) && SportsRules.mayStillRun(game, now: now) {
                needs[FeedKey(league: game.leagueID, day: pageDay(game))] = .some(nil)
            }
        }
        return needs
    }

    /// Yesterday's page is only worth it while its late games can still run.
    private func feedDays(_ league: String, now: Date) -> [String] {
        let days = SportsCalendar.feedDays(now: now, timeZone: .current)
        guard SportsCatalog.league(league).style != .teams else { return days }
        // Every day once; then not a tournament's earlier one (1.7 MB for a
        // Grand Slam) while a later one has the same games.
        let pages = days.map { feeds[FeedKey(league: league, day: $0)]?.games ?? [] }
        return days.indices.filter { day in !pages[(day + 1)...].contains { SportsRules.repeats(pages[day], in: $0) } }.map { days[$0] }
    }

    /// Whether a live game is on a page that is still asked for, or may be: its
    /// league has yet to answer. If not, nothing would ever end it.
    private func isKeptUp(_ game: SportsGame, _ needs: [FeedKey: Set<String>?]) -> Bool {
        needs.keys.contains { key in
            guard key.league == game.leagueID else { return false }
            guard let feed = feeds[key], feed.answeredAt != nil else { return true }
            return feed.games.contains { $0.id == game.id }
        }
    }

    // MARK: - Timer

    /// Recomputes what is shown and when to ask next. Call after any change.
    private func update(now: Date = Date()) {
        guard isStarted else { return }
        publish(now)
        guard !isAsleep else { return }
        let needs = needs(now)
        for (key, ids) in needs where feeds[key] == nil {
            var feed = Feed()
            // Known from the team's schedule and not started: wait for it.
            if let ids, !ids.isEmpty {
                let games = watched(allGames, now: now).filter { ids.contains($0.id) }
                if games.allSatisfy({ $0.state == .scheduled }) {
                    feed.due = now.addingTimeInterval(SportsRules.delay(games, bytes: 0, isOnScreen: false, now: now))
                }
            }
            feeds[key] = feed
        }
        // Another team, or the tab: more games may matter on a page than when
        // it was answered. Only ever sooner.
        for (key, ids) in needs {
            guard let feed = feeds[key], let answeredAt = feed.answeredAt, !feed.isAsking, feed.failures == 0 else { continue }
            let due = SportsRules.due(answeredAt: answeredAt, games: feed.games, ids: ids, bytes: feed.bytes, isOnScreen: isTabVisible)
            if due < feed.due { feeds[key]?.due = min(feed.due, max(due, networkReadyAt)) }
        }
        feeds = feeds.filter { key, feed in
            needs[key] != nil || feed.isAsking || now.timeIntervalSince(feed.answeredAt ?? now) < 18 * 3600
        }
        let teamsNeeded = isTabVisible || showsClosed || alertsOn ? teams : []
        for team in teamsNeeded where checks[team.id] == nil { checks[team.id] = TeamCheck() }
        checks = checks.filter { id, _ in teams.contains { $0.id == id } }

        // Ask for what is due, soonest first.
        var free = Self.concurrentRequests - feeds.values.filter(\.isAsking).count - checks.values.filter(\.isAsking).count
        let dueChecks = teamsNeeded.filter { checks[$0.id].map { !$0.isAsking && $0.due <= now } ?? false }
        for team in dueChecks where free > 0 {
            free -= 1
            ask(team)
        }
        let dueFeeds = needs.keys.filter { feeds[$0].map { !$0.isAsking && $0.due <= now } ?? false }
            .sorted { (feeds[$0]?.due ?? now, $0.league) < (feeds[$1]?.due ?? now, $1.league) }
        for key in dueFeeds where free > 0 {
            free -= 1
            ask(key)
        }
        let isAsking = feeds.values.contains(where: \.isAsking) || checks.values.contains(where: \.isAsking)
        if isAsking != isRefreshing { isRefreshing = isAsking }

        // Sleep until the next one. Anything waiting for a free place is picked
        // up when a running request ends.
        var next = needs.keys.compactMap { key in feeds[key].flatMap { $0.isAsking || $0.due <= now ? nil : $0.due } }
        next += teamsNeeded.compactMap { checks[$0.id].flatMap { $0.isAsking || $0.due <= now ? nil : $0.due } }
        if let shown = SportsClosedModel.shared.shown, shown.game.state == .final, let at = finishedAt[shown.game.id] {
            next.append(at.addingTimeInterval(SportsRules.closedLinger)) // leaves the closed notch
        }
        if isTabVisible {
            let calendar = Calendar.current
            next.append(calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86400))
        }
        if next.isEmpty {
            timer?.cancel()
            timer = nil
            timerDue = nil
            if !isAsking, !isIdleLogged {
                isIdleLogged = true
                Self.log("idle, nothing to ask for")
            }
            return
        }
        isIdleLogged = false
        guard let due = next.min(), due != timerDue || timer == nil else { return }
        timer?.cancel()
        timerDue = due
        // A little late lets leagues that are due together go together.
        let delay = max(due.timeIntervalSince(now), 0.2) + 0.1
        if delay > 15 { Self.log("next in \(Int(delay)) s") }
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay), tolerance: .seconds(min(delay * 0.05, 5)))
            guard !Task.isCancelled else { return }
            self?.timer = nil
            self?.timerDue = nil
            self?.update()
        }
    }

    // MARK: - Asking

    private func ask(_ key: FeedKey) {
        let league = key.league.hasSuffix("/all") ? SportsCatalog.everything(String(key.league.dropLast(4))) : SportsCatalog.league(key.league)
        let generation = generation
        let started = Date()
        feeds[key]?.isAsking = true
        feeds[key]?.askedAt = started
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.fetchScoreboard(league, day: key.day)
            guard generation == self.generation, var feed = self.feeds[key] else { return }
            feed.isAsking = false
            let now = Date()
            let milliseconds = Int(now.timeIntervalSince(started) * 1000)
            var news: [SportsNews] = []
            switch result {
            case let .success(answer):
                let games = SportsRules.keepingIDs(answer.value, known: self.knownGames, pick: self.pick?.game)
                self.noteLongEnds(games, now: now)
                feed.games = games
                feed.answeredAt = now
                feed.bytes = answer.bytes
                feed.source = answer.host.source
                feed.failures = 0
                feed.error = nil
                self.feeds[key] = feed
                news = self.look(at: games, now: now)
                let due = SportsRules.due(answeredAt: now, games: games, ids: self.needs(now)[key] ?? nil, bytes: answer.bytes, isOnScreen: self.isTabVisible)
                self.feeds[key]?.due = due
                Self.log("\(key.league) \(key.day) from \(answer.host.rawValue): \(games.count) games, live \(games.filter(\.isLive).count), \(answer.bytes / 1024) KB in \(milliseconds) ms, again in \(Int(due.timeIntervalSince(now))) s")
            case let .failure(error):
                feed.failures = SportsRules.failures(feed.failures, after: error)
                feed.error = error
                let delay = SportsRules.retryDelay(failures: feed.failures, limited: error == .http(429) || error == .http(403))
                feed.due = now.addingTimeInterval(delay)
                self.feeds[key] = feed
                Self.log("\(key.league) \(key.day) failed: \(error.reason) in \(milliseconds) ms, again in \(Int(delay)) s")
            }
            self.update()
            // After the closed notch has the new score: a game that just
            // started then lights up there instead of also getting a line.
            news.forEach(SportsAlertModel.shared.tell)
        }
    }

    private func ask(_ team: SportsTeam) {
        let generation = generation
        checks[team.id]?.isAsking = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.fetchNextGame(team)
            guard generation == self.generation, var check = self.checks[team.id] else { return }
            check.isAsking = false
            let now = Date()
            switch result {
            case let .success(answer):
                let next = answer.value.flatMap { SportsRules.keepingIDs([$0], known: self.knownGames, pick: self.pick?.game).first }
                check.next = next
                check.answeredAt = now
                check.failures = 0
                var delay = SportsRules.teamInterval
                // Again once that game should be over, for the one after it.
                if let start = next?.start, start > now { delay = min(delay, max(start.timeIntervalSince(now) + 3 * 3600, 3600)) }
                check.due = now.addingTimeInterval(delay)
                Self.log("team \(team.id) from \(answer.host.rawValue): next=\(next.map { "\($0.id) \($0.start)" } ?? "none"), again in \(Int(delay)) s")
            case let .failure(error):
                check.failures = SportsRules.failures(check.failures, after: error)
                let delay = SportsRules.retryDelay(failures: check.failures + 2, limited: error == .http(429))
                check.due = now.addingTimeInterval(delay)
                Self.log("team \(team.id) failed: \(error.reason), again in \(Int(delay)) s")
            }
            self.checks[team.id] = check
            self.update()
        }
    }

    // MARK: - Answers

    /// Call before the answer replaces what was known.
    private func noteLongEnds(_ games: [SportsGame], now: Date) {
        longEndedAt = longEndedAt.filter { now.timeIntervalSince($0.value) < SportsRules.lateGame }
        let known = allGames
        for game in games where game.state == .final && known[game.id]?.isLive == true && SportsRules.runsForDays(game, endedAt: now) {
            longEndedAt[game.id] = now
        }
    }

    /// Notes ends, clears a picked game that is over, and finds news.
    private func look(at games: [SportsGame], now: Date) -> [SportsNews] {
        var told: [SportsNews] = []
        for game in games {
            let source = game.source ?? .espn
            let last = lastLook[game.id]?[source]
            let latest = lastLook[game.id]?.values.max { $0.at < $1.at }
            let isRecent = last.map { SportsRules.isComparable($0.game, gap: now.timeIntervalSince($0.at)) } ?? false
            let isFollowed = teams.contains { $0.plays(in: game) }
            let isPicked = pick?.game.id == game.id
            guard isFollowed || isPicked else { continue }
            lastLook[game.id, default: [:]][source] = (game, now)
            if game.state == .final, let latest, latest.game.isLive, now.timeIntervalSince(latest.at) < SportsRules.closedLinger {
                finishedAt[game.id] = now
                for team in teams where team.plays(in: game) { checks[team.id]?.due = now.addingTimeInterval(15 * 60) }
            }
            if isPicked, game.isOver, finishedAt[game.id].map({ now.timeIntervalSince($0) >= SportsRules.closedLinger }) ?? true {
                dropPick(game.state.rawValue)
            }
            guard alertsOn, isRecent, let last, SportsRules.hasAlerts(game) else { continue }
            var marks = SportsMarks(UserDefaults.standard.dictionary(forKey: SportsSettings.marksKey) as? [String: Double] ?? [:])
            let before = marks
            let news = marks.news(from: last.game, to: game, now: now)
            if marks != before { UserDefaults.standard.set(marks.entries, forKey: SportsSettings.marksKey) }
            if let news { told.append(news) }
        }
        return told
    }

    private func publish(_ now: Date) {
        let games = allGames
        let teamGames = { (game: SportsGame) in self.teams.contains { $0.plays(in: game) } }
        let zone = TimeZone.current

        // A picked game that ended, was called off or never came.
        if let pick {
            if let finished = finishedAt[pick.game.id], now.timeIntervalSince(finished) >= SportsRules.closedLinger {
                dropPick("over")
            } else if games[pick.game.id] == nil, now.timeIntervalSince(max(pick.game.start, pick.game.end ?? .distantPast)) > 36 * 3600 {
                dropPick("gone")
            }
        }

        let needs = needs(now)
        let today = SportsRules.sorted(games.values.filter { game in
            (leagues.contains(game.leagueID) || teamGames(game) || game.id == pick?.game.id) && SportsRules.isToday(game, now: now, timeZone: zone, endedAt: longEndedAt[game.id])
                && (!isTabVisible || !game.isLive || isKeptUp(game, needs))
        }, teams: teams)
        if today != self.today { self.today = today }

        var seen = Set(today.map(\.id))
        let upcoming = teams.compactMap { team -> SportsGame? in
            guard var game = checks[team.id]?.next else { return nil }
            // A season's schedule comes without colours.
            if let index = game.sides.firstIndex(where: { $0.id == team.teamID && $0.colour == nil }) { game.sides[index].colour = team.colour }
            return game
        }
            .filter { $0.start > now.addingTimeInterval(-SportsRules.lateGame) && seen.insert($0.id).inserted }
            .sorted { $0.start < $1.start }
        if upcoming != self.upcoming { self.upcoming = upcoming }

        if let open = openGame, let new = games[open.id], new != open {
            openGame = new
            // It started, or ended: the detail has something (final) to say.
            if new.state != open.state || new.source != open.source { loadDetail() }
            // Another start may well be another page.
            if new.start != open.start { loadLink() }
        }

        publishClosed(games, now: now)

        var status = Status()
        let needed = needs.keys.compactMap { key in feeds[key].map { (key, $0) } }
        status.hasAnswer = needed.contains { $0.1.answeredAt != nil } || (needed.isEmpty && !checks.isEmpty)
        var sources = Set(today.map { $0.source ?? .espn })
        if sources.isEmpty { sources = Set(needed.filter { $0.1.answeredAt != nil }.map(\.1.source)) }
        status.sources = SportsSource.allCases.filter((sources.isEmpty ? [source] : sources).contains)
        let failing = needed.filter { $0.1.failures > 0 }
        status.hasFailure = !failing.isEmpty
        status.allFail = !needed.isEmpty && failing.count == needed.count
        // A league that never answered has no age to show.
        status.updatedAt = failing.contains { $0.1.answeredAt == nil } ? nil
            : failing.compactMap(\.1.answeredAt).min() ?? needed.compactMap(\.1.answeredAt).max()
        for (key, feed) in failing {
            if let at = feed.answeredAt, now.timeIntervalSince(at) > SportsRules.staleAfter { status.old[key.league] = at }
        }
        if status != self.status { self.status = status }
    }

    private func publishClosed(_ games: [String: SportsGame], now: Date) {
        var shown: SportsClosedModel.Shown?
        if showsClosed {
            let recent = feeds.values.filter { $0.answeredAt.map { now.timeIntervalSince($0) < SportsRules.closedDropAfter } ?? false }
            var byID: [String: (game: SportsGame, at: Date, failures: Int)] = [:]
            for feed in recent {
                for game in feed.games where byID[game.id].map({ $0.at < feed.answeredAt! }) ?? true {
                    byID[game.id] = (game, feed.answeredAt!, feed.failures)
                }
            }
            if let game = SportsRules.closedGame(byID.values.map(\.game), pick: pick?.game.id, teams: teams, hidden: hidden, finishedAt: finishedAt, now: now),
               let found = byID[game.id] {
                let isOld = game.isLive && found.failures > 0 && now.timeIntervalSince(found.at) > SportsRules.staleAfter
                shown = .init(game: game, fetchedAt: found.at, isOld: isOld)
            }
        }
        let model = SportsClosedModel.shared
        // The time of the answer matters only once it is old.
        if model.shown?.game != shown?.game || model.shown?.isOld != shown?.isOld {
            if model.shown?.game.id != shown?.game.id { Self.log("closed notch shows \(shown?.game.id ?? "no score")") }
            model.shown = shown
        }
    }

    // MARK: - Source

    /// Every request goes through these three, so a replay can stand in.
    private func fetchScoreboard(_ league: SportsLeague, day: String) async -> Result<SportsClient.Answer<[SportsGame]>, SportsClientError> {
        #if DEBUG
        if let answer = SportsReplay.shared.scoreboard(league) { return answer }
        #endif
        return await SportsFeeds.shared.scoreboard(league, day: day, teams: teams)
    }

    private func fetchNextGame(_ team: SportsTeam) async -> Result<SportsClient.Answer<SportsGame?>, SportsClientError> {
        #if DEBUG
        if let answer = SportsReplay.shared.nextGame(team) { return answer }
        #endif
        return await SportsFeeds.shared.nextGame(team)
    }

    private func fetchDetail(_ game: SportsGame) async -> Result<SportsClient.Answer<SportsDetail>, SportsClientError> {
        #if DEBUG
        if let answer = SportsReplay.shared.detail(game) { return answer }
        #endif
        return await SportsFeeds.shared.detail(game)
    }

    static func openSettings() {
        SettingsWindowController.shared.showWindow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NotificationCenter.default.post(name: Notification.Name("kxisland.selectSettingsTab"), object: "Scores")
        }
    }

    #if DEBUG
    /// Asks for a league again now (a new replay frame).
    func debugAsk(_ league: String?) {
        for key in feeds.keys where league == nil || key.league == league { feeds[key]?.due = .distantPast }
        update()
    }

    func debugForget() {
        feeds = [:]
        checks = [:]
        lastLook = [:]
        finishedAt = [:]
        longEndedAt = [:]
        update()
    }

    func debugGame(_ id: String) -> SportsGame? { current(id) ?? upcoming.first { $0.id == id } }

    func debugSleep(_ sleeps: Bool) { sleeps ? willSleep() : didWake() }

    func debugDump() {
        let now = Date()
        Self.log("dump source=\(source.rawValue) leagues=\(leagues) teams=\(teams.map(\.id)) pick=\(pick?.game.id ?? "-") hidden=\(hidden.sorted()) closedOn=\(showsClosed) alerts=\(alertsOn) tab=\(isTabVisible) asleep=\(isAsleep) timer=\(timerDue.map { Int($0.timeIntervalSince(now)) } ?? -1)")
        for (key, feed) in feeds.sorted(by: { $0.key.league < $1.key.league }) {
            Self.log("dump feed \(key.league) \(key.day) \(feed.source.rawValue) games=\(feed.games.count) age=\(feed.answeredAt.map { Int(now.timeIntervalSince($0)) } ?? -1) due=\(Int(max(feed.due.timeIntervalSince(now), -1))) failures=\(feed.failures) needed=\(needs(now)[key] != nil)")
        }
        for (id, check) in checks { Self.log("dump team \(id) next=\(check.next?.id ?? "-") due=\(Int(max(check.due.timeIntervalSince(now), -1)))") }
        for game in (today + upcoming).prefix(30) { Self.log("dump game \(game.id) \(SportsText.spoken(game, now: now, timeZone: .current)) choice=\(closedChoice(game))") }
        Self.log("dump closed=\(SportsClosedModel.shared.shown.map { "\($0.game.id) \($0.game.sides.map { $0.score ?? "-" }) old=\($0.isOld)" } ?? "-") status=\(status)")
    }
    #endif
}
