//
//  WeatherSettingsView.swift
//  boringNotch
//
//  kxisland: "Weather" pane in Settings: city search, alerts, update interval,
//  units and the Open-Meteo attribution.
//

import AppKit
import SwiftUI

struct WeatherSettingsView: View {
    @ObservedObject private var model = WeatherModel.shared
    @ObservedObject private var location = WeatherLocationProvider.shared
    @AppStorage(WeatherSettings.useLocationKey) private var useLocation = false
    @AppStorage(WeatherSettings.refreshMinutesKey) private var refreshMinutes = WeatherSettings.defaultRefreshMinutes

    @State private var query = ""
    @State private var results: [WeatherPlace] = []
    @State private var searchState: SearchState = .idle

    private enum SearchState: Equatable {
        case idle
        case searching
        case done
        case failed(String)
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("City") {
                    Text(model.city?.displayName ?? String(localized: "None"))
                        .foregroundStyle(model.city == nil ? .secondary : .primary)
                        .textSelection(.enabled)
                }
                TextField("Search for a city", text: $query, prompt: Text("Toronto, 多伦多, London…"))
                    .textFieldStyle(.roundedBorder)
                searchResults
            } header: {
                Text("City")
            }

            Section {
                Toggle("Use current location", isOn: $useLocation)
                    .onChange(of: useLocation) { _, on in
                        if on { location.requestAuthorization() }
                    }
                if useLocation {
                    LabeledContent("Location") {
                        HStack(spacing: 8) {
                            Text(locationText)
                                .foregroundStyle(model.locationStatus.isLocated ? .primary : .secondary)
                            locationButton
                        }
                    }
                }
            } header: {
                Text("Location")
            } footer: {
                Text("Off by default. When on, the Mac's location is looked up once per update (about 1 km accuracy, never tracked) and the city above is used whenever it is unavailable.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            WeatherAlertSettingsSections(hasPlace: model.hasPlace)

            Section {
                Picker("Update every", selection: $refreshMinutes) {
                    ForEach(WeatherSettings.refreshChoices, id: \.self) { minutes in
                        Text(Self.intervalTitle(minutes)).tag(minutes)
                    }
                }
                .pickerStyle(.segmented)
                LabeledContent("Last update") {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text(Self.lastUpdate(fetchedAt: model.fetchedAt, error: model.lastError, now: context.date))
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Units") {
                    Text(verbatim: "°C · km/h")
                        .foregroundStyle(.secondary)
                }
                Button("Refresh now") {
                    model.refresh(reason: "settings button", trigger: .user)
                }
                .disabled(!model.hasPlace)
            } header: {
                Text("Updates")
            }

            Section {
                LabeledContent("Weather data") {
                    Link("Weather data by Open-Meteo.com", destination: WeatherAttribution.homeURL)
                }
                LabeledContent("Licence") {
                    Link("CC BY 4.0", destination: WeatherAttribution.licenceURL)
                }
                LabeledContent("City search") {
                    Text("Open-Meteo geocoding, GeoNames data (CC BY 4.0)")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Data source")
            } footer: {
                Text("Free Open-Meteo service for non-commercial use, no account or key. Only the place's coordinates, rounded to about 1 km, are sent. Numbers are rounded for display.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Weather")
        .task(id: query) { await search(query) }
        #if DEBUG
        // `weather:search:<text>` types into the search field (screenshots).
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("kxisland.debugWeatherSearch"))) { note in
            query = note.object as? String ?? ""
        }
        #endif
    }

    private var locationText: String {
        switch model.locationStatus {
        case .off: return String(localized: "Off")
        case .locating: return String(localized: "Locating…")
        case let .located(name): return String(localized: "Located: \(name)")
        case .needsPermission: return String(localized: "Needs location permission")
        case .denied: return String(localized: "Location permission denied")
        case .servicesOff: return String(localized: "Location Services are off")
        case .failed:
            return model.city == nil
                ? String(localized: "Couldn't find the location")
                : String(localized: "Couldn't find the location, using the city")
        }
    }

    @ViewBuilder
    private var locationButton: some View {
        switch model.locationStatus {
        case .needsPermission:
            Button("Allow") { location.requestAuthorization() }
        case .denied, .servicesOff:
            Button("Open System Settings") { NSWorkspace.shared.open(WeatherLocationProvider.privacySettingsURL) }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var searchResults: some View {
        switch searchState {
        case .idle:
            EmptyView()
        case .searching:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Searching…").foregroundStyle(.secondary)
            }
        case .done where results.isEmpty:
            Text("No places found").foregroundStyle(.secondary)
        case .done:
            ForEach(results, id: \.self) { place in
                Button {
                    WeatherSettings.setCity(place)
                    query = ""
                } label: {
                    HStack {
                        Text(place.displayName)
                        Spacer()
                        if place.cacheID == model.city?.cacheID {
                            Image(systemName: "checkmark").foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        case let .failed(reason):
            Text("Search failed: \(reason)").foregroundStyle(.secondary)
        }
    }

    /// Waits 300 ms after the last keystroke (`.task(id:)` cancels the previous one).
    private func search(_ text: String) async {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.count >= 2 else {
            results = []
            searchState = .idle
            return
        }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        searchState = .searching
        let language = AppLanguage.current == .chinese ? "zh" : "en"
        let result = await WeatherClient.search(name, language: language)
        guard !Task.isCancelled else { return }
        switch result {
        case let .success(places):
            results = places
            searchState = .done
        case let .failure(error):
            results = []
            searchState = .failed(error.localizedDescription)
        }
    }

    static func intervalTitle(_ minutes: Int) -> String {
        minutes < 60 ? String(localized: "\(minutes) min") : String(localized: "\(minutes / 60) h")
    }

    static func lastUpdate(fetchedAt: Date?, error: String?, now: Date) -> String {
        guard let fetchedAt else {
            return error.map { String(localized: "Failed: \($0)") } ?? String(localized: "Not yet")
        }
        let ago = ClaudeRelativeTime.text(fetchedAt, now: now)
        guard let error else { return ago }
        return String(localized: "\(ago), last try failed: \(error)")
    }
}
