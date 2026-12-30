//
//  WeatherModel.swift
//  boringNotch
//
//  kxisland: weather for the open notch's fifth tab. Reads Open-Meteo on a
//  timer (15 / 30 / 60 minutes) for the city picked in Settings, keeps the last
//  forecast on disk, and backs off when requests fail. Logs never contain
//  coordinates: only the place name, source, timing and error reason.
//

import AppKit
import Combine
import CoreLocation
import Foundation

enum WeatherSettings {
    /// JSON of a `WeatherPlace`. No key: no city picked.
    static let cityKey = "kxisland.weatherCity"
    static let useLocationKey = "kxisland.weatherUseCurrentLocation"
    static let refreshMinutesKey = "kxisland.weatherRefreshMinutes"

    static let refreshChoices = [15, 30, 60]
    static let defaultRefreshMinutes = 30

    /// Two requests are at least this far apart (city and location switches excepted).
    static let minInterval: TimeInterval = 60
    /// Opening the tab refreshes data older than this.
    static let tabRefreshAfter: TimeInterval = 10 * 60
    /// Older data is dimmed...
    static let dimAfter: TimeInterval = 2 * 3600
    /// ...and from here replaced by an "out of date" note.
    static let expireAfter: TimeInterval = 12 * 3600

    static var city: WeatherPlace? {
        guard let text = UserDefaults.standard.string(forKey: cityKey), let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(WeatherPlace.self, from: data)
    }

    static func setCity(_ place: WeatherPlace?) {
        guard let place, let data = try? JSONEncoder().encode(place), let text = String(data: data, encoding: .utf8) else {
            UserDefaults.standard.removeObject(forKey: cityKey)
            return
        }
        UserDefaults.standard.set(text, forKey: cityKey)
    }

    static var useLocation: Bool {
        UserDefaults.standard.object(forKey: useLocationKey) as? Bool ?? false
    }

    static var refreshMinutes: Int {
        let value = UserDefaults.standard.integer(forKey: refreshMinutesKey)
        return refreshChoices.contains(value) ? value : defaultRefreshMinutes
    }

    /// Something shows or watches the weather: its tab, the alerts, the notch
    /// buddy, or the phone's weather page. Nothing is fetched otherwise.
    static var isUsed: Bool {
        NotchTabSettings.layout.isShown(.weather)
            || WeatherAlertSettings.isEnabled
            || NotchBuddySettings.usesWeather
            || (PhoneCompanionSettings.isEnabled && PhoneCompanionSettings.pages.contains("weather"))
    }
}

/// "Use current location", as Settings and the tab show it.
enum WeatherLocationStatus: Equatable {
    case off
    case locating
    case located(String)
    /// Never asked: the toggle shows the system dialog.
    case needsPermission
    case denied
    case servicesOff
    /// No fix this time (timeout or error); the city is used meanwhile.
    case failed

    var isLocated: Bool {
        if case .located = self { return true }
        return false
    }

    /// Location may still give a place (no permission problem).
    var isUsable: Bool {
        switch self {
        case .locating, .located, .failed: return true
        default: return false
        }
    }
}

enum WeatherSource: String, Codable, Sendable {
    /// The city picked in Settings.
    case manual
    /// The Mac's current location.
    case location
}

@MainActor
final class WeatherModel: ObservableObject {
    static let shared = WeatherModel()

    @Published private(set) var forecast: WeatherForecast?
    @Published private(set) var fetchedAt: Date?
    /// Name shown above the temperature (city name, or the located place).
    @Published private(set) var placeName: String?
    @Published private(set) var source: WeatherSource = .manual
    @Published private(set) var isFetching = false
    /// Reason of the last failed request; nil after a success.
    @Published private(set) var lastError: String?
    @Published private(set) var city = WeatherSettings.city
    @Published private(set) var useLocation = WeatherSettings.useLocation
    @Published private(set) var refreshMinutes = WeatherSettings.refreshMinutes
    @Published private(set) var locationStatus: WeatherLocationStatus = .off
    /// Nobody uses the weather (`WeatherSettings.isUsed`): no requests, no timer.
    @Published private(set) var isPaused = false

