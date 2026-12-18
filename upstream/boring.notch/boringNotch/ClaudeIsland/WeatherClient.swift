//
//  WeatherClient.swift
//  boringNotch
//
//  kxisland: Open-Meteo forecast and city search (no API key; free tier is for
//  non-commercial use, data under CC BY 4.0: https://open-meteo.com/en/licence).
//  Plain GETs on an ephemeral session: no cookies, no cache, nothing about
//  this Mac but the coordinates (rounded to two decimals, about 1 km).
//

import Foundation

/// A place the forecast is for: a city picked in Settings, or the Mac's location.
struct WeatherPlace: Codable, Equatable, Hashable, Sendable {
    var name: String
    var admin1: String?
    var country: String?
    var latitude: Double
    var longitude: Double
    var timezone: String?
    /// ISO code from the city search ("CA", "US"); nil for cities saved before
    /// weather alerts (picks the official alert source).
    var countryCode: String?

    /// Name, region and country, leaving out parts that repeat the name.
    var parts: [String] {
        var parts = [name]
        for part in [admin1, country] {
            if let part, !part.isEmpty, !parts.contains(part) { parts.append(part) }
        }
        return parts
    }

    /// "Toronto, Ontario, Canada" (logs, cache).
    var fullName: String { parts.joined(separator: ", ") }

    /// "多伦多，安大略，加拿大" in Chinese, "Toronto, Ontario, Canada" in English.
    var displayName: String {
        parts.joined(separator: AppLanguage.current == .chinese ? "，" : ", ")
    }

    /// Identifies the place in the cache without storing its coordinates.
    var cacheID: String { "city|\(fullName)" }
}

struct WeatherForecast: Codable, Equatable, Sendable {
    struct Current: Codable, Equatable, Sendable {
        var time: Date
        var temperature: Double
        var apparentTemperature: Double?
        var code: Int
        var isDay: Bool
        var windSpeed: Double?
        var humidity: Double?
        var precipitation: Double?
    }

    struct Hour: Codable, Equatable, Sendable {
        var time: Date
        var temperature: Double
        var code: Int
        var precipitationProbability: Int?
        var isDay: Bool
        // For weather alerts; optional, so caches written before them still load.
        /// Rain + showers + snow (water), mm in the hour.
        var precipitation: Double?
        var rain: Double?
        var showers: Double?
        /// cm in the hour.
        var snowfall: Double?
        /// km/h.
        var windGusts: Double?
        var apparentTemperature: Double?
    }

    struct Day: Codable, Equatable, Sendable {
        /// Midnight at the place.
        var date: Date
        var code: Int
        var high: Double
        var low: Double
        var precipitationProbability: Int?
    }

    var timeZoneID: String
    var utcOffsetSeconds: Int
    var current: Current
    var hours: [Hour]
    var days: [Day]

    /// The place's time zone (times and weekdays are shown in it).
    var timeZone: TimeZone {
        TimeZone(identifier: timeZoneID) ?? TimeZone(secondsFromGMT: utcOffsetSeconds) ?? .current
    }

    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    /// `count` hours starting with the one that contains `now`. Open-Meteo's
    /// `forecast_hours` starts at the current hour (checked 2026-12-05: at
    /// 22:43 the first entry was 22:00), so this matches its own "now".
    func hours(from now: Date, count: Int) -> [Hour] {
        guard let start = hours.lastIndex(where: { $0.time <= now }) else { return [] }
        return Array(hours[start...].prefix(count))
    }

    /// `count` days starting with today at the place.
    func days(from now: Date, count: Int) -> [Day] {
        let today = calendar.startOfDay(for: now)
        return Array(days.filter { $0.date >= today }.prefix(count))
    }

    func today(_ now: Date) -> Day? {
        let today = calendar.startOfDay(for: now)
        return days.first { $0.date == today }
    }
}

enum WeatherClientError: Error, Equatable, LocalizedError {
    case http(Int)
    case rateLimited
    case badData(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case let .http(code): return "HTTP \(code)"
        case .rateLimited: return "HTTP 429"
        case let .badData(reason): return reason
        case let .network(reason): return reason
        }
    }
}

