//
//  WeatherAlertRules.swift
//  boringNotch
//
//  kxisland: weather alerts, first layer. Reads Open-Meteo's hourly forecast
//  and finds rain, snow, thunderstorms, freezing rain, strong gusts and
//  extreme feels-like temperatures starting soon. Pure functions on plain
//  values (Foundation only), so they are tested outside the app with swiftc;
//  see docs/archive/plans/weather-alerts-plan.md.
//
//  The forecast is hourly model data, not radar: "Rain from 15:00" means the
//  hour from 15:00 is forecast to be wet, nothing more precise.
//

import Foundation

/// What a forecast event is about, highest priority first.
enum WeatherAlertKind: String, Codable, CaseIterable, Sendable {
    case thunder
    case freezing
    case snow
    case rain
    case wind
    case cold
    case heat

    /// Lower comes first when several start together.
    var priority: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    /// Extreme cold and heat share one switch ("Extreme temperature").
    var isTemperature: Bool { self == .cold || self == .heat }
}

enum WeatherAlertSensitivity: String, Codable, CaseIterable, Sendable {
    /// Moderate rain or snow and up (the default).
    case moderate
    /// Light rain or snow too.
    case light
}

/// The forecast layer's settings, as plain values.
struct WeatherAlertRuleSettings: Equatable, Sendable {
    var rain = true
    var snow = true
    var thunder = true
    var freezing = true
    var wind = false
    var temperature = true
    var leadHours = WeatherAlertRules.defaultLeadHours
    var sensitivity: WeatherAlertSensitivity = .moderate

    func isOn(_ kind: WeatherAlertKind) -> Bool {
        switch kind {
        case .rain: return rain
        case .snow: return snow
        case .thunder: return thunder
        case .freezing: return freezing
        case .wind: return wind
        case .cold, .heat: return temperature
        }
    }
}

/// A run of forecast hours of one kind.
struct WeatherForecastEvent: Equatable, Codable, Sendable {
    var kind: WeatherAlertKind
    /// Start of the first hour.
    var start: Date
    /// End of the last hour.
    var end: Date
    /// Highest rain probability in the run (rain only).
    var probability: Int?
    /// Highest gust (km/h), or the extreme feels-like temperature (°C).
    var peak: Double?
    var placeID: String

    func hasStarted(_ now: Date) -> Bool { start <= now }
    func hasEnded(_ now: Date) -> Bool { end <= now }
}

enum WeatherAlertRules {
    static let leadChoices = [1, 2, 3, 6]
    static let defaultLeadHours = 2

    /// A forecast fetched longer ago than this is not used (no false alarms from old data).
    static let maxForecastAge: TimeInterval = 3 * 3600
    /// An event that started up to this long ago is still reported ("Raining until 17:00").
    static let startedWindow: TimeInterval = 3600
    /// Temperatures change slowly: looked at this far ahead, whatever the lead time.
    static let temperatureHorizon: TimeInterval = 24 * 3600
    /// At most this many events from one check.
    static let maxEvents = 3

    // Thresholds (moderate / light).
    static func rainAmount(_ sensitivity: WeatherAlertSensitivity) -> Double { sensitivity == .moderate ? 2.5 : 0.3 }
    static func rainProbability(_ sensitivity: WeatherAlertSensitivity) -> Int { sensitivity == .moderate ? 60 : 50 }
    static func snowAmount(_ sensitivity: WeatherAlertSensitivity) -> Double { sensitivity == .moderate ? 1.0 : 0.2 }
    static let thunderCodes: Set<Int> = [95, 96, 99]
    static let freezingCodes: Set<Int> = [56, 57, 66, 67]
    static let gustLimit = 60.0
    static let coldLimit = -25.0
    static let heatLimit = 35.0