    /// Last fix and its place name (memory only; a move under 5 km keeps both).
    private var lastLocation: CLLocation?
    private var lastLocationName: String?
    /// ISO country code of the last fix (memory only; picks the official alert source).
    private var lastLocationCountry: String?
    /// Saved cities whose missing country code was looked up this run.
    private var countryLookupTried: Set<String> = []
    static let locationPlaceID = "location"
    static let sameLocationDistance: CLLocationDistance = 5_000

    /// Cache ID of the place `forecast` belongs to (weather alerts read it).
    private(set) var placeID: String?
    private var lastAttempt: Date?
    private var backoff: TimeInterval = 0
    private var backoffUntil: Date?
    private var timerTask: Task<Void, Never>?
    /// Bumped by every request; an answer for an older one is dropped.
    private var generation = 0
    private var observers: [NSObjectProtocol] = []
    private var isStarted = false
    #if DEBUG
    /// `weather:fixture:<file>`: read this Open-Meteo JSON instead of the network.
    var debugFixture: URL?
    #endif

    enum Trigger {
        /// Timer, wake, tab shown: skipped during back-off or within a minute of the last request.
        case automatic
        /// Refresh button: skipped within a minute of the last request.
        case user
        /// City or location switch, debug: always asks.
        case forced
    }

    private init() {}

    // MARK: - Lifecycle

    func start() {
        guard !isStarted else { return }
        isStarted = true
        if useLocation { locationStatus = initialLocationStatus() }
        loadCache()

        observers.append(NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { WeatherModel.shared.settingsDidChange() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { WeatherModel.shared.refresh(reason: "wake", trigger: .automatic) }
        })

        isPaused = !WeatherSettings.isUsed
        if isPaused {
            ClaudeIslandModel.logger.info("weather: paused, nothing uses it (launch)")
        } else {
            refreshIfDue(reason: "launch")
        }
    }

    /// At launch and when the weather is used again: asks now unless the
    /// forecast is recent and for the right place.
    private func refreshIfDue(reason: String) {
        if hasPlace, placeID == currentPlaceID, let fetchedAt,
           Date().timeIntervalSince(fetchedAt) < Double(refreshMinutes * 60) {
            scheduleNext()
        } else {
            refresh(reason: reason, trigger: lastAttempt == nil || placeID != currentPlaceID ? .forced : .automatic)
        }
    }

    private func pause() {
        isPaused = true
        timerTask?.cancel()
        if isFetching {
            // The answer is dropped, so the next request need not wait a minute.
            generation += 1
            isFetching = false
            lastAttempt = nil
        }
        ClaudeIslandModel.logger.info("weather: paused, nothing uses it")
    }

    /// There is something to show the weather for: a city, or location
    /// without a permission problem.
    var hasPlace: Bool { city != nil || (useLocation && locationStatus.isUsable) }

    /// The place the next request is expected to be for.
    private var currentPlaceID: String? {
        if useLocation, locationStatus == .locating || locationStatus.isLocated { return Self.locationPlaceID }
        return city?.cacheID ?? (useLocation ? Self.locationPlaceID : nil)
    }

    private func initialLocationStatus() -> WeatherLocationStatus {
        let provider = WeatherLocationProvider.shared
        if !provider.servicesEnabled { return .servicesOff }
        if provider.authorization == .notDetermined { return .needsPermission }
        return provider.isAuthorized ? .locating : .denied
    }

    /// Permission changed (the system dialog was answered, or System Settings).
    func locationAuthorizationDidChange() {
        guard useLocation else { return }
        locationStatus = initialLocationStatus()
        refresh(reason: "location permission changed", trigger: .forced)
    }

    func setTabVisible(_ visible: Bool) {
        guard visible else { return }
        let age = fetchedAt.map { Date().timeIntervalSince($0) } ?? .infinity
        if age > WeatherSettings.tabRefreshAfter {
            refresh(reason: "tab shown", trigger: .automatic)
        }
    }

