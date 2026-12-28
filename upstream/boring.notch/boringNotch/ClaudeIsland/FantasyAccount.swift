//
//  FantasyAccount.swift
//  boringNotch
//
//  kxisland: the ESPN sign-in and the chosen fantasy league.
//
//  - The session is in the Keychain (FantasyKeychain) and in memory, nowhere
//    else. The chosen league and the ones added by link are in UserDefaults.
//  - The Keychain is read silently. Only the user's click on "Sign in" may
//    make macOS ask.
//

import Combine
import Foundation

@MainActor
final class FantasyAccount: ObservableObject {
    static let shared = FantasyAccount()

    enum State: Equatable {
        /// The Keychain has not been read yet.
        case unknown
        case signedOut
        case signedIn
    }

    enum LeagueList: Equatable {
        case idle, loading, loaded
        case failed(FantasyError)
    }

    @Published private(set) var state = State.unknown
    /// ESPN's list plus the ones added by link.
    @Published private(set) var leagues: [FantasyLeagueRef] = []
    @Published private(set) var leagueList = LeagueList.idle
    @Published private(set) var selected: FantasyLeagueRef?
    /// The sign-in window is open.
    @Published private(set) var isSigningIn = false
    /// The last sign-in could not be kept in the Keychain.
    @Published private(set) var couldNotSave = false
    /// Signed out here, but the Keychain item is still there.
    @Published private(set) var couldNotDelete = false
    /// There is a saved session that macOS did not let the app read.
    @Published private(set) var needsKeychainAccess = false

    /// Only for FantasyModel to hand to FantasyClient. Nil when signed out.
    private(set) var credentials: FantasyCredentials?

    private static let selectedKey = "kxisland.fantasy.selected"
    private static let addedKey = "kxisland.fantasy.added"

    private var added: [FantasyLeagueRef] = []
    /// ESPN's last answer. Nil before the first one.
    private var listed: [FantasyLeagueRef]?
    private var isStarted = false
    private var isAskingKeychain = false
    private var login: FantasyLoginWindow?
    private var leagueTask: Task<Void, Never>?
    /// Goes up with every sign-in and sign-out: answers for an earlier one are dropped.
    private var generation = 0

    private init() {}

    // MARK: - Session

    /// Reads the Keychain once; later calls do nothing. Never at launch: only
    /// when the Fantasy page or its settings are first shown.
    func start() {
        guard !isStarted else { return }
        isStarted = true
        Task { await readKeychain(allowPrompt: false) }
    }

    private func readKeychain(allowPrompt: Bool) async {
        let started = generation
        let stored = await FantasyKeychain.load(allowPrompt: allowPrompt)
        guard generation == started else { return }
        switch stored {
        case let .session(session):
            added = Self.saved([FantasyLeagueRef].self, Self.addedKey) ?? []
            selected = Self.saved(FantasyLeagueRef.self, Self.selectedKey)
            begin(session)
        case .nothing:
            needsKeychainAccess = false
            state = .signedOut
        case .unreadable:
            needsKeychainAccess = true
            state = .signedOut
        }
    }

    /// Opens the sign-in window, or brings it to the front. A saved session
    /// that could not be read is tried first, and macOS may ask this time.
    func signIn() {
        isStarted = true
        if let login { return login.show() }
        guard !isAskingKeychain else { return }
        guard state == .unknown || needsKeychainAccess else { return openLogin() }
        isAskingKeychain = true
        Task {
            await readKeychain(allowPrompt: true)
            isAskingKeychain = false
            if state != .signedIn { openLogin() }
        }
    }

    private func openLogin() {
        let login = FantasyLoginWindow { [weak self] session in
            guard let self else { return }
            self.login = nil
            if let session { self.signedIn(session) }
            self.isSigningIn = false
        }
        self.login = login
        isSigningIn = true
        login.show()
    }

    private func signedIn(_ session: FantasyCredentials) {
        // Another account, or one that cannot be compared: its leagues are not this one's.
        if session.swid != credentials?.swid { forgetLeagues() }
        begin(session)
        let started = generation
        Task {
            let isSaved = await FantasyKeychain.save(session)
            if generation == started { couldNotSave = !isSaved }
        }
    }

    /// `state` comes last, and is set even when it does not change:
    /// FantasyModel takes it as the sign of a new session.
    private func begin(_ session: FantasyCredentials) {
        generation += 1
        credentials = session
        couldNotSave = false
        couldNotDelete = false
        needsKeychainAccess = false
        updateLeagues()
        state = .signedIn
        ClaudeIslandModel.logger.info("fantasy: signed in")
        reloadLeagues()
    }