    /// Whether one hour counts as `kind`.
    static func hits(_ hour: WeatherForecast.Hour, _ kind: WeatherAlertKind, _ sensitivity: WeatherAlertSensitivity) -> Bool {
        switch kind {
        case .rain:
            guard hour.rain != nil || hour.showers != nil else { return false }
            let amount = (hour.rain ?? 0) + (hour.showers ?? 0)
            guard amount >= rainAmount(sensitivity) else { return false }
            // No probability: the amount alone decides.
            guard let probability = hour.precipitationProbability else { return true }
            return probability >= rainProbability(sensitivity)
        case .snow:
            return (hour.snowfall ?? 0) >= snowAmount(sensitivity)
        case .thunder:
            return thunderCodes.contains(hour.code)
        case .freezing:
            return freezingCodes.contains(hour.code)
        case .wind:
            return (hour.windGusts ?? 0) >= gustLimit
        case .cold:
            return hour.apparentTemperature.map { $0 <= coldLimit } ?? false
        case .heat:
            return hour.apparentTemperature.map { $0 >= heatLimit } ?? false
        }
    }

    /// Every run of hours of `kind` in the forecast (consecutive hits, one hour apart).
    static func runs(_ hours: [WeatherForecast.Hour], _ kind: WeatherAlertKind,
                     _ sensitivity: WeatherAlertSensitivity, placeID: String) -> [WeatherForecastEvent] {
        var events: [WeatherForecastEvent] = []
        var current: WeatherForecastEvent?
        var lastTime: Date?
        for hour in hours.sorted(by: { $0.time < $1.time }) {
            let hourEnd = hour.time.addingTimeInterval(3600)
            let contiguous = lastTime.map { hour.time.timeIntervalSince($0) <= 3600 + 1 } ?? false
            lastTime = hour.time
            guard hits(hour, kind, sensitivity) else {
                if let run = current { events.append(run) }
                current = nil
                continue
            }
            if var run = current, contiguous {
                run.end = hourEnd
                if let probability = hour.precipitationProbability, kind == .rain {
                    run.probability = max(run.probability ?? 0, probability)
                }
                run.peak = peak(run.peak, hour, kind)
                current = run
            } else {
                if let run = current { events.append(run) }
                current = WeatherForecastEvent(
                    kind: kind, start: hour.time, end: hourEnd,
                    probability: kind == .rain ? hour.precipitationProbability : nil,
                    peak: peak(nil, hour, kind), placeID: placeID
                )
            }
        }
        if let run = current { events.append(run) }
        return events
    }

    private static func peak(_ old: Double?, _ hour: WeatherForecast.Hour, _ kind: WeatherAlertKind) -> Double? {
        let value: Double?
        switch kind {
        case .wind: value = hour.windGusts
        case .cold, .heat: value = hour.apparentTemperature
        default: return nil
        }
        guard let value else { return old }
        guard let old else { return value }
        switch kind {
        case .cold: return min(old, value)
        default: return max(old, value)
        }
    }

    /// The events to report now: started at most an hour ago or starting
    /// within the lead time (temperature: within 24 hours), highest priority
    /// first, at most three. Rain overlapping snow (sleet) is reported as snow
    /// only. Nothing when the forecast is more than 3 hours old.
    static func events(hours: [WeatherForecast.Hour], fetchedAt: Date, now: Date, placeID: String,
                       settings: WeatherAlertRuleSettings) -> [WeatherForecastEvent] {
        guard now.timeIntervalSince(fetchedAt) <= maxForecastAge else { return [] }
        var found: [WeatherForecastEvent] = []
        for kind in WeatherAlertKind.allCases where settings.isOn(kind) {
            let horizon = kind.isTemperature ? temperatureHorizon : TimeInterval(settings.leadHours * 3600)
            for event in runs(hours, kind, settings.sensitivity, placeID: placeID)
            where event.start >= now.addingTimeInterval(-startedWindow)
                && event.start <= now.addingTimeInterval(horizon)
                && !event.hasEnded(now) {
                found.append(event)
            }
        }
        // Sleet: snow wins over rain at the same time.
        let snow = found.filter { $0.kind == .snow }
        found.removeAll { rain in
            rain.kind == .rain && snow.contains { $0.start < rain.end && rain.start < $0.end }
        }
        found.sort { ($0.kind.priority, $0.start) < ($1.kind.priority, $1.start) }
        return Array(found.prefix(maxEvents))
    }