enum WeatherClient {
    static let forecastURL = URL(string: "https://api.open-meteo.com/v1/forecast")!
    static let searchURL = URL(string: "https://geocoding-api.open-meteo.com/v1/search")!
    static let timeout: TimeInterval = 15
    #if DEBUG
    /// Debug builds only: ask this forecast URL instead (to test failures).
    static let debugURLKey = "kxisland.debugOpenMeteoURL"
    #endif

    private static var forecastBase: URL {
        #if DEBUG
        if let text = UserDefaults.standard.string(forKey: debugURLKey), !text.isEmpty, let url = URL(string: text) {
            return url
        }
        #endif
        return forecastURL
    }

    static func forecastRequestURL(latitude: Double, longitude: Double) -> URL {
        var components = URLComponents(url: forecastBase, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.2f", latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.2f", longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,apparent_temperature,weather_code,is_day,wind_speed_10m,relative_humidity_2m,precipitation"),
            URLQueryItem(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability,is_day,precipitation,rain,showers,snowfall,wind_gusts_10m,apparent_temperature"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "6"),
        ]
        return components.url!
    }

    static func fetchForecast(latitude: Double, longitude: Double) async -> Result<WeatherForecast, WeatherClientError> {
        switch await get(forecastRequestURL(latitude: latitude, longitude: longitude)) {
        case let .success(data):
            do { return .success(try parseForecast(data)) } catch let error as WeatherClientError {
                return .failure(error)
            } catch {
                return .failure(.badData(error.localizedDescription))
            }
        case let .failure(error):
            return .failure(error)
        }
    }

    /// Up to 8 places matching `name`, names in `language` ("zh" or "en") where
    /// GeoNames has them.
    static func search(_ name: String, language: String) async -> Result<[WeatherPlace], WeatherClientError> {
        var components = URLComponents(url: searchURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "count", value: "8"),
            URLQueryItem(name: "language", value: language),
            URLQueryItem(name: "format", value: "json"),
        ]
        switch await get(components.url!) {
        case let .success(data):
            struct Response: Decodable {
                struct Result: Decodable {
                    var name: String
                    var admin1: String?
                    var country: String?
                    var latitude: Double
                    var longitude: Double
                    var timezone: String?
                    var country_code: String?
                }
                var results: [Result]?
            }
            guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
                return .failure(.badData("Unreadable search result"))
            }
            return .success((response.results ?? []).map {
                WeatherPlace(name: $0.name, admin1: $0.admin1, country: $0.country,
                             latitude: $0.latitude, longitude: $0.longitude, timezone: $0.timezone,
                             countryCode: $0.country_code?.uppercased())
            })
        case let .failure(error):
            return .failure(error)
        }
    }

    private static func get(_ url: URL) async -> Result<Data, WeatherClientError> {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(from: url)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 429 { return .failure(.rateLimited) }
            guard code == 200 else { return .failure(.http(code)) }
            return .success(data)
        } catch {
            return .failure(.network(error.localizedDescription))
        }
    }

    // MARK: Parsing

    private struct RawForecast: Decodable {
        struct Current: Decodable {
            var time: String
            var temperature_2m: Double?
            var apparent_temperature: Double?
            var weather_code: Int?
            var is_day: Int?
            var wind_speed_10m: Double?
            var relative_humidity_2m: Double?
            var precipitation: Double?
        }
        struct Hourly: Decodable {
            var time: [String]
            var temperature_2m: [Double?]
            var weather_code: [Int?]
            var precipitation_probability: [Int?]?
            var is_day: [Int?]?
            var precipitation: [Double?]?
            var rain: [Double?]?
            var showers: [Double?]?
            var snowfall: [Double?]?
            var wind_gusts_10m: [Double?]?
            var apparent_temperature: [Double?]?
        }
        struct Daily: Decodable {
            var time: [String]
            var weather_code: [Int?]
            var temperature_2m_max: [Double?]
            var temperature_2m_min: [Double?]
            var precipitation_probability_max: [Int?]?
        }
        var timezone: String?
        var utc_offset_seconds: Int?
        var current: Current?
        var hourly: Hourly?
        var daily: Daily?
    }

    /// Open-Meteo times are local to the place, without an offset
    /// ("2026-12-05T22:30", days "2026-12-05"). With timezone=auto every time
    /// in the answer uses the one offset in effect when it was asked
    /// (utc_offset_seconds), also past a daylight-saving change inside the
    /// forecast, so times are read with that fixed offset. Days are calendar
    /// days of the place's named zone, which is also what the views show.
    static func parseForecast(_ data: Data) throws -> WeatherForecast {
        let raw: RawForecast
        do {
            raw = try JSONDecoder().decode(RawForecast.self, from: data)
        } catch {
            throw WeatherClientError.badData("Unreadable forecast")
        }
        let offset = raw.utc_offset_seconds ?? 0
        let zone = raw.timezone.flatMap(TimeZone.init(identifier:)) ?? TimeZone(secondsFromGMT: offset) ?? .current
        let fixedZone = raw.utc_offset_seconds.flatMap(TimeZone.init(secondsFromGMT:)) ?? zone
        let timeFormatter = Self.formatter("yyyy-MM-dd'T'HH:mm", fixedZone)
        let dayFormatter = Self.formatter("yyyy-MM-dd", zone)

        guard let current = raw.current, let currentTime = timeFormatter.date(from: current.time),
              let temperature = current.temperature_2m, let code = current.weather_code else {
            throw WeatherClientError.badData("Forecast has no current weather")
        }

        var hours: [WeatherForecast.Hour] = []
        if let hourly = raw.hourly {
            for (index, text) in hourly.time.enumerated() {
                guard let time = timeFormatter.date(from: text),
                      let temperature = hourly.temperature_2m[safe: index] ?? nil,
                      let code = hourly.weather_code[safe: index] ?? nil else { continue }
                let rain = hourly.precipitation_probability?[safe: index] ?? nil
                let isDay = (hourly.is_day?[safe: index] ?? nil).map { $0 == 1 } ?? true
                hours.append(.init(time: time, temperature: temperature, code: code,
                                   precipitationProbability: rain, isDay: isDay,
                                   precipitation: hourly.precipitation?[safe: index] ?? nil,
                                   rain: hourly.rain?[safe: index] ?? nil,
                                   showers: hourly.showers?[safe: index] ?? nil,
                                   snowfall: hourly.snowfall?[safe: index] ?? nil,
                                   windGusts: hourly.wind_gusts_10m?[safe: index] ?? nil,
                                   apparentTemperature: hourly.apparent_temperature?[safe: index] ?? nil))
            }
        }

        var days: [WeatherForecast.Day] = []
        if let daily = raw.daily {
            for (index, text) in daily.time.enumerated() {
                guard let date = dayFormatter.date(from: text),
                      let code = daily.weather_code[safe: index] ?? nil,
                      let high = daily.temperature_2m_max[safe: index] ?? nil,
                      let low = daily.temperature_2m_min[safe: index] ?? nil else { continue }
                let rain = daily.precipitation_probability_max?[safe: index] ?? nil
                days.append(.init(date: date, code: code, high: high, low: low, precipitationProbability: rain))
            }
        }
        guard !hours.isEmpty, !days.isEmpty else {
            throw WeatherClientError.badData("Forecast has no hours or days")
        }

        return WeatherForecast(
            timeZoneID: zone.identifier,
            utcOffsetSeconds: offset,
            current: .init(
                time: currentTime, temperature: temperature,
                apparentTemperature: current.apparent_temperature, code: code,
                isDay: (current.is_day ?? 1) == 1, windSpeed: current.wind_speed_10m,
                humidity: current.relative_humidity_2m, precipitation: current.precipitation
            ),
            hours: hours,
            days: days
        )
    }

    private static func formatter(_ format: String, _ zone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone
        formatter.dateFormat = format
        return formatter
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