    /// Forgets the session, the leagues and the choice, on this Mac only.
    func signOut() {
        generation += 1
        let started = generation
        login?.close()
        leagueTask?.cancel()
        credentials = nil
        couldNotSave = false
        needsKeychainAccess = false
        state = .signedOut
        forgetLeagues()
        ClaudeIslandModel.logger.info("fantasy: signed out")
        Task {
            let isDeleted = await FantasyKeychain.delete()
            if generation == started { couldNotDelete = !isDeleted }
        }
    }

    // MARK: - Leagues

    func reloadLeagues() {
        guard let swid = credentials?.swid else { return }
        leagueTask?.cancel()
        leagueList = .loading
        leagueTask = Task {
            let result = await FantasyClient.leagues(swid: swid)
            guard !Task.isCancelled else { return }
            switch result {
            case let .success(found) where found.isEmpty && hasListed: listFailed(.notFound)
            case let .success(found):
                listed = found
                updateLeagues()
                choose(Self.choice(selected, listed: found, from: leagues))
                leagueList = .loaded
            case let .failure(error): listFailed(error)
            }
        }
    }

    /// ESPN has listed a league before. "None" (its 404) is then taken for a
    /// failure: it must not cost the user their choice.
    private var hasListed: Bool {
        if let listed, !listed.isEmpty { return true }
        guard let selected else { return false }
        return !added.contains { $0.id == selected.id }
    }

    private func listFailed(_ error: FantasyError) {
        leagueList = .failed(error)
        ClaudeIslandModel.logger.info("fantasy: league list failed: \(error.reason, privacy: .public)")
    }

    func select(_ league: FantasyLeagueRef) {
        choose(leagues.first { $0.id == league.id } ?? selected)
    }

    enum AddFailure: Equatable {
        case notALink
        case unread(FantasyError)
    }

    /// Adds and chooses the league of a pasted link or number. Nil when that
    /// worked. Kept only once ESPN has shown it, in that season: a wrong one
    /// would stay in the list for good.
    func add(link: String) async -> AddFailure? {
        guard let credentials, let found = FantasyLinkParser.league(in: link) else { return .notALink }
        let known = listed?.filter { $0.leagueID == found.leagueID }.max { $0.season < $1.season }
        if let known, known.season >= found.season ?? 0 {
            choose(known)
            return nil
        }
        let started = generation
        for season in FantasyLinkParser.seasons(of: found, at: Date()) {
            let league = FantasyLeagueRef(leagueID: found.leagueID, season: season, teamID: nil, name: "")
            let result = await FantasyClient.board(league, credentials)
            guard generation == started else { return nil }
            switch result {
            case .success:
                if !added.contains(where: { $0.id == league.id }) {
                    added.append(league)
                    Self.save(added, Self.addedKey)
                }
                choose(league)
                updateLeagues()
                return nil
            case .failure(.notFound): continue
            case let .failure(error): return .unread(error)
            }
        }
        return .unread(.notFound)
    }

    private func choose(_ league: FantasyLeagueRef?) {
        guard league != selected else { return }
        selected = league
        Self.save(league, Self.selectedKey)
    }

    private func updateLeagues() {
        // Until ESPN has answered, the saved choice stands in for its list.
        leagues = Self.merged(listed ?? [selected].compactMap { $0 }, added)
    }

    private func forgetLeagues() {
        listed = nil
        added = []
        leagues = []
        selected = nil
        leagueList = .idle
        UserDefaults.standard.removeObject(forKey: Self.selectedKey)
        UserDefaults.standard.removeObject(forKey: Self.addedKey)
    }

    /// ESPN's leagues first. One added by link goes when ESPN lists the same
    /// league, in that season or a later one.
    nonisolated static func merged(_ listed: [FantasyLeagueRef], _ added: [FantasyLeagueRef]) -> [FantasyLeagueRef] {
        var result = listed
        for league in added where !result.contains(where: { $0.leagueID == league.leagueID && $0.season >= league.season }) {
            result.append(league)
        }
        return result
    }

    /// The chosen league in the newest season ESPN lists, else as it was
    /// chosen, else the only one there is, else nil: the user chooses.
    nonisolated static func choice(_ chosen: FantasyLeagueRef?, listed: [FantasyLeagueRef], from leagues: [FantasyLeagueRef]) -> FantasyLeagueRef? {
        if let chosen, let same = listed.filter({ $0.leagueID == chosen.leagueID && $0.season >= chosen.season }).max(by: { $0.season < $1.season })
            ?? leagues.first(where: { $0.id == chosen.id }) {
            return same
        }
        return leagues.count == 1 ? leagues[0] : nil
    }

    // MARK: - UserDefaults (nothing secret)

    private static func saved<Value: Decodable>(_ type: Value.Type, _ key: String) -> Value? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private static func save<Value: Encodable>(_ value: Value?, _ key: String) {
        UserDefaults.standard.set(value.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
    }
}