    // MARK: - Quiet hours

    /// `start` to `end` in minutes after midnight (Mac's time zone); wraps past
    /// midnight when `end` <= `start` (23:00-07:00).
    static func isQuiet(_ now: Date, start: Int, end: Int, calendar: Calendar = .current) -> Bool {
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        if start == end { return false }
        if start < end { return minute >= start && minute < end }
        return minute >= start || minute < end
    }
}

// MARK: - Marks

/// What was already shown, so nothing repeats (also across relaunches).
/// Stored as [key: shown at (seconds since 1970)]; entries older than 48 hours
/// are dropped.
///
/// - Forecast: `f|<kind>|<start>|<end>|<place ID>`. The forecast often moves a
///   start by an hour or two: an event of the same kind at the same place is
///   the same one when it starts within 2 hours of a shown one, or before a
///   shown one has ended (the same rain, still going, seen in a later forecast).
/// - Official: `o|<colour rank>|<level rank>|<dedup key>`. Shown again only
///   when the colour or level goes up (yellow to orange, watch to warning).
struct WeatherAlertMarks: Equatable, Sendable {
    var entries: [String: Double]

    static let keep: TimeInterval = 48 * 3600
    /// How old the mark of an alert still in force gets before it is renewed.
    static let refreshAfter: TimeInterval = 3600
    static let sameStart: TimeInterval = 2 * 3600
    /// A continued alert is the one marked under an earlier day's key when that
    /// mark is not older than this (a night asleep, not yesterday's other storm).
    static let continuedGap: TimeInterval = 24 * 3600

    init(_ entries: [String: Double] = [:]) { self.entries = entries }

    static func key(_ event: WeatherForecastEvent) -> String {
        "f|\(event.kind.rawValue)|\(Int(event.start.timeIntervalSince1970))|\(Int(event.end.timeIntervalSince1970))|\(event.placeID)"
    }

    static func key(_ alert: WeatherOfficialAlert) -> String {
        "o|\(alert.colour.rawValue)|\(alert.level.rank)|\(alert.dedupKey)"
    }

    func isNew(_ event: WeatherForecastEvent) -> Bool {
        for key in entries.keys where key.hasPrefix("f|\(event.kind.rawValue)|") {
            let parts = key.split(separator: "|", maxSplits: 4, omittingEmptySubsequences: false)
            guard parts.count == 5, String(parts[4]) == event.placeID,
                  let start = Double(parts[2]), let end = Double(parts[3]) else { continue }
            let newStart = event.start.timeIntervalSince1970
            if abs(newStart - start) <= Self.sameStart { return false }
            if newStart >= start, newStart < end { return false }
        }
        return true
    }

    /// Whether a mark with this dedup key, last renewed at `time`, is this alert's.
    private static func isMark(_ dedupKey: String, _ time: Double, of alert: WeatherOfficialAlert, at now: Date) -> Bool {
        if dedupKey == alert.dedupKey { return true }
        guard let continued = alert.continuedKey else { return false }
        return dedupKey.hasPrefix(continued) && now.timeIntervalSince1970 - time <= continuedGap
    }

    func isNew(_ alert: WeatherOfficialAlert, at now: Date) -> Bool {
        for (key, time) in entries where key.hasPrefix("o|") {
            let parts = key.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false)
            guard parts.count == 4, Self.isMark(String(parts[3]), time, of: alert, at: now),
                  let colour = Int(parts[1]), let level = Int(parts[2]) else { continue }
            if alert.colour.rawValue <= colour, alert.level.rank <= level { return false }
        }
        return true
    }

    mutating func mark(_ event: WeatherForecastEvent, at now: Date) {
        entries[Self.key(event)] = now.timeIntervalSince1970
    }

    mutating func mark(_ alert: WeatherOfficialAlert, at now: Date) {
        entries[Self.key(alert)] = now.timeIntervalSince1970
    }

    /// Official alerts can last for days: the marks of those still in force are
    /// renewed, so `keep` counts from when an alert was last seen.
    mutating func refresh(_ active: [WeatherOfficialAlert], at now: Date) {
        for (key, time) in entries where key.hasPrefix("o|") && now.timeIntervalSince1970 - time > Self.refreshAfter {
            let parts = key.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false)
            if parts.count == 4, active.contains(where: { Self.isMark(String(parts[3]), time, of: $0, at: now) }) { entries[key] = now.timeIntervalSince1970 }
        }
    }

    mutating func prune(_ now: Date) {
        entries = entries.filter { now.timeIntervalSince1970 - $0.value <= Self.keep }
    }
}

