//
//  WeatherAlertViews.swift
//  boringNotch
//
//  kxisland: weather alert views. The line under the camera (same row and
//  size as the device line), the weather tab's badge with its list, and the
//  "Alerts" sections of Settings > Weather.
//

import AppKit
import SwiftUI

// MARK: - Line under the camera

struct WeatherAlertBanner: View {
    let item: WeatherAlertItem
    @State private var bounce = 0
    @State private var glow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: item.symbol)
                .font(.system(size: 11, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .symbolEffect(.bounce, value: bounce)
            // Worded when shown (it may have waited: "Rain from" becomes "Raining until").
            Text(item.text(now: Date()))
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .foregroundStyle(item.tint)
        .shadow(color: item.tint.opacity(glow ? 0.7 : 0), radius: glow ? 4 : 0)
        .padding(.horizontal, 6)
        // Ideal width 0: the row takes the width of the first row instead of widening the notch.
        .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
        .frame(height: 18)
        .padding(.bottom, 10)
        .accessibilityElement(children: .combine)
        .onAppear {
            guard !reduceMotion else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                bounce += 1
                if case .official = item.content {
                    withAnimation(.easeInOut(duration: 0.35).repeatCount(3, autoreverses: true)) { glow = true }
                }
            }
        }
    }
}

// MARK: - Tab badge and list

/// One row of the tab's list, from plain values (previews use it directly).
struct WeatherAlertRow: Identifiable, Equatable {
    let id: String
    let symbol: String
    let tint: Color
    let title: String
    /// Region and time.
    let detail: String?
    let link: URL?

    @MainActor
    static func rows(events: [WeatherForecastEvent], official: [WeatherOfficialAlert], timeZone: TimeZone, now: Date) -> [WeatherAlertRow] {
        let chinese = AppLanguage.current == .chinese
        var rows: [WeatherAlertRow] = []
        for alert in official {
            var detail = alert.area
            if let end = alert.end {
                let until = String(localized: "until \(WeatherAlertText.when(end, now: now, timeZone))")
                detail = detail.isEmpty ? until : "\(detail) · \(until)"
            }
            rows.append(WeatherAlertRow(
                id: "o|\(alert.dedupKey)", symbol: "exclamationmark.triangle.fill",
                tint: WeatherAlertStyle.colour(alert.colour),
                title: WeatherAlertText.banner(alert, chinese: chinese),
                detail: detail.isEmpty ? nil : detail,
                link: WeatherAlertModel.shared.pageURL(alert)
            ))
        }
        for event in events {
            rows.append(WeatherAlertRow(
                id: WeatherAlertMarks.key(event), symbol: WeatherAlertStyle.symbol(event.kind),
                tint: WeatherAlertStyle.tint(event.kind),
                title: WeatherAlertText.banner(event, now: now, timeZone: timeZone),
                detail: nil, link: nil
            ))
        }
        return rows
    }
}

/// Triangle and count in the tab's top row; the list opens on click.
struct WeatherAlertBadge: View {
    let rows: [WeatherAlertRow]
    /// The list is open: the notch must stay open while the pointer is in it
    /// (the list is its own window, outside the notch's hover area).
    var onListShown: (Bool) -> Void = { _ in }
    @State private var showsList = false

    private var tint: Color {
        rows.first(where: { $0.symbol == "exclamationmark.triangle.fill" })?.tint ?? WeatherAlertStyle.yellow
    }

    var body: some View {
        Button {
            showsList.toggle()
        } label: {
            HStack(spacing: 2) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9, weight: .semibold))
                Text(verbatim: "\(rows.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 5)
            .frame(height: 14)
            .background(Capsule().fill(tint.opacity(0.15)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(Text("Weather alerts"))
        .accessibilityLabel(Text("Weather alerts: \(rows.count)"))
        .popover(isPresented: $showsList, arrowEdge: .bottom) {
            WeatherAlertList(rows: rows)
        }
        .onChange(of: showsList) { _, shown in onListShown(shown) }
        .onDisappear { if showsList { onListShown(false) } }
        #if DEBUG
        // `weather:alerts:list` opens the list (screenshots).
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("kxisland.debugWeatherAlertList"))) { _ in
            showsList = true
        }
        #endif
    }
}

struct WeatherAlertList: View {
    let rows: [WeatherAlertRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Weather alerts")
                .font(.headline)
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: row.symbol)
                        .foregroundStyle(row.tint)
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title)
                            .font(.system(size: 12, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        if let detail = row.detail {
                            Text(detail)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let link = row.link {
                            Link("View original", destination: link)
                                .font(.system(size: 11))
                        }
                    }
                }
            }
            Text("Forecast alerts are hourly model forecasts, a heads-up only.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
    }
}

// MARK: - Settings

