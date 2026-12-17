//
//  PhoneSnapshot.swift
//  boringNotch
//
//  kxisland: what the phone second screen is sent (first phase: clock,
//  usage, weather, music, device battery). Foundation only, testable with
//  `swiftc`. Times are milliseconds since 1970 (what JS `Date` takes).
//  No session or conversation content in the first phase.
//

import Foundation

struct PhoneSnapshot: Codable, Equatable {
    var t = "snap"
    var v = 1
    var at: Double
    var cfg: Config
    var quota: Quota?
    var alert: Alert?
    var weather: Weather?
    var music: Music?
    var battery: [Battery]

    struct Config: Codable, Equatable {
        /// Pages shown, in order ("clock", "quota", "weather", "music").
        var pages: [String]
        var fixed: String
        /// Seconds per page when rotating; 0 = off.
        var rotate: Int
        /// "used" or "remaining" percentages.
        var value: String
    }

    struct Quota: Codable, Equatable {
        var claude: Provider?
        var codex: Provider?
    }

    struct Provider: Codable, Equatable {
        var windows: [Window]
        /// When the numbers were current.
        var at: Double?
        /// 5-hour window runs out at this time at the current pace.
        var runOutAt: Double?
        /// At the current pace the 5-hour window resets first.
        var lastsUntilReset: Bool
        /// [time, used %] of the current 5-hour window, at most `maxSamples`.
        var samples: [[Double]]
        /// Too old to trust (as the Usage tab dims it).
        var stale: Bool
    }

    struct Window: Codable, Equatable {
        /// "5H", "7D", ...
        var label: String
        var minutes: Int
        var used: Double
        var resetsAt: Double?
    }

    struct Alert: Codable, Equatable {
        /// "low", "critical", "exhausted"
        var kind: String
        var provider: String
        var at: Double
    }

    struct Weather: Codable, Equatable {
        var place: String?
        /// The place's time zone (hours and days are shown in it, as in the notch).
        var tz: String?
        var fetchedAt: Double?
        var now: Now
        var hours: [Hour]
        var days: [Day]

        struct Now: Codable, Equatable {
            var temp: Double
            var code: Int
            var isDay: Bool
        }

        struct Hour: Codable, Equatable {
            var time: Double
            var temp: Double
            var code: Int
            var isDay: Bool
            var pop: Int?
        }

        struct Day: Codable, Equatable {
            /// Midnight at the place.
            var date: Double
            var code: Int
            var hi: Double
            var lo: Double
            var pop: Int?
        }
    }

    struct Music: Codable, Equatable {
        var title: String
        var artist: String
        var album: String
        var playing: Bool
        var duration: Double
        var elapsed: Double
        /// When `elapsed` was true; the phone counts on from here at `rate`.
        var elapsedAt: Double
        var rate: Double
        var coverID: String?
        /// Cover average colour, "#rrggbb".
        var tint: String?
    }

    struct Battery: Codable, Equatable {
        var name: String
        var kind: String
        /// Lowest of single / left / right.
        var percent: Int?
        var charging: Bool
    }

    static let maxSamples = 60
    static let maxText = 200

    static func ms(_ date: Date?) -> Double? {
        date.map { ($0.timeIntervalSince1970 * 1000).rounded() }
    }

    static func ms(_ date: Date) -> Double {
        (date.timeIntervalSince1970 * 1000).rounded()
    }

    /// Text cut to `maxText` characters, control characters removed.
    static func clean(_ text: String, limit: Int = maxText) -> String {
        let filtered = String(String.UnicodeScalarView(text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }))
        return filtered.count > limit ? String(filtered.prefix(limit)) : filtered
    }

    /// Evenly thinned to at most `limit` points, keeping the first and last.
    static func thin(_ samples: [(Date, Double)], limit: Int = maxSamples) -> [[Double]] {
        guard samples.count > limit, limit >= 2 else { return samples.map { [ms($0.0), ($0.1 * 10).rounded() / 10] } }
        let step = Double(samples.count - 1) / Double(limit - 1)
        return (0..<limit).map { i in
            let sample = samples[Int((Double(i) * step).rounded())]
            return [ms(sample.0), (sample.1 * 10).rounded() / 10]
        }
    }

    static let allPages = ["clock", "quota", "weather", "music"]

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }
}