    private func settingsDidChange() {
        let city = WeatherSettings.city
        let useLocation = WeatherSettings.useLocation
        let minutes = WeatherSettings.refreshMinutes
        var placeChanged = false
        if city != self.city {
            self.city = city
            placeChanged = true
        }
        if useLocation != self.useLocation {
            self.useLocation = useLocation
            locationStatus = useLocation ? initialLocationStatus() : .off
            placeChanged = true
        }
        let minutesChanged = minutes != refreshMinutes
        if minutesChanged { refreshMinutes = minutes }
        let isUsed = WeatherSettings.isUsed
        let resumes = isPaused && isUsed
        if resumes {
            isPaused = false
            ClaudeIslandModel.logger.info("weather: resumed")
        } else if !isUsed, !isPaused {
            pause()
        }
        if isPaused {
            // Another place's forecast must not come back (or raise an alert) later.
            if placeChanged, placeID != currentPlaceID { clearForecast() }
        } else if placeChanged {
            refresh(reason: "place changed", trigger: .forced)
        } else if resumes {
            refreshIfDue(reason: "resumed")
        } else if minutesChanged {
            scheduleNext()
        }
    }

    // MARK: - Refresh

    func refresh(reason: String, trigger: Trigger) {
        guard !isPaused else {
            ClaudeIslandModel.logger.info("weather: paused, not fetching (\(reason, privacy: .public))")
            return
        }
        let now = Date()
        switch trigger {
        case .automatic:
            if isFetching { return }
            // Too soon: the timer is moved to when a request is allowed again.
            if let until = backoffUntil, now < until { return scheduleNext() }
            if let last = lastAttempt, now.timeIntervalSince(last) < WeatherSettings.minInterval { return scheduleNext() }
        case .user:
            if isFetching { return }
            if let last = lastAttempt, now.timeIntervalSince(last) < WeatherSettings.minInterval {
                ClaudeIslandModel.logger.info("weather: refresh skipped, last request \(Int(now.timeIntervalSince(last)), privacy: .public)s ago")
                return
            }
        case .forced:
            break
        }

        guard hasPlace else {
            // Nothing to ask for: stop the timer; the tab asks for a city.
            generation += 1
            isFetching = false
            timerTask?.cancel()
            if city == nil, !useLocation, placeID != nil { clearForecast() }
            ClaudeIslandModel.logger.info("weather: no place, nothing to fetch (\(reason, privacy: .public))")
            return
        }

        generation += 1
        let request = generation
        lastAttempt = now
        isFetching = true
        let started = Date()
        Task { @MainActor [weak self] in
            guard let self else { return }
            let target = await self.resolvePlace()
            guard request == self.generation else { return }
            guard let target else {
                // Location is not available and there is no city.
                self.isFetching = false
                if self.hasPlace {
                    self.finish(.failure(.network(String(localized: "Location unavailable"))), place: nil,
                                source: .location, placeID: Self.locationPlaceID, reason: reason, started: started)
                } else {
                    ClaudeIslandModel.logger.info("weather: no place after locating (\(reason, privacy: .public))")
                    self.timerTask?.cancel()
                }
                return
            }
            let result = await self.fetch(target.place)
            guard request == self.generation else { return }
            self.finish(result, place: target.place, source: target.source, placeID: target.placeID,
                        reason: reason, started: started)
        }
    }

    /// The Mac's location when "Use current location" is on and it can be had,
    /// otherwise the city from Settings.
    private func resolvePlace() async -> (place: WeatherPlace, source: WeatherSource, placeID: String)? {
        if useLocation {
            switch await WeatherLocationProvider.shared.locate() {
            case let .success(location):
                var fix = location
                var name = lastLocationName
                if let last = lastLocation, last.distance(from: location) < Self.sameLocationDistance, name != nil {
                    fix = last
                } else {
                    let found = await WeatherLocationProvider.placeName(for: location)
                    name = found.name
                    lastLocation = location
                    lastLocationName = name
                    lastLocationCountry = found.countryCode
                }
                let shown = name ?? String(localized: "Current location")
                if useLocation { locationStatus = .located(shown) }
                ClaudeIslandModel.logger.info("weather: located \(shown, privacy: .public)")
                return (WeatherPlace(name: shown, latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude,
                                     countryCode: lastLocationCountry),
                        .location, Self.locationPlaceID)
            case let .failure(failure):
                // Replaced by a newer request, whose result will be used instead.
                if failure == .failed("superseded") { return nil }
                if useLocation {
                    switch failure {
                    case .notDetermined: locationStatus = .needsPermission
                    case .denied: locationStatus = .denied
                    case .servicesOff: locationStatus = .servicesOff
                    case .timeout, .failed: locationStatus = .failed
                    }
                }
                ClaudeIslandModel.logger.info("weather: location failed \(String(describing: failure), privacy: .public), city=\(self.city != nil, privacy: .public)")
            }
        }
        guard var city else { return nil }
        if city.countryCode == nil, let filled = await fillCountryCode(city) { city = filled }
        return (city, .manual, city.cacheID)
    }

