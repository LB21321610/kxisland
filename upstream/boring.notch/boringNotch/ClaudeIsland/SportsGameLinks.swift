//
//  SportsGameLinks.swift
//  boringNotch
//
//  kxisland: opening one game's page on another website in the browser. A game has no
//  address of its own here; a website is asked for it (SportsLinkProvider)
//  and the answer is kept for a while, so a card tapped twice asks the website
//  once. A tap waits three seconds at most: a game whose page is not known by
//  then opens its detail instead, and only a tap still on screen may open
//  anything at all. Foundation only, so it can be tested.
//

import Foundation

// MARK: - Asking a website

enum SportsLinkResult: Equatable, Sendable {
    case found(URL), notFound, failed
}

/// One website that can point at a game's page. Nothing but the site's
/// own pages are ever opened: `allowedHosts` is the whole list.
protocol SportsLinkProvider: Sendable {
    /// The only hosts a link may open, and only over https.
    var allowedHosts: Set<String> { get }
    /// The page of this game on this website. `notFound` means the site says
    /// there is none; `failed`, that the site could not be asked at all.
    func find(_ game: SportsGame) async -> SportsLinkResult
}

// MARK: - Tapping a card

enum SportsLinkAction: Equatable, Sendable {
    /// Open the game's page.
    case page(URL)
    /// Open the game's detail instead: no page, or none known in time.
    case details
}

@MainActor final class SportsGameLinks {
    /// A tap waits this long for a page and then opens the detail: the card
    /// must never feel stuck. (nonisolated: default arguments are written in
    /// the caller's world, which is not always this actor's.)
    nonisolated static let tapTimeout: TimeInterval = 3
    /// A "no page" is believed this long; after that the site is asked again.
    nonisolated static let missAgain: TimeInterval = 10 * 60

    private let provider: any SportsLinkProvider
    /// The page found for a game, and the start it was found for: a game that
    /// moved may well have another row, so it is asked about again.
    private var answers: [String: (url: URL, start: Date)] = [:]
    /// When the site last said "no page" for a game.
    private var misses: [String: Date] = [:]

    init(provider: any SportsLinkProvider) { self.provider = provider }

    /// Only https, and only the site's own hosts.
    nonisolated func accepts(_ url: URL) -> Bool {
        url.scheme == "https" && provider.allowedHosts.contains(url.host?.lowercased() ?? "")
    }

    /// A game with a page to look for: not over or called off, two named sides (a
    /// tournament has its own bracket) and no team still to be decided.
    nonisolated static func hasPage(_ game: SportsGame) -> Bool {
        !game.isOver && game.sides.count == 2 && game.groupID == nil && game.sides.allSatisfy { side in
            side.abbreviation != "TBD" && !side.id.hasPrefix("-")
        }
    }

    // MARK: One look

    /// The game's page for the detail view, which may wait as long as it
    /// takes. Nil: the site has no page, could not be asked, or the asker is
    /// gone — a cancelled task opens nothing.
    func link(for game: SportsGame, now: Date = Date()) async -> URL? {
        var url = page(of: game)
        if url == nil, !isMissing(game, now: now) {
            let result = await provider.find(game)
            // The answer is written down even when nobody wants it any more.
            remember(result, for: game, now: now)
            if case .found(let found) = result { url = found }
        }
        guard !Task.isCancelled else { return nil }
        return url
    }

    /// One tap of a game's card: its page when one is known within the
    /// seconds, the detail otherwise. Nil means the tap is no longer wanted
    /// (cancelled, or the score page closed meanwhile): open nothing then.
    func tap(_ game: SportsGame, timeout: TimeInterval = tapTimeout, now: Date = Date(),
             isShowing: () -> Bool) async -> SportsLinkAction? {
        var action: SportsLinkAction?
        if let url = page(of: game) {
            action = .page(url)
        } else if isMissing(game, now: now) {
            action = .details
        } else if let result = await ask(game, timeout: timeout) {
            remember(result, for: game, now: now)
            switch result {
            case .found(let url): action = .page(url)
            case .notFound, .failed: action = .details
            }
        } else {
            action = .details // timed out: nothing learned, nothing written
        }
        guard !Task.isCancelled, isShowing() else { return nil }
        return action
    }

    /// The site's answer, or nil when the seconds run out first. The loser is
    /// dropped at once: a timeout means the detail now, not the page later.
    private func ask(_ game: SportsGame, timeout: TimeInterval) async -> SportsLinkResult? {
        let provider = self.provider
        return await withTaskGroup(of: SportsLinkResult?.self) { group in
            group.addTask { await provider.find(game) }
            group.addTask { try? await Task.sleep(nanoseconds: UInt64(max(0, timeout) * 1_000_000_000)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    // MARK: What is remembered

    /// The page already found for this game. A game that moved asks again:
    /// its row is another one now.
    func page(of game: SportsGame) -> URL? {
        guard let answer = answers[game.id] else { return nil }
        guard answer.start == game.start else { answers[game.id] = nil; return nil }
        return answer.url
    }

    /// The site said "no page" too recently to ask again.
    private func isMissing(_ game: SportsGame, now: Date) -> Bool {
        guard let at = misses[game.id] else { return false }
        guard now.timeIntervalSince(at) < Self.missAgain else { misses[game.id] = nil; return false }
        return true
    }

    /// Write down what the site said. A failure writes nothing: a site that
    /// could not be asked says nothing about the game.
    private func remember(_ result: SportsLinkResult, for game: SportsGame, now: Date) {
        switch result {
        case .found(let url):
            answers[game.id] = (url, game.start)
            misses[game.id] = nil
        case .notFound:
            answers[game.id] = nil
            misses[game.id] = now
        case .failed:
            break
        }
    }
}
