//
//  FantasyLinkParser.swift
//  boringNotch
//
//  kxisland: finds the league in a pasted ESPN fantasy basketball link or
//  number. Foundation only (tested on its own).
//

import Foundation

enum FantasyLinkParser {
    struct League: Equatable, Sendable {
        let leagueID: Int
        /// Nil when the link does not say.
        let season: Int?
    }

    /// Any basketball page of a league will do, or just the league's number.
    /// A team in the link is ignored: it may be anyone's.
    static func league(in text: String) -> League? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = number(text) { return League(leagueID: id, season: nil) }
        guard let link = URLComponents(string: text.contains("://") ? text : "https://" + text),
              ["https", "http"].contains(link.scheme?.lowercased()),
              link.host?.lowercased() == "fantasy.espn.com",
              link.path.lowercased().split(separator: "/").first == "basketball" else { return nil }
        func value(_ name: String) -> Int? {
            link.queryItems?.first { $0.name.lowercased() == name }?.value.flatMap(number)
        }
        guard let id = value("leagueid") else { return nil }
        return League(leagueID: id, season: value("seasonid"))
    }

    /// The year the season ends in; from July on, the next one's.
    static func season(at date: Date) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
        let year = calendar.component(.year, from: date)
        return calendar.component(.month, from: date) >= 7 ? year + 1 : year
    }

    /// The seasons to look for a league in, the likeliest first. In summer the
    /// next one may not be open yet, or the league not renewed.
    static func seasons(of league: League, at date: Date) -> [Int] {
        league.season.map { [$0] } ?? [season(at: date), season(at: date) - 1]
    }

    /// Plain digits above zero: Int() alone would take "+5" and "-5" too.
    private static func number(_ text: String) -> Int? {
        guard text.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(text), number > 0 else { return nil }
        return number
    }
}
