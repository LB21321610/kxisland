//
//  WeatherAlertModel.swift
//  boringNotch
//
//  kxisland: weather alerts. After every forecast the weather tab fetches (and
//  every 10 minutes on the cached one, no request), finds what starts soon
//  (WeatherAlertRules) and, in Canada and the US, asks the official services
//  (WeatherOfficialAlerts) with the same coordinates. Each new event slides a
//  short line out under the camera, the row the device and usage lines use;
//  the three wait for each other. Marks in UserDefaults keep anything from
//  showing twice (also across relaunches); a line's mark is written when it
//  shows, so one still waiting (quiet hours, notch open) when kxisland quits
//  or the alerts are turned off is queued again later.
//
//  Everything is off until the master switch in Settings > Weather is turned
//  on: no evaluation, no official requests. Logs never contain coordinates.
//

import AppKit
import Combine
import Foundation
import SwiftUI

enum WeatherAlertSettings {
    static let enabledKey = "kxisland.weatherAlerts.enabled"
    static let rainKey = "kxisland.weatherAlerts.rain"
    static let snowKey = "kxisland.weatherAlerts.snow"
    static let thunderKey = "kxisland.weatherAlerts.thunder"
    static let freezingKey = "kxisland.weatherAlerts.freezing"
    static let windKey = "kxisland.weatherAlerts.wind"
    static let temperatureKey = "kxisland.weatherAlerts.temperature"
    static let officialKey = "kxisland.weatherAlerts.official"
    static let officialSoundKey = "kxisland.weatherAlerts.officialSound"
    static let leadHoursKey = "kxisland.weatherAlerts.leadHours"
    static let sensitivityKey = "kxisland.weatherAlerts.sensitivity"
    static let quietHoursKey = "kxisland.weatherAlerts.quietHours"
    /// Minutes after midnight (Mac's time zone).
    static let quietStartKey = "kxisland.weatherAlerts.quietStart"
    static let quietEndKey = "kxisland.weatherAlerts.quietEnd"
    /// [String: Double], see `WeatherAlertMarks`.
    static let marksKey = "kxisland.weatherAlerts.marks"

    static let allKeys = [enabledKey, rainKey, snowKey, thunderKey, freezingKey, windKey, temperatureKey, officialKey,
                          officialSoundKey, leadHoursKey, sensitivityKey, quietHoursKey, quietStartKey, quietEndKey, marksKey]

    static let defaultQuietStart = 23 * 60
    static let defaultQuietEnd = 7 * 60

    static let bannerSeconds: TimeInterval = 3.5
    /// The cached forecast is checked again this often (no request).
    static let recheckInterval: TimeInterval = 10 * 60
    /// Official alerts from the last successful request are kept this long.
    static let officialKeep: TimeInterval = 2 * 3600
    static let requestTimeout: TimeInterval = 15
    static let soundName = "Glass"

    private static func bool(_ key: String, _ fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }

    static var isEnabled: Bool { bool(enabledKey, false) }
    static var isOfficialEnabled: Bool { bool(officialKey, true) }
    static var isOfficialSoundEnabled: Bool { bool(officialSoundKey, false) }
    static var isQuietHoursEnabled: Bool { bool(quietHoursKey, false) }

    static var quietStart: Int {
        (UserDefaults.standard.object(forKey: quietStartKey) as? Int).map { min(max($0, 0), 24 * 60 - 1) } ?? defaultQuietStart
    }

    static var quietEnd: Int {
        (UserDefaults.standard.object(forKey: quietEndKey) as? Int).map { min(max($0, 0), 24 * 60 - 1) } ?? defaultQuietEnd
    }

    static var leadHours: Int {
        let value = UserDefaults.standard.integer(forKey: leadHoursKey)
        return WeatherAlertRules.leadChoices.contains(value) ? value : WeatherAlertRules.defaultLeadHours
    }

    static var sensitivity: WeatherAlertSensitivity {
        UserDefaults.standard.string(forKey: sensitivityKey).flatMap(WeatherAlertSensitivity.init(rawValue:)) ?? .moderate
    }

    static var rules: WeatherAlertRuleSettings {
        WeatherAlertRuleSettings(
            rain: bool(rainKey, true), snow: bool(snowKey, true), thunder: bool(thunderKey, true),
            freezing: bool(freezingKey, true), wind: bool(windKey, false), temperature: bool(temperatureKey, true),
            leadHours: leadHours, sensitivity: sensitivity
        )
    }

