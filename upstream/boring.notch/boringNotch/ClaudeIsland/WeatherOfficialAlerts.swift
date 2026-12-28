//
//  WeatherOfficialAlerts.swift
//  boringNotch
//
//  kxisland: weather alerts, second layer. Official warnings from Environment
//  Canada (api.weather.gc.ca, region polygons) and the US National Weather
//  Service (api.weather.gov, by point). Parsing, filtering, point in polygon,
//  colour, Chinese names and dedup keys only (Foundation only, tested with
//  swiftc); the requests are made by WeatherAlertModel.
//
//  Checked 2026-12-16 (docs/archive/plans/weather-alerts-plan.md, step 1): Canadian alerts
//  are Polygons today (MultiPolygon handled too); `expiration_datetime` is the
//  bulletin's, not the event's end. NWS alerts by forecast zone have no
//  geometry, so the point query is trusted.
//

import Foundation

struct WeatherOfficialAlert: Equatable, Codable, Sendable, Identifiable {
    enum Source: String, Codable, Sendable {
        case canada
        case us
    }

    enum Level: String, Codable, Sendable {
        case advisory
        case watch
        case warning

        /// Higher is more serious (a watch becoming a warning shows again).
        var rank: Int {
            switch self {
            case .advisory: return 0
            case .watch: return 1
            case .warning: return 2
            }
        }
    }

    enum Colour: Int, Codable, Comparable, Sendable {
        case yellow = 1
        case orange = 2
        case red = 3

        static func < (lhs: Colour, rhs: Colour) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    var source: Source
    var level: Level
    var colour: Colour
    /// Canada: short name ("Snowfall"); US: the event ("Winter Storm Warning").
    var name: String
    /// Canada: "snowfall warning"; US: the headline.
    var title: String
    /// Region ("Halifax Metro and Halifax County West", "Northeast Aroostook; ...").
    var area: String
    var start: Date?
    var end: Date?
    var expires: Date?
    var text: String?
    /// Canada: "NS" (first of "BC/YT"), for the link.
    var province: String?
    var dedupKey: String
    /// Canada, a bulletin that continues an alert: what `dedupKey` starts with
    /// on every day of it. Nil for a new alert, and for the US.
    var continuedKey: String?

    var id: String { dedupKey }

    /// Over: past its end, or its bulletin expired.
    func isOver(_ now: Date) -> Bool {
        if let end, end <= now { return true }
        if let expires, expires <= now { return true }
        return false
    }
}

enum WeatherOfficialAlerts {
    // MARK: Sources

    /// Which services to ask: by country code when known; a city saved before
    /// alerts has none, so a place in the North America box asks both.
    static func sources(countryCode: String?, latitude: Double, longitude: Double) -> [WeatherOfficialAlert.Source] {
        if let code = countryCode?.uppercased(), !code.isEmpty {
            switch code {
            case "CA": return [.canada]
            case "US": return [.us]
            default: return []
            }
        }
        return isInNorthAmericaBox(latitude: latitude, longitude: longitude) ? [.canada, .us] : []
    }

    static func isInNorthAmericaBox(latitude: Double, longitude: Double) -> Bool {
        (24...84).contains(latitude) && (-170 ... -50).contains(longitude)
    }

    static let canadaURL = URL(string: "https://api.weather.gc.ca/collections/weather-alerts/items")!
    static let usURL = URL(string: "https://api.weather.gov/alerts/active")!
    /// NWS asks for a User-Agent; a generic name, nothing about the user.
    static let userAgent = "kxisland-weather"

    /// Coordinates are rounded to two decimals (about 1 km), as for the forecast.
    static func requestURL(_ source: WeatherOfficialAlert.Source, latitude: Double, longitude: Double) -> URL {
        let lat = (latitude * 100).rounded() / 100
        let lon = (longitude * 100).rounded() / 100
        switch source {
        case .canada:
            var components = URLComponents(url: canadaURL, resolvingAgainstBaseURL: false)!
            let box = [lon - 0.05, lat - 0.05, lon + 0.05, lat + 0.05].map { String(format: "%.2f", $0) }
            components.queryItems = [
                URLQueryItem(name: "f", value: "json"),
                URLQueryItem(name: "bbox", value: box.joined(separator: ",")),
            ]
            return components.url!
        case .us:
            var components = URLComponents(url: usURL, resolvingAgainstBaseURL: false)!
            components.queryItems = [
                URLQueryItem(name: "point", value: String(format: "%.2f,%.2f", lat, lon)),
            ]
            return components.url!
        }
    }

