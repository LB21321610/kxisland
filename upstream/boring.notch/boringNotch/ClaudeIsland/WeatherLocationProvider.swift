//
//  WeatherLocationProvider.swift
//  boringNotch
//
//  kxisland: one-shot CoreLocation fix (kilometre accuracy) and the place name
//  for it, for "Use current location" in the weather tab. Never tracks, and
//  never shows the permission dialog on its own: only the Settings toggle asks
//  (`requestAuthorization`). Coordinates stay in memory and are never logged.
//

import AppKit
import CoreLocation
import MapKit

@MainActor
final class WeatherLocationProvider: NSObject, ObservableObject {
    static let shared = WeatherLocationProvider()

    enum Failure: Error, Equatable {
        /// The user has not been asked yet.
        case notDetermined
        case denied
        case servicesOff
        case timeout
        case failed(String)
    }

    @Published private(set) var authorization: CLAuthorizationStatus
    /// System Settings > Privacy & Security > Location Services is on.
    @Published private(set) var servicesEnabled = true

    static let timeout: TimeInterval = 15

    private let manager = CLLocationManager()
    private var pending: CheckedContinuation<Result<CLLocation, Failure>, Never>?
    private var timeoutTask: Task<Void, Never>?

    private override init() {
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        Task { await refreshServicesEnabled() }
    }

    /// macOS answers the "when in use" request with either status depending
    /// on the version, so both count as allowed. The SDK marks
    /// `.authorizedWhenInUse` unavailable on macOS, so it is matched by its
    /// raw value (4).
    nonisolated static func allows(_ status: CLAuthorizationStatus) -> Bool {
        status == .authorizedAlways || status.rawValue == 4
    }

    var isAuthorized: Bool { Self.allows(authorization) }

    /// Shows the system dialog when the user has not been asked yet.
    /// Called only when the Settings toggle is turned on.
    func requestAuthorization() {
        guard authorization == .notDetermined else { return }
        ClaudeIslandModel.logger.info("weather: asking for location permission")
        manager.requestWhenInUseAuthorization()
    }

    /// `locationServicesEnabled` can block, so it is read off the main thread.
    func refreshServicesEnabled() async {
        let enabled = await Task.detached(priority: .utility) { CLLocationManager.locationServicesEnabled() }.value
        if enabled != servicesEnabled { servicesEnabled = enabled }
    }

    /// One fix, or a failure after 15 seconds. Fails at once without permission.
    func locate() async -> Result<CLLocation, Failure> {
        await refreshServicesEnabled()
        guard servicesEnabled else { return .failure(.servicesOff) }
        let status = manager.authorizationStatus
        if status == .notDetermined { return .failure(.notDetermined) }
        guard Self.allows(status) else { return .failure(.denied) }
        // One request at a time: a newer one replaces an older one.
        finish(.failure(.failed("superseded")))
        return await withCheckedContinuation { continuation in
            pending = continuation
            manager.requestLocation()
            timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(Self.timeout))
                guard !Task.isCancelled else { return }
                self?.finish(.failure(.timeout))
            }
        }
    }

    private func finish(_ result: Result<CLLocation, Failure>) {
        timeoutTask?.cancel()
        timeoutTask = nil
        guard let continuation = pending else { return }
        pending = nil
        continuation.resume(returning: result)
    }

    /// The city (or nearest named place) at `location`, in the app's language,
    /// and its ISO country code ("CA", "US"; picks the official alert source,
    /// kept in memory only). MapKit's request on macOS 26 (CLGeocoder is
    /// deprecated there), CLGeocoder before.
    static func placeName(for location: CLLocation) async -> (name: String?, countryCode: String?) {
        let locale = Locale(identifier: AppLanguage.current.rawValue)
        if #available(macOS 26, *) {
            guard let request = MKReverseGeocodingRequest(location: location) else { return (nil, nil) }
            request.preferredLocale = locale
            // The completion handler runs on the main actor; only the name leaves it.
            return await withCheckedContinuation { continuation in
                request.getMapItems { items, error in
                    if let error {
                        ClaudeIslandModel.logger.info("weather: place name failed \(error.localizedDescription, privacy: .public)")
                    }
                    let item = items?.first
                    continuation.resume(returning: (item?.addressRepresentations?.cityName ?? item?.name,
                                                    item?.addressRepresentations?.region?.identifier.uppercased()))
                    _ = request
                }
            }
        } else {
            do {
                let placemarks = try await CLGeocoder().reverseGeocodeLocation(location, preferredLocale: locale)
                let placemark = placemarks.first
                return (placemark?.locality ?? placemark?.subAdministrativeArea ?? placemark?.name,
                        placemark?.isoCountryCode?.uppercased())
            } catch {
                ClaudeIslandModel.logger.info("weather: place name failed \(error.localizedDescription, privacy: .public)")
                return (nil, nil)
            }
        }
    }

    static let privacySettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!
}

extension WeatherLocationProvider: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        MainActor.assumeIsolated {
            guard status != authorization else { return }
            authorization = status
            ClaudeIslandModel.logger.info("weather: location permission \(status.rawValue, privacy: .public)")
            WeatherModel.shared.locationAuthorizationDidChange()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        MainActor.assumeIsolated { finish(.success(location)) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let message = error.localizedDescription
        let denied = (error as? CLError)?.code == .denied
        MainActor.assumeIsolated { finish(.failure(denied ? .denied : .failed(message))) }
    }
}