    static func isQuiet(_ now: Date = Date()) -> Bool {
        isQuietHoursEnabled && WeatherAlertRules.isQuiet(now, start: quietStart, end: quietEnd)
    }
}

/// One line under the camera.
struct WeatherAlertItem: Identifiable, Equatable {
    enum Content: Equatable {
        case forecast(WeatherForecastEvent)
        case official(WeatherOfficialAlert)
    }

    let id = UUID()
    let content: Content
    let timeZone: TimeZone
    let createdAt: Date
    /// Demo line (debug, Settings preview): no mark.
    var isDemo = false

    func isOver(_ now: Date) -> Bool {
        switch content {
        case let .forecast(event): return event.hasEnded(now)
        case let .official(alert): return alert.isOver(now)
        }
    }

    var symbol: String { WeatherAlertStyle.symbol(content) }
    var tint: Color { WeatherAlertStyle.tint(content) }

    func text(now: Date) -> String {
        switch content {
        case let .forecast(event): return WeatherAlertText.banner(event, now: now, timeZone: timeZone)
        case let .official(alert): return WeatherAlertText.banner(alert, chinese: AppLanguage.current == .chinese)
        }
    }

    /// Plays the sound: an orange or red official alert, with the switch on.
    var wantsSound: Bool {
        guard case let .official(alert) = content else { return false }
        return alert.colour >= .orange && WeatherAlertSettings.isOfficialSoundEnabled
    }
}

@MainActor
final class WeatherAlertModel: ObservableObject {
    static let shared = WeatherAlertModel()

    /// The line being shown.
    @Published private(set) var current: WeatherAlertItem?
    /// What applies now (for the tab), whether shown already or not.
    @Published private(set) var events: [WeatherForecastEvent] = []
    @Published private(set) var officialAlerts: [WeatherOfficialAlert] = []
    @Published private(set) var isEnabled = WeatherAlertSettings.isEnabled

    private var queue: [WeatherAlertItem] = []
    private var hideTask: Task<Void, Never>?
    private var recheckTask: Task<Void, Never>?
    private var retryScheduled = false
    private var cancellables: Set<AnyCancellable> = []
    private var isStarted = false
    private var sound: NSSound?
    private var settingsSnapshot = ""

    /// The place of the last forecast (memory only; coordinates never logged).
    private var place: WeatherPlace?
    private var placeID: String?
    /// Official alerts belong to this place ID.
    private var officialPlaceID: String?
    private var officialFetchedAt: Date?
    private var officialBackoff: TimeInterval = 0
    private var officialBackoffUntil: Date?
    private var officialFetching = false
    #if DEBUG
    /// `weather:alerts:official:<file>`: read this JSON (EC or NWS) instead of the services.
    var debugOfficialFixture: URL?
    #endif

    private init() {}

