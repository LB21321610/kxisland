//
//  SportsLinkPack.swift
//  boringNotch
//
//  kxisland: rules for finding a game's page on another website: where its
//  schedule is, how a row reads and what it calls leagues and teams. The rules
//  come sealed with the app (sports-extra.dat, written by
//  tools/dev/link-pack/run.sh) and are read with a password only; without it
//  there is nothing here to ask or to show. Foundation and crypto only, so it
//  can be tested.
//

import CommonCrypto
import CryptoKit
import Foundation

struct SportsLinkPack: Codable, Equatable, Sendable {
    /// Where the schedule is read.
    let schedule: URL
    /// The only hosts a link may open, and only over https.
    let hosts: Set<String>
    /// A game's page, with {id} for the site's own number.
    let page: String
    let userAgent: String
    /// The schedule's clock carries no zone of its own.
    let zone: String
    /// Starts this close (seconds) are one game.
    let tolerance: TimeInterval
    /// What the schedule is cut at, and how a day's and a game's piece begin.
    let row: String
    let dayRow: String
    let gameRow: String
    /// Patterns, each with the value in its last group. `side` has two: the
    /// attributes (where `sideTitle` is looked for) and the text.
    let day: String
    let id: String
    let clock: String
    let league: String
    let side: String
    let sideTitle: String
    /// League id -> how the site's league begins.
    let leagues: [String: String]
    /// Team name as `SportsSearch.fold` leaves it -> the site's names for it.
    let teams: [String: [String]]
    /// Language -> the words on screen.
    let text: [String: [String: String]]

    func text(_ key: String, language: String) -> String {
        text[language]?[key] ?? text["en"]?[key] ?? ""
    }
}

// MARK: - Sealed

extension SportsLinkPack {
    private static let saltSize = 16
    /// Slow on purpose: the sealed file is public, so guessing must cost.
    private static let rounds: UInt32 = 600_000

    /// Takes a moment; not for the main thread. Nil: another password, or a damaged file.
    static func open(_ sealed: Data, password: String) -> SportsLinkPack? {
        guard sealed.count > saltSize, let key = key(password, salt: Data(sealed.prefix(saltSize))),
              let box = try? AES.GCM.SealedBox(combined: sealed.dropFirst(saltSize)),
              let plain = try? AES.GCM.open(box, using: key) else { return nil }
        return try? JSONDecoder().decode(SportsLinkPack.self, from: plain)
    }

    func sealed(password: String) -> Data? {
        let salt = Data((0..<Self.saltSize).map { _ in UInt8.random(in: .min ... .max) })
        guard let plain = try? JSONEncoder().encode(self), let key = Self.key(password, salt: salt),
              let box = try? AES.GCM.seal(plain, using: key).combined else { return nil }
        return salt + box
    }

    private static func key(_ password: String, salt: Data) -> SymmetricKey? {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, password.utf8.count,
                                          [UInt8](salt), salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                                          rounds, &bytes, bytes.count)
        return status == kCCSuccess ? SymmetricKey(data: bytes) : nil
    }
}

// MARK: - The schedule

extension SportsLinkPack: SportsLinkProvider {
    /// One row of the site's schedule.
    struct Match: Equatable, Sendable {
        /// The site's own number.
        let id: String
        let league: String
        let home: String
        let away: String
        let start: Date
    }

    var allowedHosts: Set<String> { hosts }

    /// A schedule that cannot be read is a failure (ask again next time); one
    /// that simply has no row for this game is the answer "no page".
    func find(_ game: SportsGame) async -> SportsLinkResult {
        var request = URLRequest(url: schedule)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        // Ephemeral: nothing of the site is written to disk.
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let html = String(data: data, encoding: .utf8) else { return .failed }
        let rows = matches(html)
        // A page without rows is the site being rebuilt, not a quiet day.
        guard !rows.isEmpty else { return .failed }
        guard let row = match(game, in: rows), let url = pageURL(row.id) else { return .notFound }
        return .found(url)
    }