/// The "Alerts" sections of Settings > Weather (above "Updates").
struct WeatherAlertSettingsSections: View {
    let hasPlace: Bool

    @AppStorage(WeatherAlertSettings.enabledKey) private var enabled = false
    @AppStorage(WeatherAlertSettings.rainKey) private var rain = true
    @AppStorage(WeatherAlertSettings.snowKey) private var snow = true
    @AppStorage(WeatherAlertSettings.thunderKey) private var thunder = true
    @AppStorage(WeatherAlertSettings.freezingKey) private var freezing = true
    @AppStorage(WeatherAlertSettings.windKey) private var wind = false
    @AppStorage(WeatherAlertSettings.temperatureKey) private var temperature = true
    @AppStorage(WeatherAlertSettings.officialKey) private var official = true
    @AppStorage(WeatherAlertSettings.officialSoundKey) private var officialSound = false
    @AppStorage(WeatherAlertSettings.leadHoursKey) private var leadHours = WeatherAlertRules.defaultLeadHours
    @AppStorage(WeatherAlertSettings.sensitivityKey) private var sensitivity = WeatherAlertSensitivity.moderate.rawValue
    @AppStorage(WeatherAlertSettings.quietHoursKey) private var quietHours = false
    @AppStorage(WeatherAlertSettings.quietStartKey) private var quietStart = WeatherAlertSettings.defaultQuietStart
    @AppStorage(WeatherAlertSettings.quietEndKey) private var quietEnd = WeatherAlertSettings.defaultQuietEnd

    var body: some View {
        Group {
            Section {
                Toggle("Weather alerts", isOn: $enabled)
                if enabled, !hasPlace {
                    Text("Pick a city above or turn on location first.")
                        .foregroundStyle(.secondary)
                }
                Group {
                    Toggle("weather.alert.rain", isOn: $rain)
                    Toggle("weather.alert.snow", isOn: $snow)
                    Toggle("Thunderstorms", isOn: $thunder)
                    Toggle("Freezing rain and ice", isOn: $freezing)
                    Toggle("Strong wind (gusts 60 km/h and up)", isOn: $wind)
                    Toggle("Extreme temperature (feels ≤ −25° or ≥ 35°)", isOn: $temperature)
                    Picker("Heads-up", selection: $leadHours) {
                        ForEach(WeatherAlertRules.leadChoices, id: \.self) { hours in
                            Text("\(hours) h before").tag(hours)
                        }
                    }
                    Picker("Rain and snow", selection: $sensitivity) {
                        Text("Moderate and heavier").tag(WeatherAlertSensitivity.moderate.rawValue)
                        Text("Light too").tag(WeatherAlertSensitivity.light.rawValue)
                    }
                }
                .disabled(!enabled)
            } header: {
                Text("Alerts")
            } footer: {
                Text("Off by default. A short line slides out under the camera before rain, snow, thunderstorms, freezing rain, strong wind or extreme temperatures. Extreme temperatures are looked at 24 hours ahead.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Official alerts", isOn: $official)
                Toggle("Sound for orange and red alerts", isOn: $officialSound)
                    .disabled(!official)
            } header: {
                Text("Official alerts")
            } footer: {
                Text("From Environment Canada and the US National Weather Service, for places in Canada and the US only. Each weather update asks them once more.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(!enabled)

            Section {
                Toggle("Quiet hours", isOn: $quietHours)
                if quietHours {
                    HStack {
                        DatePicker("From", selection: minutesBinding($quietStart), displayedComponents: .hourAndMinute)
                        DatePicker("To", selection: minutesBinding($quietEnd), displayedComponents: .hourAndMinute)
                    }
                }
                Button("Preview an alert") {
                    WeatherAlertModel.shared.showDemo(.rain)
                }
            } footer: {
                Text("Quiet hours hold lines until they end; anything still to come shows then. Forecasts are hourly model data, a heads-up only, and the Mac gives no alerts while asleep. Only coordinates rounded to about 1 km are sent.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(!enabled)
        }
    }

    /// Minutes after midnight as a time of day for the picker.
    private func minutesBinding(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: Date()) ?? Date()
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }
}

#Preview("Alert list") {
    WeatherAlertList(rows: [
        WeatherAlertRow(id: "1", symbol: "exclamationmark.triangle.fill", tint: WeatherAlertStyle.orange,
                        title: "Orange winter storm warning", detail: "Red Bay to L'Anse-au-Clair · until 13:00",
                        link: URL(string: "https://weather.gc.ca/index_e.html?alertTableFilterProv=NL")),
        WeatherAlertRow(id: "2", symbol: "cloud.rain.fill", tint: WeatherAlertStyle.rain,
                        title: "Rain from 15:00 · 70%", detail: nil, link: nil),
    ])
}