    func start() {
        guard !isStarted else { return }
        isStarted = true
        settingsSnapshot = Self.settingsText()
        let coordinator = BoringViewCoordinator.shared
        coordinator.$sneakPeek
            .combineLatest(coordinator.$expandingView, DeviceBatteryModel.shared.$banner, ClaudeQuotaAlertModel.shared.$current)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _, _ in self?.pump() }
            .store(in: &cancellables)
        // The banner row is not drawn during the first-launch animation.
        coordinator.$helloAnimationRunning
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.pump() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.settingsDidChange() }
            .store(in: &cancellables)
        if isEnabled {
            ClaudeIslandModel.logger.info("weather alerts: on")
            // The cached forecast may not be refreshed for a while: ask the official services now.
            evaluate(reason: "launch", fetchOfficial: true)
            scheduleRecheck()
        } else {
            ClaudeIslandModel.logger.info("weather alerts: off")
        }
    }

    private static func settingsText() -> String {
        let defaults = UserDefaults.standard
        return WeatherAlertSettings.allKeys.filter { $0 != WeatherAlertSettings.marksKey }
            .map { "\($0)=\(defaults.object(forKey: $0).map { "\($0)" } ?? "-")" }.joined(separator: ";")
    }

    private func settingsDidChange() {
        let text = Self.settingsText()
        guard text != settingsSnapshot else { return }
        settingsSnapshot = text
        let enabled = WeatherAlertSettings.isEnabled
        if enabled != isEnabled { isEnabled = enabled }
        guard enabled else {
            // Off: nothing waits, nothing is asked.
            queue.removeAll()
            recheckTask?.cancel()
            recheckTask = nil
            events = []
            officialAlerts = []
            officialFetchedAt = nil
            officialPlaceID = nil
            ClaudeIslandModel.logger.info("weather alerts: off")
            return
        }
        if !WeatherAlertSettings.isOfficialEnabled { officialAlerts = [] }
        ClaudeIslandModel.logger.info("weather alerts: settings changed")
        evaluate(reason: "settings", fetchOfficial: officialFetchedAt == nil)
        scheduleRecheck()
    }

    // MARK: - Inputs

    /// The weather tab fetched a forecast for `place` (WeatherModel.finish).
    func forecastDidUpdate(place: WeatherPlace, placeID: String) {
        if placeID != self.placeID {
            officialAlerts = []
            officialFetchedAt = nil
            officialPlaceID = nil
            officialBackoff = 0
            officialBackoffUntil = nil
        }
        self.place = place
        self.placeID = placeID
        guard isEnabled else { return }
        evaluate(reason: "forecast", fetchOfficial: true)
    }

    /// The place to ask the official services about: the last forecast's, or
    /// the saved city when the cached forecast is for it (after a relaunch).
    private var currentPlace: (place: WeatherPlace, id: String)? {
        let weather = WeatherModel.shared
        if let place, let placeID, placeID == weather.placeID { return (place, placeID) }
        if let city = weather.city, weather.placeID == city.cacheID { return (city, city.cacheID) }
        return nil
    }

    private func scheduleRecheck() {
        recheckTask?.cancel()
        guard isEnabled else { return }
        recheckTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(WeatherAlertSettings.recheckInterval))
                guard !Task.isCancelled else { return }
                self?.evaluate(reason: "recheck")
            }
        }
    }

    // MARK: - Evaluation

    func evaluate(reason: String, fetchOfficial: Bool = false, now: Date = Date()) {
        guard isEnabled else { return }
        let weather = WeatherModel.shared
        let settings = WeatherAlertSettings.rules
        if let forecast = weather.forecast, let fetchedAt = weather.fetchedAt, let id = weather.placeID, weather.hasPlace {
            events = WeatherAlertRules.events(hours: forecast.hours, fetchedAt: fetchedAt, now: now, placeID: id, settings: settings)
        } else {
            events = []
        }
        if let officialFetchedAt, now.timeIntervalSince(officialFetchedAt) > WeatherAlertSettings.officialKeep {
            officialAlerts = []
            self.officialFetchedAt = nil
        }
        officialAlerts.removeAll { $0.isOver(now) }
        if !WeatherAlertSettings.isOfficialEnabled || officialPlaceID != currentPlace?.id { officialAlerts = [] }

        enqueueNew(now: now)
        ClaudeIslandModel.logger.info("weather alerts: checked (\(reason, privacy: .public)) events=\(self.events.map(\.kind.rawValue).joined(separator: ","), privacy: .public) official=\(self.officialAlerts.count, privacy: .public)")

        if fetchOfficial, WeatherAlertSettings.isOfficialEnabled { fetchOfficialAlerts(now: now) }
    }

    /// Queues what was not shown yet and is not already waiting (official
    /// first). The mark is written when the line shows (`recordShown`).
    private func enqueueNew(now: Date) {
        let defaults = UserDefaults.standard
        let stored = defaults.dictionary(forKey: WeatherAlertSettings.marksKey) as? [String: Double] ?? [:]
        var marks = WeatherAlertMarks(stored)
        marks.refresh(officialAlerts, at: now)
        marks.prune(now)
        if marks.entries != stored { defaults.set(marks.entries, forKey: WeatherAlertSettings.marksKey) }
        // Lines waiting or on screen count as marked here.
        for item in queue + [current].compactMap({ $0 }) where !item.isDemo {
            Self.mark(item, in: &marks, at: item.createdAt)
        }
        let zone = WeatherModel.shared.forecast?.timeZone ?? .current
        var added: [WeatherAlertItem] = []
        for alert in officialAlerts where marks.isNew(alert, at: now) {
            marks.mark(alert, at: now)
            added.append(WeatherAlertItem(content: .official(alert), timeZone: zone, createdAt: now))
        }
        for event in events where marks.isNew(event) {
            marks.mark(event, at: now)
            added.append(WeatherAlertItem(content: .forecast(event), timeZone: zone, createdAt: now))
        }
        guard !added.isEmpty else { return }
        for item in added {
            ClaudeIslandModel.logger.notice("weather alerts: queued \(item.text(now: now), privacy: .public)")
        }
        queue.append(contentsOf: added)
        pump()
    }

    private static func mark(_ item: WeatherAlertItem, in marks: inout WeatherAlertMarks, at time: Date) {
        switch item.content {
        case let .forecast(event): marks.mark(event, at: time)
        case let .official(alert): marks.mark(alert, at: time)
        }
    }

    /// The line is on screen now: it does not come again.
    private func recordShown(_ item: WeatherAlertItem, now: Date) {
        guard !item.isDemo else { return }
        let defaults = UserDefaults.standard
        var marks = WeatherAlertMarks(defaults.dictionary(forKey: WeatherAlertSettings.marksKey) as? [String: Double] ?? [:])
        Self.mark(item, in: &marks, at: now)
        defaults.set(marks.entries, forKey: WeatherAlertSettings.marksKey)
    }

    // MARK: - Official alerts

    private func fetchOfficialAlerts(now: Date) {
        guard !officialFetching, let (place, id) = currentPlace else { return }
        if let until = officialBackoffUntil, now < until {
            ClaudeIslandModel.logger.info("weather alerts: official skipped, back-off \(Int(until.timeIntervalSince(now)), privacy: .public)s")
            return
        }
        var sources = WeatherOfficialAlerts.sources(countryCode: place.countryCode, latitude: place.latitude, longitude: place.longitude)
        #if DEBUG
        if debugOfficialFixture != nil { sources = [.canada] }
        #endif
        guard !sources.isEmpty else {
            ClaudeIslandModel.logger.info("weather alerts: no official source for \(place.countryCode ?? "unknown", privacy: .public)")
            officialAlerts = []
            officialPlaceID = id
            return
        }
        officialFetching = true
        let started = Date()
        // Each source counts on its own: one failing (or, for a place with no
        // country code, NWS answering that the place is outside the US) no
        // longer throws away what the other found.
        let guessing = sources.count > 1
        Task { @MainActor [weak self] in
            var found: [WeatherOfficialAlert] = []
            var failures: [String] = []
            var answered = 0
            for source in sources {
                switch await Self.request(source, place: place, debugFile: self?.debugFile) {
                case let .success(alerts):
                    found += alerts
                    answered += 1
                case let .failure(error) where guessing && source == .us && error.status == 400:
                    // "Point outside the US": nothing to show from NWS.
                    ClaudeIslandModel.logger.info("weather alerts: official us says the place is outside the US")
                    answered += 1
                case let .failure(error):
                    failures.append("\(source.rawValue): \(error.reason)")
                }
            }
            guard let self else { return }
            self.officialFetching = false
            let milliseconds = Int(Date().timeIntervalSince(started) * 1000)
            guard self.isEnabled else { return }
            guard self.currentPlace?.id == id else {
                // The place changed meanwhile, and its own request was turned
                // away because this one was running: ask for it now.
                if WeatherAlertSettings.isOfficialEnabled, self.currentPlace != nil {
                    ClaudeIslandModel.logger.info("weather alerts: place changed during the official request, asking again")
                    self.fetchOfficialAlerts(now: Date())
                }
                return
            }
            if !failures.isEmpty {
                self.officialBackoff = min(max(self.officialBackoff * 2, 60), 30 * 60)
                self.officialBackoffUntil = Date().addingTimeInterval(self.officialBackoff)
                ClaudeIslandModel.logger.info("weather alerts: official failed \(failures.joined(separator: ", "), privacy: .public) in \(milliseconds, privacy: .public) ms, retry after \(Int(self.officialBackoff), privacy: .public)s")
                // Nothing answered: keep what was there.
                guard answered > 0 else { return }
            } else {
                self.officialBackoff = 0
                self.officialBackoffUntil = nil
            }
            self.officialFetchedAt = Date()
            self.officialPlaceID = id
            self.officialAlerts = WeatherOfficialAlerts.deduplicated(found)
            ClaudeIslandModel.logger.info("weather alerts: official \(sources.map(\.rawValue).joined(separator: "+"), privacy: .public) \(found.count, privacy: .public) alert(s) in \(milliseconds, privacy: .public) ms: \(found.map { "\($0.colour) \($0.name)" }.joined(separator: ", "), privacy: .public)")
            self.enqueueNew(now: Date())
        }
    }

    private var debugFile: URL? {
        #if DEBUG
        return debugOfficialFixture
        #else
        return nil
        #endif
    }

    private nonisolated static func request(_ source: WeatherOfficialAlert.Source, place: WeatherPlace,
                                            debugFile: URL?) async -> Result<[WeatherOfficialAlert], RequestFailure> {
        let now = Date()
        let data: Data
        if let debugFile {
            do { data = try Data(contentsOf: debugFile) } catch { return .failure(.init(error.localizedDescription)) }
        } else {
            var request = URLRequest(url: WeatherOfficialAlerts.requestURL(source, latitude: place.latitude, longitude: place.longitude))
            request.setValue(WeatherOfficialAlerts.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue(source == .us ? "application/geo+json" : "application/json", forHTTPHeaderField: "Accept")
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = WeatherAlertSettings.requestTimeout
            configuration.timeoutIntervalForResource = WeatherAlertSettings.requestTimeout
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.urlCache = nil
            let session = URLSession(configuration: configuration)
            defer { session.finishTasksAndInvalidate() }
            do {
                let (body, response) = try await session.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard code == 200 else { return .failure(.init("HTTP \(code)", status: code)) }
                data = body
            } catch {
                return .failure(.init(error.localizedDescription))
            }
        }
        do {
            if debugFile != nil {
                // A fixture may be either service's format.
                let canada = try WeatherOfficialAlerts.parseCanada(data, latitude: place.latitude, longitude: place.longitude, now: now)
                let us = try WeatherOfficialAlerts.parseUS(data, now: now)
                return .success(canada + us)
            }
            switch source {
            case .canada: return .success(try WeatherOfficialAlerts.parseCanada(data, latitude: place.latitude, longitude: place.longitude, now: now))
            case .us: return .success(try WeatherOfficialAlerts.parseUS(data, now: now))
            }
        } catch {
            return .failure(.init("unreadable"))
        }
    }

    struct RequestFailure: Error {
        let reason: String
        /// The HTTP status when the service answered with one other than 200.
        var status: Int?
        init(_ reason: String, status: Int? = nil) {
            self.reason = reason
            self.status = status
        }
    }

    /// The official page for an alert (the tab's "View original").
    func pageURL(_ alert: WeatherOfficialAlert) -> URL? {
        guard let place = currentPlace?.place else { return nil }
        return WeatherOfficialAlerts.pageURL(alert, latitude: place.latitude, longitude: place.longitude)
    }

    // MARK: - Showing

    /// A line is waiting and quiet hours do not hold it back: score lines let
    /// it go first.
    var hasWaitingLine: Bool { !queue.isEmpty && !WeatherAlertSettings.isQuiet() }

    /// Something else is using the row under the camera (HUD, song title,
    /// device or usage line), the notch is open or hidden, or quiet hours.
    private var blockReason: String? {
        let coordinator = BoringViewCoordinator.shared
        if coordinator.sneakPeek.show || (coordinator.expandingView.show && coordinator.expandingView.type == .battery) { return "hud" }
        if coordinator.helloAnimationRunning { return "hello" }
        // A waiting device line goes first: it is dropped after 10 s, a weather line never is.
        if DeviceBatteryModel.shared.banner != nil || DeviceBatteryModel.shared.hasWaitingBanner { return "device" }
        if ClaudeQuotaAlertModel.shared.current != nil || ClaudeQuotaAlertModel.shared.hasWaitingLine { return "quota" }
        if SportsAlertModel.shared.current != nil { return "sports" }
        if ClaudeCompletionLineModel.shared.current != nil { return "completion" }
        if let vm = ClaudeNotchRegistry.shared.selectedViewModel, vm.hideOnClosed || vm.notchState == .open { return "notch" }
        if WeatherAlertSettings.isQuiet() { return "quiet" }
        return nil
    }

    private func pump() {
        guard current == nil, !queue.isEmpty else { return }
        let now = Date()
        // Its event ended while it waited.
        queue.removeAll { $0.isOver(now) }
        guard !queue.isEmpty else { return }
        if let reason = blockReason {
            // Waits however long it takes; quiet hours are checked once a minute.
            guard !retryScheduled else { return }
            retryScheduled = true
            let delay: TimeInterval = reason == "quiet" ? 60 : 1
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.retryScheduled = false
                self?.pump()
            }
            return
        }
        let next = queue.removeFirst()
        current = next
        recordShown(next, now: now)
        ClaudeIslandModel.logger.notice("weather alerts: show \(next.text(now: now), privacy: .public)\(next.isDemo ? " (demo)" : "", privacy: .public)")
        if next.wantsSound { playSound() }
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(WeatherAlertSettings.bannerSeconds))
            guard !Task.isCancelled, let self else { return }
            self.current = nil
            try? await Task.sleep(for: .milliseconds(400))
            self.pump()
        }
    }

    private func playSound() {
        guard let sound = NSSound(named: NSSound.Name(WeatherAlertSettings.soundName)) else { return }
        self.sound?.stop()
        self.sound = sound
        sound.play()
        ClaudeIslandModel.logger.notice("weather alerts: sound")
    }

    // MARK: - Demo

    enum Demo: String, CaseIterable {
        case rain, snow, thunder, freezing, wind, cold, heat, ecYellow, ecOrange, nwsRed
    }

    static func demoItem(_ demo: Demo, now: Date = Date()) -> WeatherAlertItem {
        let zone = WeatherModel.shared.forecast?.timeZone ?? .current
        let start = Calendar.current.dateInterval(of: .hour, for: now.addingTimeInterval(3600))?.start ?? now.addingTimeInterval(3600)
        func event(_ kind: WeatherAlertKind, probability: Int? = nil, peak: Double? = nil) -> WeatherAlertItem {
            WeatherAlertItem(content: .forecast(WeatherForecastEvent(kind: kind, start: start, end: start.addingTimeInterval(3 * 3600),
                                                                      probability: probability, peak: peak, placeID: "demo")),
                             timeZone: zone, createdAt: now, isDemo: true)
        }
        func official(_ source: WeatherOfficialAlert.Source, _ colour: WeatherOfficialAlert.Colour, name: String, title: String) -> WeatherAlertItem {
            let alert = WeatherOfficialAlert(source: source, level: .warning, colour: colour, name: name, title: title,
                                             area: source == .canada ? "Halifax Metro and Halifax County West" : "Northeast Aroostook; Northern Penobscot",
                                             start: now, end: now.addingTimeInterval(6 * 3600), expires: now.addingTimeInterval(6 * 3600),
                                             text: nil, province: source == .canada ? "NS" : nil, dedupKey: "demo|\(name)")
            return WeatherAlertItem(content: .official(alert), timeZone: zone, createdAt: now, isDemo: true)
        }
        switch demo {
        case .rain: return event(.rain, probability: 70)
        case .snow: return event(.snow)
        case .thunder: return event(.thunder)
        case .freezing: return event(.freezing)
        case .wind: return event(.wind, peak: 75)
        case .cold: return event(.cold, peak: -31)
        case .heat: return event(.heat, peak: 38)
        case .ecYellow: return official(.canada, .yellow, name: "Wind", title: "wind warning")
        case .ecOrange: return official(.canada, .orange, name: "Winter storm", title: "winter storm warning")
        case .nwsRed: return official(.us, .red, name: "Blizzard Warning", title: "Blizzard Warning issued December 16")
        }
    }

    /// Shows a made-up line now (Settings preview, debug); no mark.
    func showDemo(_ demo: Demo) {
        queue.append(Self.demoItem(demo))
        pump()
    }

    #if DEBUG
    func debugClearMarks() {
        UserDefaults.standard.removeObject(forKey: WeatherAlertSettings.marksKey)
    }

    func debugDump() {
        let now = Date()
        let marks = (UserDefaults.standard.dictionary(forKey: WeatherAlertSettings.marksKey) as? [String: Double] ?? [:])
            .sorted { $0.key < $1.key }.map { "\($0.key)@\(Int(now.timeIntervalSince1970 - $0.value))s" }
        ClaudeIslandModel.logger.notice("weather alerts: dump enabled=\(self.isEnabled, privacy: .public) settings=\(Self.settingsText(), privacy: .public) quiet=\(WeatherAlertSettings.isQuiet(now), privacy: .public) block=\(self.blockReason ?? "none", privacy: .public)")
        for event in events {
            ClaudeIslandModel.logger.notice("weather alerts: dump event \(event.kind.rawValue, privacy: .public) \(WeatherAlertText.banner(event, now: now, timeZone: WeatherModel.shared.forecast?.timeZone ?? .current), privacy: .public) start=\(event.start, privacy: .public) end=\(event.end, privacy: .public) p=\(event.probability ?? -1, privacy: .public) peak=\(event.peak ?? .nan, privacy: .public)")
        }
        let age = officialFetchedAt.map { "\(Int(now.timeIntervalSince($0)))s" } ?? "never"
        ClaudeIslandModel.logger.notice("weather alerts: dump official count=\(self.officialAlerts.count, privacy: .public) fetched=\(age, privacy: .public) backoff=\(Int(self.officialBackoff), privacy: .public)s country=\(self.currentPlace?.place.countryCode ?? "-", privacy: .public) fixture=\(self.debugOfficialFixture?.lastPathComponent ?? "-", privacy: .public)")
        for alert in officialAlerts {
            ClaudeIslandModel.logger.notice("weather alerts: dump official \(alert.source.rawValue, privacy: .public) \(String(describing: alert.colour), privacy: .public) \(alert.level.rawValue, privacy: .public) \(alert.name, privacy: .public) | \(alert.area, privacy: .public) | \(alert.dedupKey, privacy: .public)")
        }
        ClaudeIslandModel.logger.notice("weather alerts: dump current=\(self.current.map { $0.text(now: now) } ?? "-", privacy: .public) queue=\(self.queue.map { $0.text(now: now) }.joined(separator: " | "), privacy: .public) marks=[\(marks.joined(separator: " "), privacy: .public)]")
    }
    #endif
}