    /// A city saved before weather alerts has no country code, so official
    /// alerts had to guess the service. Looked up once per run and saved;
    /// the cache ID does not change.
    private func fillCountryCode(_ city: WeatherPlace) async -> WeatherPlace? {
        guard !countryLookupTried.contains(city.cacheID) else { return nil }
        countryLookupTried.insert(city.cacheID)
        let found = await WeatherLocationProvider.placeName(for: CLLocation(latitude: city.latitude, longitude: city.longitude))
        guard let code = found.countryCode, !code.isEmpty, self.city == city else { return nil }
        var filled = city
        filled.countryCode = code
        // Set first: settingsDidChange then sees no change and does not refetch.
        self.city = filled
        WeatherSettings.setCity(filled)
        ClaudeIslandModel.logger.info("weather: saved city now has country \(code, privacy: .public)")
        return filled
    }

    private func fetch(_ place: WeatherPlace) async -> Result<WeatherForecast, WeatherClientError> {
        #if DEBUG
        if let fixture = debugFixture {
            do {
                return .success(try WeatherClient.parseForecast(Data(contentsOf: fixture)))
            } catch let error as WeatherClientError {
                return .failure(error)
            } catch {
                return .failure(.badData(error.localizedDescription))
            }
        }
        #endif
        return await WeatherClient.fetchForecast(latitude: place.latitude, longitude: place.longitude)
    }

    private func finish(_ result: Result<WeatherForecast, WeatherClientError>, place: WeatherPlace?,
                        source: WeatherSource, placeID: String, reason: String, started: Date) {
        isFetching = false
        let milliseconds = Int(Date().timeIntervalSince(started) * 1000)
        switch result {
        case let .success(forecast):
            guard let place else { break }
            let now = Date()
            self.forecast = forecast
            fetchedAt = now
            placeName = place.name
            self.source = source
            self.placeID = placeID
            lastError = nil
            backoff = 0
            backoffUntil = nil
            writeCache()
            WeatherAlertModel.shared.forecastDidUpdate(place: place, placeID: placeID)
            ClaudeIslandModel.logger.info("weather: fetched \(place.name, privacy: .public) source=\(source.rawValue, privacy: .public) in \(milliseconds, privacy: .public) ms (\(reason, privacy: .public))")
        case let .failure(error):
            let floor: TimeInterval = error == .rateLimited ? 5 * 60 : 60
            backoff = min(max(backoff * 2, floor), 30 * 60)
            backoffUntil = Date().addingTimeInterval(backoff)
            lastError = error.localizedDescription
            ClaudeIslandModel.logger.info("weather: failed \(error.localizedDescription, privacy: .public) in \(milliseconds, privacy: .public) ms (\(reason, privacy: .public)), retry in \(Int(self.backoff), privacy: .public)s")
        }
        scheduleNext()
    }