    /// The official page: Canada's province alert table (no coordinates), or
    /// the NWS forecast page for the point (its hazards are listed at the top).
    static func pageURL(_ alert: WeatherOfficialAlert, latitude: Double, longitude: Double, french: Bool = false) -> URL? {
        switch alert.source {
        case .canada:
            var components = URLComponents(string: french ? "https://meteo.gc.ca/index_f.html" : "https://weather.gc.ca/index_e.html")!
            if let province = alert.province, !province.isEmpty {
                components.queryItems = [URLQueryItem(name: "alertTableFilterProv", value: province)]
            }
            return components.url
        case .us:
            return URL(string: String(format: "https://forecast.weather.gov/MapClick.php?lat=%.2f&lon=%.2f", latitude, longitude))
        }
    }

    // MARK: Canada

    private struct CanadaResponse: Decodable {
        struct Feature: Decodable {
            struct Properties: Decodable {
                var alert_type: String?
                var alert_code: String?
                var alert_short_name_en: String?
                var alert_name_en: String?
                var risk_colour_en: String?
                var status_en: String?
                var validity_datetime: String?
                var event_end_datetime: String?
                var expiration_datetime: String?
                var feature_name_en: String?
                var alert_text_en: String?
                var province: String?
            }
            var properties: Properties
            var geometry: Geometry?
        }
        var features: [Feature]?
    }

    /// Polygon or MultiPolygon, `[longitude, latitude]` pairs.
    struct Geometry: Decodable, Equatable {
        /// Polygons, each an outer ring and its holes.
        var polygons: [[[[Double]]]]

        private enum CodingKeys: String, CodingKey { case type, coordinates }

        init(polygons: [[[[Double]]]]) { self.polygons = polygons }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            switch try container.decode(String.self, forKey: .type) {
            case "Polygon":
                polygons = [try container.decode([[[Double]]].self, forKey: .coordinates)]
            case "MultiPolygon":
                polygons = try container.decode([[[[Double]]]].self, forKey: .coordinates)
            default:
                polygons = []
            }
        }

        func contains(latitude: Double, longitude: Double) -> Bool {
            polygons.contains { polygon in
                guard let outer = polygon.first, WeatherOfficialAlerts.ring(outer, contains: longitude, latitude) else { return false }
                return !polygon.dropFirst().contains { WeatherOfficialAlerts.ring($0, contains: longitude, latitude) }
            }
        }
    }

