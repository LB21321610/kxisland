//
//  WeatherCodes.swift
//  boringNotch
//
//  kxisland: WMO weather interpretation codes (as Open-Meteo returns them)
//  to a monochrome SF Symbol (day / night) and a short description.
//  Symbol names checked against the system's name_availability.plist: all
//  are available on macOS 12 or earlier.
//

import Foundation

enum WeatherCode {
    struct Info: Equatable {
        let day: String
        let night: String
        /// English key in Localizable.xcstrings.
        let textKey: String
    }

    static func info(_ code: Int) -> Info {
        switch code {
        case 0: return Info(day: "sun.max", night: "moon.stars", textKey: "Clear")
        case 1: return Info(day: "sun.max", night: "moon", textKey: "Mostly clear")
        case 2: return Info(day: "cloud.sun", night: "cloud.moon", textKey: "Partly cloudy")
        case 3: return Info(day: "cloud", night: "cloud", textKey: "Overcast")
        case 45, 48: return Info(day: "cloud.fog", night: "cloud.fog", textKey: "Fog")
        case 51, 53, 55: return Info(day: "cloud.drizzle", night: "cloud.drizzle", textKey: "Drizzle")
        case 56, 57: return Info(day: "cloud.sleet", night: "cloud.sleet", textKey: "Freezing drizzle")
        case 61, 63: return Info(day: "cloud.rain", night: "cloud.rain", textKey: "Rain")
        case 65: return Info(day: "cloud.heavyrain", night: "cloud.heavyrain", textKey: "Heavy rain")
        case 66, 67: return Info(day: "cloud.sleet", night: "cloud.sleet", textKey: "Freezing rain")
        case 71, 73, 77: return Info(day: "cloud.snow", night: "cloud.snow", textKey: "Snow")
        case 75: return Info(day: "snowflake", night: "snowflake", textKey: "Heavy snow")
        case 80, 81: return Info(day: "cloud.sun.rain", night: "cloud.moon.rain", textKey: "Showers")
        case 82: return Info(day: "cloud.heavyrain", night: "cloud.heavyrain", textKey: "Heavy showers")
        case 85, 86: return Info(day: "cloud.snow", night: "cloud.snow", textKey: "Snow showers")
        case 95: return Info(day: "cloud.bolt.rain", night: "cloud.bolt.rain", textKey: "Thunderstorm")
        case 96, 99: return Info(day: "cloud.hail", night: "cloud.hail", textKey: "Thunderstorm with hail")
        default: return Info(day: "cloud", night: "cloud", textKey: "Unknown conditions")
        }
    }

    static func symbol(_ code: Int, isDay: Bool) -> String {
        let info = info(code)
        return isDay ? info.day : info.night
    }

    /// The description in the app's language.
    static func text(_ code: Int) -> String {
        L(info(code).textKey)
    }
}