// MARK: - Text

/// The short line under the camera, and the lines of the tab's list.
/// Format strings go through `String(localized:)` (Chinese in the app,
/// English keys in tests); names of official alerts are translated by
/// `WeatherOfficialAlerts.localizedName`.
enum WeatherAlertText {
    /// "15:00" at the place.
    static func time(_ date: Date, _ timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    /// Rounded, with a real minus sign.
    static func degrees(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        return (rounded < 0 ? "\u{2212}\(-rounded)" : "\(rounded)") + "°"
    }

    /// "15:00" today at the place, "tomorrow 06:00", "Mon 06:00" within a week,
    /// otherwise "Dec 28 06:00".
    static func when(_ date: Date, now: Date, _ timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let clock = time(date, timeZone)
        if calendar.isDate(date, inSameDayAs: now) { return clock }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        if days == 1 { return String(localized: "tomorrow \(clock)") }
        let formatter = DateFormatter()
        // The app's language (AppLanguage sets AppleLanguages at launch).
        formatter.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate((2...6).contains(days) ? "EEE" : "MMMd")
        return "\(formatter.string(from: date)) \(clock)"
    }

    static func banner(_ event: WeatherForecastEvent, now: Date, timeZone: TimeZone) -> String {
        let end = time(event.end, timeZone)
        let start = when(event.start, now: now, timeZone)
        let started = event.hasStarted(now)
        // Time first: the row is narrow (about 10 Chinese characters or 20
        // Latin ones on the smallest notch), and the end is what gets cut.
        switch event.kind {
        case .rain:
            if started { return String(localized: "Rain until \(end)") }
            if let probability = event.probability {
                return String(localized: "\(start) rain · \(probability)%")
            }
            return String(localized: "\(start) rain")
        case .snow:
            return started ? String(localized: "Snow until \(end)") : String(localized: "\(start) snow")
        case .thunder:
            return started ? String(localized: "Thunderstorms until \(end)") : String(localized: "\(start) thunderstorms")
        case .freezing:
            return started ? String(localized: "Freezing rain until \(end)") : String(localized: "\(start) freezing rain")
        case .wind:
            let gust = Int((event.peak ?? WeatherAlertRules.gustLimit).rounded())
            return started ? String(localized: "Gusts \(gust) km/h until \(end)") : String(localized: "\(start) gusts \(gust) km/h")
        case .cold:
            let feels = degrees(event.peak ?? WeatherAlertRules.coldLimit)
            return started ? String(localized: "Extreme cold, feels \(feels)") : String(localized: "\(start) cold \(feels)")
        case .heat:
            let feels = degrees(event.peak ?? WeatherAlertRules.heatLimit)
            return started ? String(localized: "Extreme heat, feels \(feels)") : String(localized: "\(start) heat \(feels)")
        }
    }

    /// "Orange snowfall warning" ("官方 · 橙色 降雪警告").
    static func banner(_ alert: WeatherOfficialAlert, chinese: Bool) -> String {
        let name = WeatherOfficialAlerts.localizedName(alert, chinese: chinese)
        switch alert.colour {
        case .yellow: return String(localized: "Yellow \(name)")
        case .orange: return String(localized: "Orange \(name)")
        case .red: return String(localized: "Red \(name)")
        }
    }
}