    /// Ray casting on one ring.
    static func ring(_ ring: [[Double]], contains x: Double, _ y: Double) -> Bool {
        var inside = false
        var j = ring.count - 1
        for i in 0..<ring.count {
            guard ring[i].count >= 2, ring[j].count >= 2 else { j = i; continue }
            let (xi, yi, xj, yj) = (ring[i][0], ring[i][1], ring[j][0], ring[j][1])
            if (yi > y) != (yj > y), x < (xj - xi) * (y - yi) / (yj - yi) + xi {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    /// Alerts for the point: not ended, inside the region, a warning / watch /
    /// advisory (statements are left out: many and noisy), bulletin not expired.
    static func parseCanada(_ data: Data, latitude: Double, longitude: Double, now: Date) throws -> [WeatherOfficialAlert] {
        let response = try JSONDecoder().decode(CanadaResponse.self, from: data)
        var alerts: [WeatherOfficialAlert] = []
        for feature in response.features ?? [] {
            let p = feature.properties
            guard p.status_en?.lowercased() != "ended" else { continue }
            let level: WeatherOfficialAlert.Level
            switch p.alert_type?.lowercased() {
            case "warning": level = .warning
            case "watch": level = .watch
            case "advisory": level = .advisory
            default: continue
            }
            guard let geometry = feature.geometry, geometry.contains(latitude: latitude, longitude: longitude) else { continue }
            let colour: WeatherOfficialAlert.Colour
            switch p.risk_colour_en?.lowercased() {
            case "red": colour = .red
            case "orange": colour = .orange
            default: colour = .yellow
            }
            let start = date(p.validity_datetime)
            // Every bulletin of an alert in force moves its start to about the time
            // of that bulletin, and there is no event number: the day in the key
            // changes while the alert goes on. "changed_from" (French "remplace")
            // is an alert in force that replaced another one, not an old one
            // (both checked 2026-12-23).
            let kindKey = "ec|\(p.alert_code ?? p.alert_short_name_en ?? "?")|\(p.alert_type?.lowercased() ?? "?")|"
            let alert = WeatherOfficialAlert(
                source: .canada, level: level, colour: colour,
                name: p.alert_short_name_en ?? p.alert_name_en ?? p.alert_code ?? "Alert",
                title: p.alert_name_en ?? p.alert_short_name_en ?? "",
                area: p.feature_name_en ?? "",
                start: start, end: date(p.event_end_datetime), expires: date(p.expiration_datetime),
                text: p.alert_text_en,
                province: p.province?.split(separator: "/").first.map(String.init),
                dedupKey: kindKey + dayKey(start),
                continuedKey: p.status_en?.lowercased() == "continued" ? kindKey : nil
            )
            if alert.isOver(now) { continue }
            alerts.append(alert)
        }
        return deduplicated(alerts)
    }

    // MARK: US

    private struct USResponse: Decodable {
        struct Feature: Decodable {
            struct Properties: Decodable {
                var event: String?
                var severity: String?
                var status: String?
                var messageType: String?
                var onset: String?
                var effective: String?
                var ends: String?
                var expires: String?
                var headline: String?
                var description: String?
                var areaDesc: String?
                var id: String?
                var references: [Reference]?
                var parameters: Parameters?
            }
            struct Reference: Decodable {
                var identifier: String?
                var sent: String?
            }
            struct Parameters: Decodable {
                var VTEC: [String]?
            }
            var properties: Properties
        }
        var features: [Feature]?
    }

    /// The same for every update of one event, whose onset moves to the time of
    /// the update once it has begun (checked 2026-12-18): the VTEC event
    /// ("KBOX.WS.W.0012": office, kind, level, number), which nearly every alert
    /// has. Without one, the first message it updates, or its own id.
    private static func eventKey(_ p: USResponse.Feature.Properties, event: String, start: Date?) -> String {
        // "/O.CON.KBOX.WS.W.0012.000000T0000Z-261220T0600Z/"; an upgrade also
        // lists the event it replaces (UPG).
        let events = (p.parameters?.VTEC ?? []).compactMap { code -> (action: String, key: String)? in
            let parts = code.trimmingCharacters(in: CharacterSet(charactersIn: "/")).split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count >= 6 else { return nil }
            return (String(parts[1]), parts[2...5].joined(separator: "."))
        }
        if let current = events.first(where: { !["UPG", "CAN", "EXP"].contains($0.action) }) ?? events.first {
            return current.key
        }
        let first = (p.references ?? [])
            .compactMap { reference in reference.identifier.map { (id: $0, sent: date(reference.sent) ?? .distantFuture) } }
            .min { $0.sent < $1.sent }
        return first?.id ?? p.id ?? "\(event)|\(hourKey(start))"
    }

    /// Actual alerts that are not cancellations, Moderate and up, not expired.
    static func parseUS(_ data: Data, now: Date) throws -> [WeatherOfficialAlert] {
        let response = try JSONDecoder().decode(USResponse.self, from: data)
        var alerts: [WeatherOfficialAlert] = []
        for feature in response.features ?? [] {
            let p = feature.properties
            guard p.status?.lowercased() == "actual", p.messageType?.lowercased() != "cancel" else { continue }
            let colour: WeatherOfficialAlert.Colour
            switch p.severity?.lowercased() {
            case "extreme": colour = .red
            case "severe": colour = .orange
            case "moderate": colour = .yellow
            default: continue
            }
            let event = p.event ?? "Alert"
            let lower = event.lowercased()
            let level: WeatherOfficialAlert.Level = lower.hasSuffix("warning") || lower.hasSuffix("emergency")
                ? .warning : lower.hasSuffix("watch") ? .watch : .advisory
            let start = date(p.onset) ?? date(p.effective)
            let expires = date(p.expires)
            let alert = WeatherOfficialAlert(
                source: .us, level: level, colour: colour, name: event,
                title: p.headline ?? event, area: p.areaDesc ?? "",
                start: start, end: date(p.ends) ?? expires, expires: expires,
                text: p.description, province: nil,
                dedupKey: "nws|\(eventKey(p, event: event, start: start))"
            )
            if alert.isOver(now) { continue }
            alerts.append(alert)
        }
        return deduplicated(alerts)
    }

    /// One alert per dedup key (regions overlap, updates repeat): the most
    /// serious one, highest colour first.
    static func deduplicated(_ alerts: [WeatherOfficialAlert]) -> [WeatherOfficialAlert] {
        var best: [String: WeatherOfficialAlert] = [:]
        var order: [String] = []
        for alert in alerts {
            if let old = best[alert.dedupKey] {
                if (alert.colour, alert.level.rank) > (old.colour, old.level.rank) { best[alert.dedupKey] = alert }
            } else {
                best[alert.dedupKey] = alert
                order.append(alert.dedupKey)
            }
        }
        return order.compactMap { best[$0] }
            .sorted { ($0.colour.rawValue, $0.level.rank) > ($1.colour.rawValue, $1.level.rank) }
    }

    // MARK: Dates

    static func date(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        return ISO8601DateFormatter().date(from: text)
    }

    private static func utcFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = format
        return formatter
    }

    static func dayKey(_ date: Date?) -> String {
        date.map { utcFormatter("yyyy-MM-dd").string(from: $0) } ?? "?"
    }

    static func hourKey(_ date: Date?) -> String {
        date.map { utcFormatter("yyyy-MM-dd'T'HH").string(from: $0) } ?? "?"
    }

    // MARK: Names

    /// Canada's short names and the first words of NWS events.
    static let chineseNames: [String: String] = [
        "snowfall": "降雪", "rainfall": "降雨", "wind": "大风", "high wind": "大风",
        "freezing rain": "冻雨", "freezing drizzle": "冻毛毛雨", "winter storm": "冬季风暴",
        "blizzard": "暴风雪", "extreme cold": "极寒", "cold weather": "寒冷", "heat": "高温",
        "excessive heat": "酷热", "extreme heat": "极端高温", "thunderstorm": "雷暴",
        "severe thunderstorm": "强雷暴", "fog": "大雾", "dense fog": "大雾", "tornado": "龙卷风",
        "flood": "洪水", "flash flood": "山洪", "coastal flood": "沿海洪水", "areal flood": "区域洪水",
        "snow squall": "雪飑", "blowing snow": "吹雪", "frost": "霜冻", "freeze": "冰冻",
        "hard freeze": "严重冰冻", "arctic outflow": "北极冷气流", "hurricane": "飓风",
        "tropical storm": "热带风暴", "storm surge": "风暴潮", "dust storm": "沙尘暴",
        "ice storm": "冰暴", "winter weather": "冬季天气", "lake effect snow": "湖效应降雪",
        "wind chill": "风寒", "extreme wind": "极端大风", "storm": "风暴", "gale": "大风",
        "red flag": "火险", "fire weather": "火险", "air quality": "空气质量", "weather": "天气",
        "special weather": "特殊天气", "squall": "飑线", "avalanche": "雪崩", "brisk wind": "强风",
        "lake wind": "湖面大风", "wind chill (extreme cold)": "风寒",
    ]

    static let chineseLevels: [String: String] = [
        "warning": "警告", "watch": "关注", "advisory": "提示", "emergency": "紧急警告", "statement": "声明",
    ]

    /// "降雪警告" in Chinese when the name is known, otherwise the English
    /// name ("Snow Squall Advisory", "snowfall warning").
    static func localizedName(_ alert: WeatherOfficialAlert, chinese: Bool) -> String {
        switch alert.source {
        case .canada:
            guard chinese else { return alert.title.isEmpty ? alert.name : alert.title }
            guard let name = chineseNames[alert.name.lowercased()] else { return alert.title.isEmpty ? alert.name : alert.title }
            return name + (chineseLevels[alert.level.rawValue] ?? "")
        case .us:
            guard chinese else { return alert.name }
            let words = alert.name.split(separator: " ").map(String.init)
            guard let last = words.last, let level = chineseLevels[last.lowercased()],
                  let name = chineseNames[words.dropLast().joined(separator: " ").lowercased()] else { return alert.name }
            return name + level
        }
    }
}