    func matches(_ html: String) -> [Match] {
        var matches: [Match] = []
        var today: String?
        for part in html.components(separatedBy: row) {
            if part.hasPrefix(dayRow) {
                today = Self.first(day, in: part)
            } else if part.hasPrefix(gameRow) {
                guard let today, let id = Self.first(id, in: part),
                      let clock = Self.first(clock, in: part),
                      let league = Self.first(league, in: part),
                      let start = start(day: today, time: clock) else { continue }
                // Two names per row, the host first; the title is the name.
                let names = Self.all(side, in: part).filter { $0.count > 2 }.prefix(2).map { side -> String in
                    Self.first(sideTitle, in: side[1]) ?? side[2].trimmingCharacters(in: .whitespacesAndNewlines)
                }
                guard names.count == 2, names.allSatisfy({ !$0.isEmpty }) else { continue }
                matches.append(Match(id: id,
                                     league: league.trimmingCharacters(in: .whitespacesAndNewlines),
                                     home: names[0], away: names[1], start: start))
            }
        }
        return matches
    }

    /// The day of a row and its clock, as one moment.
    func start(day: String, time: String) -> Date? {
        let date = day.split(separator: "-").compactMap { Int($0) }
        let clock = time.split(separator: ":").compactMap { Int($0) }
        guard date.count == 3, clock.count >= 2, let timeZone = TimeZone(identifier: zone) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(from: DateComponents(year: date[0], month: date[1], day: date[2],
                                                  hour: clock[0], minute: clock[1]))
    }

    // MARK: One game

    /// The row of this game, or nil when the schedule does not say which one
    /// it is. The league and both teams must agree — in either order, since a
    /// game's sides are hosts first in soccer and visitors first in the North
    /// American sports — and the start must be the closest one, and only one.
    func match(_ game: SportsGame, in schedule: [Match]) -> Match? {
        guard game.hasTime, game.sides.count == 2, let league = leagues[game.leagueID],
              let one = names(of: game.sides[0]), let two = names(of: game.sides[1]) else { return nil }
        func isSameTeams(_ row: Match) -> Bool {
            (one.contains(row.home) && two.contains(row.away)) || (one.contains(row.away) && two.contains(row.home))
        }
        var closest: [Match] = []
        var gap: TimeInterval = .infinity
        for row in schedule where row.league.hasPrefix(league) && isSameTeams(row) {
            let distance = abs(row.start.timeIntervalSince(game.start))
            guard distance <= tolerance else { continue }
            if distance < gap {
                gap = distance
                closest = [row]
            } else if distance == gap {
                closest.append(row)
            }
        }
        // Two starts this close are two games of the same teams, and this
        // file will not say which one. Rows of one start are pages of one
        // game; the smallest number decides which to open.
        guard closest.count > 0, Set(closest.map(\.start)).count == 1 else { return nil }
        return closest.min { (Int($0.id) ?? 0, $0.id) < (Int($1.id) ?? 0, $1.id) }
    }

    /// Only a plain number is one: the id comes out of the site's HTML and
    /// ends up in an address.
    func pageURL(_ id: String) -> URL? {
        guard !id.isEmpty, id.allSatisfy(\.isNumber) else { return nil }
        return URL(string: page.replacingOccurrences(of: "{id}", with: id))
    }

    /// How the site writes this side. The app's names are English; Tencent
    /// Sports already gives Chinese ones, which are then used as they are.
    private func names(of side: SportsSide) -> [String]? {
        if let names = teams[SportsSearch.fold(side.name)] { return names }
        return side.name.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF } ? [side.name] : nil
    }

    // MARK: Reading a row

    private static func first(_ pattern: String, in text: String) -> String? {
        all(pattern, in: text).first?.last.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Every match of the pattern, with its capture groups.
    private static func all(_ pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, options: [], range: range).map { match in
            (0..<match.numberOfRanges).map { index in
                let group = match.range(at: index)
                guard group.location != NSNotFound, let swift = Range(group, in: text) else { return "" }
                return String(text[swift])
            }
        }
    }
}