// MARK: - Style

enum WeatherAlertStyle {
    static let yellow = Color(.sRGB, red: 1, green: 0.84, blue: 0.04, opacity: 1)
    static let orange = Color(.sRGB, red: 1, green: 0.58, blue: 0.0, opacity: 1)
    static let red = Color(.sRGB, red: 1, green: 0.27, blue: 0.23, opacity: 1)
    static let rain = Color(.sRGB, red: 0.39, green: 0.72, blue: 1, opacity: 1)
    static let snow = Color(.sRGB, red: 0.82, green: 0.9, blue: 1, opacity: 1)
    static let thunder = Color(.sRGB, red: 1, green: 0.84, blue: 0.04, opacity: 1)
    static let freezing = Color(.sRGB, red: 0.55, green: 0.85, blue: 1, opacity: 1)
    static let wind = Color(.sRGB, red: 0.75, green: 0.88, blue: 0.95, opacity: 1)
    static let cold = Color(.sRGB, red: 0.45, green: 0.65, blue: 1, opacity: 1)
    static let heat = Color(.sRGB, red: 1, green: 0.45, blue: 0.3, opacity: 1)

    static func colour(_ colour: WeatherOfficialAlert.Colour) -> Color {
        switch colour {
        case .yellow: return yellow
        case .orange: return orange
        case .red: return red
        }
    }

    static func symbol(_ kind: WeatherAlertKind) -> String {
        switch kind {
        case .rain: return "cloud.rain.fill"
        case .snow: return "cloud.snow.fill"
        case .thunder: return "cloud.bolt.fill"
        case .freezing: return "snowflake"
        case .wind: return "wind"
        case .cold: return "thermometer.snowflake"
        case .heat: return "thermometer.sun.fill"
        }
    }

    static func tint(_ kind: WeatherAlertKind) -> Color {
        switch kind {
        case .rain: return rain
        case .snow: return snow
        case .thunder: return thunder
        case .freezing: return freezing
        case .wind: return wind
        case .cold: return cold
        case .heat: return heat
        }
    }

    static func symbol(_ content: WeatherAlertItem.Content) -> String {
        switch content {
        case let .forecast(event): return symbol(event.kind)
        case .official: return "exclamationmark.triangle.fill"
        }
    }

    static func tint(_ content: WeatherAlertItem.Content) -> Color {
        switch content {
        case let .forecast(event): return tint(event.kind)
        case let .official(alert): return colour(alert.colour)
        }
    }
}