    /// One timer: next refresh at the end of the interval, or of the back-off.
    private func scheduleNext() {
        timerTask?.cancel()
        guard hasPlace, !isPaused else { return }
        let now = Date()
        var due = (fetchedAt ?? .distantPast).addingTimeInterval(Double(refreshMinutes * 60))
        if placeID != currentPlaceID { due = now }
        // After a failure, retry when the back-off ends (sooner than the interval).
        if lastError != nil, let until = backoffUntil { due = until }
        if let last = lastAttempt { due = max(due, last.addingTimeInterval(WeatherSettings.minInterval)) }
        let delay = max(due.timeIntervalSince(now), 1)
        ClaudeIslandModel.logger.info("weather: next refresh in \(Int(delay), privacy: .public)s (every \(self.refreshMinutes, privacy: .public) min)")
        timerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.refresh(reason: "timer", trigger: .automatic)
        }
    }

    private func clearForecast() {
        forecast = nil
        fetchedAt = nil
        placeName = nil
        placeID = nil
        lastError = nil
        writeCache()
    }

    // MARK: - Cache

    private struct CacheFile: Codable {
        var version: Int
        var fetchedAt: Date
        var placeName: String
        var placeID: String
        var source: WeatherSource
        var forecast: WeatherForecast
    }

    static let cacheURL: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("kxisland/weather/forecast-v1.json")

    private func loadCache() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: Self.cacheURL),
              let file = try? decoder.decode(CacheFile.self, from: data), file.version == 1 else {
            ClaudeIslandModel.logger.info("weather: no cache")
            return
        }
        forecast = file.forecast
        fetchedAt = file.fetchedAt
        placeName = file.placeName
        placeID = file.placeID
        source = file.source
        ClaudeIslandModel.logger.info("weather: cache \(file.placeName, privacy: .public) from \(Int(Date().timeIntervalSince(file.fetchedAt) / 60), privacy: .public) min ago, matches=\(file.placeID == self.currentPlaceID, privacy: .public)")
    }

    private func writeCache() {
        guard let forecast, let fetchedAt, let placeName, let placeID else {
            try? FileManager.default.removeItem(at: Self.cacheURL)
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let file = CacheFile(version: 1, fetchedAt: fetchedAt, placeName: placeName, placeID: placeID,
                             source: source, forecast: forecast)
        guard let data = try? encoder.encode(file) else { return }
        try? FileManager.default.createDirectory(at: Self.cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.cacheURL, options: .atomic)
    }

    // MARK: - Settings

    /// Opens Settings on the Weather pane (the tab's "Open Settings" button).
    static func openSettings() {
        SettingsWindowController.shared.showWindow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NotificationCenter.default.post(name: Notification.Name("kxisland.selectSettingsTab"), object: "Weather")
        }
    }

    #if DEBUG
    /// `weather:age:<minutes>`: pretend the data was fetched that long ago.
    func debugSetAge(minutes: Int) {
        guard fetchedAt != nil else { return }
        fetchedAt = Date().addingTimeInterval(-Double(minutes * 60))
        writeCache()
        scheduleNext()
    }

    func debugDump() {
        let now = Date()
        let age = fetchedAt.map { "\(Int(now.timeIntervalSince($0)))s" } ?? "none"
        let current = forecast.map { "\($0.current.temperature)°C code=\($0.current.code) day=\($0.current.isDay) feels=\($0.current.apparentTemperature ?? .nan) wind=\($0.current.windSpeed ?? .nan) hum=\($0.current.humidity ?? .nan) at=\($0.current.time)" } ?? "none"
        ClaudeIslandModel.logger.notice("weather: dump place=\(self.placeName ?? "none", privacy: .public) source=\(self.source.rawValue, privacy: .public) city=\(self.city?.fullName ?? "none", privacy: .public) useLocation=\(self.useLocation, privacy: .public) age=\(age, privacy: .public) fetching=\(self.isFetching, privacy: .public) error=\(self.lastError ?? "none", privacy: .public) backoff=\(Int(self.backoff), privacy: .public)s every=\(self.refreshMinutes, privacy: .public)min tz=\(self.forecast?.timeZoneID ?? "-", privacy: .public)")
        ClaudeIslandModel.logger.notice("weather: dump current \(current, privacy: .public)")
        ClaudeIslandModel.logger.notice("weather: dump location status=\(String(describing: self.locationStatus), privacy: .public) auth=\(WeatherLocationProvider.shared.authorization.rawValue, privacy: .public) services=\(WeatherLocationProvider.shared.servicesEnabled, privacy: .public) hasPlace=\(self.hasPlace, privacy: .public) paused=\(self.isPaused, privacy: .public)")
        if let forecast {
            let formatter = DateFormatter()
            formatter.timeZone = forecast.timeZone
            formatter.dateFormat = "MM-dd HH:mm"
            for hour in forecast.hours(from: now, count: 8) {
                ClaudeIslandModel.logger.notice("weather: dump hour \(formatter.string(from: hour.time), privacy: .public) \(hour.temperature, privacy: .public)° code=\(hour.code, privacy: .public) rain=\(hour.precipitationProbability ?? -1, privacy: .public)% day=\(hour.isDay, privacy: .public)")
            }
            for day in forecast.days(from: now, count: 5) {
                ClaudeIslandModel.logger.notice("weather: dump day \(formatter.string(from: day.date), privacy: .public) \(day.low, privacy: .public)..\(day.high, privacy: .public)° code=\(day.code, privacy: .public) rain=\(day.precipitationProbability ?? -1, privacy: .public)%")
            }
        }
    }
    #endif
}
