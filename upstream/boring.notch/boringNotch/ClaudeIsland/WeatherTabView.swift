//
//  WeatherTabView.swift
//  boringNotch
//
//  kxisland: the open notch's fifth tab, a quiet weather instrument in the
//  Usage tab's style. Left: now (place, large temperature, conditions, feels
//  like, high / low, wind and humidity). Right: the next 8 hours over a faint
//  temperature trace, then 5 days with low-to-high range bars.
//  Colour is used only for temperature (range bars, trace) and likely rain.
//

import SwiftUI

struct WeatherTabView: View {
    @ObservedObject private var model = WeatherModel.shared
    @ObservedObject private var alerts = WeatherAlertModel.shared // kxisland: weather alerts

    @EnvironmentObject var vm: BoringViewModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            WeatherTabContent(
                forecast: model.forecast,
                fetchedAt: model.fetchedAt,
                placeName: model.placeName ?? model.city?.name,
                isLocation: model.source == .location,
                isCityFallback: model.useLocation && model.source == .manual,
                hasPlace: model.hasPlace,
                isFetching: model.isFetching,
                lastError: model.lastError,
                now: context.date,
                onRefresh: { WeatherModel.shared.refresh(reason: "refresh button", trigger: .user) },
                onOpenSettings: { WeatherModel.openSettings() },
                compact: WeatherTabContent.isCompact(headerHeight: max(24, vm.effectiveClosedNotchHeight)),
                alertRows: alerts.isEnabled
                    ? WeatherAlertRow.rows(events: alerts.events, official: alerts.officialAlerts,
                                           timeZone: model.forecast?.timeZone ?? .current, now: context.date)
                    : [],
                // Same flag as the battery menu: the notch stays open while the list is.
                onAlertListShown: { vm.isBatteryPopoverActive = $0 }
            )
        }
        .onAppear { WeatherModel.shared.setTabVisible(true) }
        .onDisappear { WeatherModel.shared.setTabVisible(false) }
    }
}

/// The tab from plain values (previews use it directly).
struct WeatherTabContent: View {
    let forecast: WeatherForecast?
    let fetchedAt: Date?
    let placeName: String?
    let isLocation: Bool
    /// Location is on but unavailable, so the city is shown.
    var isCityFallback = false
    let hasPlace: Bool
    let isFetching: Bool
    let lastError: String?
    let now: Date
    let onRefresh: () -> Void
    let onOpenSettings: () -> Void
    /// Drops the hourly rain row, for a tall top row (see `isCompact`).
    var compact = false
    /// Weather alerts that apply now: a badge in the top row (no extra height).
    var alertRows: [WeatherAlertRow] = []
    var onAlertListShown: (Bool) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Drives the column fade-in and the trace drawing when the tab appears.
    @State private var appeared = false

    static let hourCount = 8
    static let dayCount = 5

    /// The open notch is 190 pt for every screen, so the content gets what the
    /// top row (the closed notch height, 24-45 pt) leaves. Above this the
    /// content is taller than that and pushes the notch down (and its top row
    /// up), so the hourly rain row goes. Measured with the `notch:` debug
    /// command; see docs/archive/plans/adaptive-screen-plan.md.
    static let compactAboveHeaderHeight: CGFloat = 34
    static func isCompact(headerHeight: CGFloat) -> Bool { headerHeight > compactAboveHeaderHeight }

    private var age: TimeInterval? { fetchedAt.map { now.timeIntervalSince($0) } }

    private enum Phase {
        case noPlace
        case loading
        /// No forecast yet and the request failed.
        case failed
        case expired
        case ready(WeatherForecast, dimmed: Bool)
    }

    private var phase: Phase {
        guard hasPlace else { return .noPlace }
        guard let forecast, let age else {
            return lastError != nil && !isFetching ? .failed : .loading
        }
        if age > WeatherSettings.expireAfter || forecast.today(now) == nil
            || forecast.hours(from: now, count: 1).isEmpty {
            return .expired
        }
        return .ready(forecast, dimmed: age > WeatherSettings.dimAfter)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            nowColumn
                .frame(width: 170, alignment: .topLeading)
                .frame(maxHeight: .infinity, alignment: .top)
            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(width: 1)
                .padding(.vertical, 2)
            forecastColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .transition(.opacity)
        .onAppear {
            guard !appeared else { return }
            if reduceMotion {
                appeared = true
            } else {
                // Next runloop, so the hidden state is drawn first.
                DispatchQueue.main.async { appeared = true }
            }
        }
        .onDisappear { appeared = false }
    }

    // MARK: Now column

    @ViewBuilder
    private var nowColumn: some View {
        switch phase {
        case .noPlace:
            VStack(alignment: .leading, spacing: 8) {
                Spacer(minLength: 0)
                Text("Choose a city to show the weather")
                    .font(.system(size: 12))
                    .foregroundStyle(.gray)
                    .fixedSize(horizontal: false, vertical: true)
                WeatherTextButton(title: String(localized: "Open Settings"), symbol: "arrow.up.forward", action: onOpenSettings)
                Spacer(minLength: 0)
            }
        case .loading:
            VStack(alignment: .leading, spacing: 0) {
                placeRow
                WeatherPlaceholder(width: 64, height: 10)
                    .padding(.top, 26)
                WeatherPlaceholder(width: 52, height: 6)
                    .padding(.top, 22)
                WeatherPlaceholder(width: 130, height: 5)
                    .padding(.top, 14)
                WeatherPlaceholder(width: 96, height: 5)
                    .padding(.top, 12)
            }
        case .failed:
            VStack(alignment: .leading, spacing: 8) {
                placeRow
                Spacer(minLength: 0)
                Text("Couldn't get the weather")
                    .font(.system(size: 12))
                    .foregroundStyle(.gray)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(Text(lastError ?? ""))
                WeatherTextButton(title: String(localized: "Try again"), symbol: "arrow.clockwise", action: onRefresh)
                Spacer(minLength: 0)
            }
        case .expired:
            VStack(alignment: .leading, spacing: 8) {
                placeRow
                Spacer(minLength: 0)
                Text("Weather data is out of date")
                    .font(.system(size: 12))
                    .foregroundStyle(.gray)
                    .fixedSize(horizontal: false, vertical: true)
                WeatherTextButton(title: String(localized: "Refresh now"), symbol: "arrow.clockwise", action: onRefresh)
                Spacer(minLength: 0)
            }
        case let .ready(forecast, dimmed):
            nowDetails(forecast)
                // One layer, so the trace stays hidden behind the dimmed numbers.
                .compositingGroup()
                .opacity(dimmed ? 0.4 : 1)
                .animation(.easeInOut(duration: 0.5), value: dimmed)
        }
    }

    private var placeRow: some View {
        HStack(spacing: 3) {
            if isLocation {
                Image(systemName: "location.fill")
                    .font(.system(size: 8))
                    .accessibilityLabel(Text("Current location"))
            }
            Text(placeName ?? "")
                .font(.system(size: 10))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .foregroundStyle(.gray)
        .frame(height: 16, alignment: .leading)
    }

    private func nowDetails(_ forecast: WeatherForecast) -> some View {
        let current = forecast.current
        let today = forecast.today(now)
        return VStack(alignment: .leading, spacing: 0) {
            placeRow
            HStack(alignment: .lastTextBaseline, spacing: 10) {
                HStack(alignment: .top, spacing: 1) {
                    Text(WeatherFormat.number(current.temperature))
                        .font(.system(size: 46, weight: .thin).monospacedDigit())
                        .foregroundStyle(.white)
                        .contentTransition(.numericText(value: current.temperature))
                        .animation(.snappy, value: current.temperature)
                    Text(verbatim: "°")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(.white.opacity(0.35))
                        .padding(.top, 7)
                }
                Image(systemName: WeatherCode.symbol(current.code, isDay: current.isDay))
                    .font(.system(size: 26, weight: .light))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white)
            }
            .padding(.top, 1)
            Text(WeatherCode.text(current.code))
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.top, -2)
            Group {
                Text(feelsAndRange(current: current, today: today))
                    .padding(.top, 5)
                windAndHumidity(current)
                    .padding(.top, 4)
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.gray)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spokenNow(current: current, today: today)))
    }

    private func feelsAndRange(current: WeatherForecast.Current, today: WeatherForecast.Day?) -> String {
        var parts: [String] = []
        if let feels = current.apparentTemperature {
            parts.append(String(localized: "Feels like \(WeatherFormat.degrees(feels))"))
        }
        if let today {
            parts.append(String(localized: "High \(WeatherFormat.degrees(today.high))") + "  "
                + String(localized: "Low \(WeatherFormat.degrees(today.low))"))
        }
        return parts.joined(separator: " · ")
    }

    private func windAndHumidity(_ current: WeatherForecast.Current) -> some View {
        HStack(spacing: 10) {
            if let wind = current.windSpeed {
                HStack(spacing: 3) {
                    Image(systemName: "wind").font(.system(size: 9))
                    Text(WeatherFormat.number(wind)) + Text(verbatim: " km/h").foregroundColor(.white.opacity(0.35))
                }
            }
            if let humidity = current.humidity {
                HStack(spacing: 3) {
                    Image(systemName: "humidity").font(.system(size: 9))
                    Text(WeatherFormat.number(humidity)) + Text(verbatim: "%").foregroundColor(.white.opacity(0.35))
                }
            }
        }
    }

    private func spokenNow(current: WeatherForecast.Current, today: WeatherForecast.Day?) -> String {
        let place = placeName ?? ""
        var text = "\(place) \(WeatherFormat.degrees(current.temperature)), \(WeatherCode.text(current.code)). "
        text += feelsAndRange(current: current, today: today)
        return text
    }

    // MARK: Forecast column

    @ViewBuilder
    private var forecastColumn: some View {
        switch phase {
        case .noPlace:
            Color.clear
        case .loading:
            VStack(spacing: 0) {
                headerRow
                WeatherHourlyStrip.placeholder(count: Self.hourCount, showsRain: !compact)
                    .padding(.top, 2)
                divider
                WeatherDailyStrip.placeholder(count: Self.dayCount)
            }
        case .expired, .failed:
            VStack(spacing: 0) {
                headerRow
                Spacer(minLength: 0)
            }
        case let .ready(forecast, dimmed):
            VStack(spacing: 0) {
                headerRow
                Group {
                    WeatherHourlyStrip(
                        hours: Self.hoursStartingNow(forecast, now: now),
                        timeZone: forecast.timeZone,
                        appeared: appeared,
                        reduceMotion: reduceMotion,
                        showsRain: !compact
                    )
                    .padding(.top, 2)
                    divider
                    WeatherDailyStrip(
                        days: forecast.days(from: now, count: Self.dayCount),
                        timeZone: forecast.timeZone,
                        appeared: appeared,
                        reduceMotion: reduceMotion
                    )
                }
                // One layer, so the trace stays hidden behind the dimmed numbers.
                .compositingGroup()
                .opacity(dimmed ? 0.4 : 1)
                .animation(.easeInOut(duration: 0.5), value: dimmed)
            }
        }
    }

    /// The first ("Now") column shows the current conditions, so it agrees
    /// with the large temperature (Open-Meteo's current data is 15-minute,
    /// its hourly data is on the hour).
    static func hoursStartingNow(_ forecast: WeatherForecast, now: Date) -> [WeatherForecast.Hour] {
        var hours = forecast.hours(from: now, count: hourCount)
        if !hours.isEmpty {
            hours[0].temperature = forecast.current.temperature
            hours[0].code = forecast.current.code
            hours[0].isDay = forecast.current.isDay
        }
        return hours
    }

    private var isReady: Bool {
        if case .ready = phase { return true }
        return false
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.12))
            .frame(height: 1)
            .padding(.vertical, 3)
    }

    /// "Next 8 hours" on the left; "Open-Meteo · 3 min ago" and refresh on the right.
    private var headerRow: some View {
        HStack(spacing: 4) {
            Text("Next 8 hours")
                .font(.system(size: 10))
                .foregroundStyle(.gray)
                .lineLimit(1)
                .opacity(isReady ? 1 : 0)
            if !alertRows.isEmpty {
                WeatherAlertBadge(rows: alertRows, onListShown: onAlertListShown)
                    .layoutPriority(1)
            }
            Spacer(minLength: 6)
            sourceLine
        }
        .frame(height: 16)
    }

    private var sourceLine: some View {
        HStack(spacing: 4) {
            HStack(spacing: 0) {
                // CC BY 4.0: a link to Open-Meteo next to its data.
                Link(destination: WeatherAttribution.homeURL) {
                    Text(verbatim: "Open-Meteo")
                }
                .help(Text("Weather data by Open-Meteo.com (CC BY 4.0)"))
                if let status = statusText {
                    Text(verbatim: " · \(status)")
                }
            }
            .font(.system(size: 10))
            .foregroundStyle(.gray)
            .lineLimit(1)
            .help(lastError.map { Text("Update failed: \($0)") } ?? Text("Weather data by Open-Meteo.com (CC BY 4.0)"))
            WeatherRefreshButton(isFetching: isFetching, reduceMotion: reduceMotion, action: onRefresh)
        }
    }

    private var statusText: String? {
        guard let fetchedAt else {
            if isFetching { return String(localized: "Updating…") }
            return lastError == nil ? nil : String(localized: "Update failed")
        }
        var ago = ClaudeRelativeTime.text(fetchedAt, now: now)
        if isCityFallback { ago = String(localized: "Manual city") + " · " + ago }
        return lastError == nil ? ago : String(localized: "Update failed · \(ago)")
    }
}

// MARK: - Hourly

private struct WeatherHourlyStrip: View {
    let hours: [WeatherForecast.Hour]
    let timeZone: TimeZone
    let appeared: Bool
    let reduceMotion: Bool
    var showsRain = true

    // Fixed row heights, so the trace can find the temperature row.
    static let timeHeight: CGFloat = 13
    static let iconHeight: CGFloat = 18
    static let temperatureHeight: CGFloat = 15
    static let rainHeight: CGFloat = 12
    static let spacing: CGFloat = 3
    static var temperatureCentre: CGFloat { timeHeight + spacing + iconHeight + spacing + temperatureHeight / 2 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(hours.enumerated()), id: \.offset) { index, hour in
                column(hour, isFirst: index == 0)
                    .frame(maxWidth: .infinity)
                    .opacity(appeared ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.25).delay(0.03 * Double(index)), value: appeared)
            }
        }
        .background(alignment: .topLeading) {
            WeatherTrace(temperatures: hours.map(\.temperature), centreY: Self.temperatureCentre, amplitude: 4)
                .trim(from: 0, to: appeared ? 1 : 0)
                .stroke(traceGradient, style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
                .opacity(0.35)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.6), value: appeared)
                .animation(.spring(response: 0.6, dampingFraction: 0.85), value: hours.map(\.temperature))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spoken))
    }

    private func column(_ hour: WeatherForecast.Hour, isFirst: Bool) -> some View {
        VStack(spacing: Self.spacing) {
            Text(isFirst ? String(localized: "Now") : WeatherFormat.hour(hour.time, timeZone))
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.gray)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(height: Self.timeHeight)
            Image(systemName: WeatherCode.symbol(hour.code, isDay: hour.isDay))
                .font(.system(size: 16, weight: .light))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white)
                .frame(height: Self.iconHeight)
            Text(WeatherFormat.degrees(hour.temperature))
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.white)
                .contentTransition(.numericText(value: hour.temperature))
                .animation(.snappy, value: hour.temperature)
                // The trace passes behind the number, not through it.
                .padding(.horizontal, 3)
                .background(Color.black)
                .frame(height: Self.temperatureHeight)
            if showsRain {
                Text(WeatherFormat.rain(hour.precipitationProbability) ?? "")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(WeatherPalette.rainColour(hour.precipitationProbability))
                    .frame(height: Self.rainHeight)
            }
        }
    }

    private var traceGradient: LinearGradient {
        let temperatures = hours.map(\.temperature)
        guard temperatures.count > 1 else {
            return LinearGradient(colors: [WeatherPalette.colour(temperatures.first ?? 0)], startPoint: .leading, endPoint: .trailing)
        }
        // Stops at each column's centre.
        let stops = temperatures.enumerated().map { index, value in
            Gradient.Stop(color: WeatherPalette.colour(value),
                          location: (Double(index) + 0.5) / Double(temperatures.count))
        }
        return LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
    }

    private var spoken: String {
        hours.enumerated().map { index, hour in
            let time = index == 0 ? String(localized: "Now") : WeatherFormat.hour(hour.time, timeZone)
            var text = "\(time) \(WeatherFormat.degrees(hour.temperature)) \(WeatherCode.text(hour.code))"
            if let rain = WeatherFormat.rain(hour.precipitationProbability) { text += " \(rain)" }
            return text
        }.joined(separator: ", ")
    }

    /// Thin bars where the numbers will be.
    static func placeholder(count: Int, showsRain: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { _ in
                VStack(spacing: spacing) {
                    WeatherPlaceholder(width: 18, height: 4).frame(height: timeHeight)
                    WeatherPlaceholder(width: 14, height: 4).frame(height: iconHeight)
                    WeatherPlaceholder(width: 20, height: 5).frame(height: temperatureHeight)
                    if showsRain { Color.clear.frame(height: rainHeight) }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

/// The 8-hour temperature line, through each column's centre.
private struct WeatherTrace: Shape {
    var temperatures: [Double]
    let centreY: CGFloat
    let amplitude: CGFloat

    var animatableData: AnimatableVector {
        get { AnimatableVector(values: temperatures) }
        set { temperatures = newValue.values }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard temperatures.count > 1 else { return path }
        let low = temperatures.min() ?? 0
        let high = temperatures.max() ?? 0
        let mid = (low + high) / 2
        // Under a degree of change stays nearly flat instead of filling the band.
        let half = max((high - low) / 2, 1)
        let step = rect.width / CGFloat(temperatures.count)
        for (index, value) in temperatures.enumerated() {
            let point = CGPoint(x: step * (CGFloat(index) + 0.5),
                                y: centreY - CGFloat((value - mid) / half) * amplitude)
            index == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        return path
    }
}

/// A list of doubles SwiftUI can interpolate (fixed length).
private struct AnimatableVector: VectorArithmetic {
    var values: [Double]

    static var zero: Self { Self(values: []) }

    static func + (lhs: Self, rhs: Self) -> Self { combine(lhs, rhs, +) }
    static func - (lhs: Self, rhs: Self) -> Self { combine(lhs, rhs, -) }

    private static func combine(_ lhs: Self, _ rhs: Self, _ op: (Double, Double) -> Double) -> Self {
        let count = max(lhs.values.count, rhs.values.count)
        return Self(values: (0..<count).map { op(lhs.values[safe: $0] ?? 0, rhs.values[safe: $0] ?? 0) })
    }

    mutating func scale(by rhs: Double) { values = values.map { $0 * rhs } }

    var magnitudeSquared: Double { values.reduce(0) { $0 + $1 * $1 } }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

// MARK: - Daily

private struct WeatherDailyStrip: View {
    let days: [WeatherForecast.Day]
    let timeZone: TimeZone
    let appeared: Bool
    let reduceMotion: Bool

    var body: some View {
        let low = days.map(\.low).min() ?? 0
        let high = days.map(\.high).max() ?? 0
        HStack(spacing: 14) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(index == 0 ? WeatherFormat.todayText : WeatherFormat.weekday(day.date, timeZone))
                            .font(.system(size: 10))
                            .foregroundStyle(.gray)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Image(systemName: WeatherCode.symbol(day.code, isDay: true))
                            .font(.system(size: 14, weight: .light))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.white)
                        Spacer(minLength: 0)
                    }
                    .frame(height: 16)
                    // Low and high over a bar the cell's width (between the two
                    // numbers there is no room once they are negative).
                    HStack(spacing: 2) {
                        temperature(day.low)
                        Spacer(minLength: 0)
                        temperature(day.high)
                    }
                    .frame(height: 15)
                    WeatherRangeBar(low: day.low, high: day.high, rangeLow: low, rangeHigh: high)
                        .frame(height: 3)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(appeared ? 1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25).delay(0.03 * Double(index + WeatherTabContent.hourCount)), value: appeared)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(spoken(day, isToday: index == 0)))
            }
        }
    }

    private func temperature(_ value: Double) -> some View {
        Text(WeatherFormat.degrees(value))
            .font(.system(size: 12, weight: .medium).monospacedDigit())
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
            .contentTransition(.numericText(value: value))
            .animation(.snappy, value: value)
    }

    private func spoken(_ day: WeatherForecast.Day, isToday: Bool) -> String {
        let name = isToday ? WeatherFormat.todayText : WeatherFormat.weekday(day.date, timeZone)
        return "\(name) \(WeatherCode.text(day.code)), "
            + String(localized: "Low \(WeatherFormat.degrees(day.low))") + ", "
            + String(localized: "High \(WeatherFormat.degrees(day.high))")
    }

    static func placeholder(count: Int) -> some View {
        HStack(spacing: 14) {
            ForEach(0..<count, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        WeatherPlaceholder(width: 18, height: 4)
                        WeatherPlaceholder(width: 12, height: 4)
                        Spacer(minLength: 0)
                    }
                    .frame(height: 16)
                    WeatherPlaceholder(width: nil, height: 5)
                        .frame(height: 15)
                    WeatherPlaceholder(width: nil, height: 3)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

/// Track over the 5-day span; the coloured part runs from the day's low to its high.
private struct WeatherRangeBar: View {
    let low: Double
    let high: Double
    let rangeLow: Double
    let rangeHigh: Double

    var body: some View {
        GeometryReader { geometry in
            let span = max(rangeHigh - rangeLow, 1)
            let start = geometry.size.width * CGFloat((low - rangeLow) / span)
            let end = geometry.size.width * CGFloat((high - rangeLow) / span)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(LinearGradient(colors: [WeatherPalette.colour(low), WeatherPalette.colour(high)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(end - start, 3))
                    .offset(x: start)
            }
            .animation(.spring(response: 0.6, dampingFraction: 0.85), value: [low, high, rangeLow, rangeHigh])
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Small pieces

private struct WeatherPlaceholder: View {
    let width: CGFloat?
    let height: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: min(height / 2, 2))
            .fill(Color.white.opacity(0.12))
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .accessibilityHidden(true)
    }
}

/// The arrow turns once for each request.
private struct WeatherRefreshButton: View {
    let isFetching: Bool
    let reduceMotion: Bool
    let action: () -> Void
    @State private var turns: Double = 0

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.gray)
                .rotationEffect(.degrees(turns * 360))
                .frame(width: 18, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Refresh now"))
        .onChange(of: isFetching) { _, fetching in
            guard fetching, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.8)) { turns += 1 }
        }
    }
}

/// A small text button for the empty states ("Open Settings", "Refresh now").
private struct WeatherTextButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(.white.opacity(hovering ? 1 : 0.75))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .overlay(Capsule().strokeBorder(Color.white.opacity(hovering ? 0.3 : 0.18), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

// MARK: - Formatting and colours

enum WeatherAttribution {
    static let homeURL = URL(string: "https://open-meteo.com/")!
    static let licenceURL = URL(string: "https://creativecommons.org/licenses/by/4.0/")!
}

enum WeatherFormat {
    /// Rounded, with a real minus sign ("−3"), never "-0".
    static func number(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        return rounded < 0 ? "\u{2212}\(-rounded)" : "\(rounded)"
    }

    static func degrees(_ value: Double) -> String { number(value) + "°" }

    /// Nil for no chance of rain (the cell stays empty).
    static func rain(_ probability: Int?) -> String? {
        guard let probability, probability > 0 else { return nil }
        return "\(probability)%"
    }

    /// 24-hour "23:00" at the place.
    static func hour(_ date: Date, _ timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    /// "Sat" / "周六" in the app's language, at the place.
    static func weekday(_ date: Date, _ timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: AppLanguage.current.rawValue)
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate("EEE")
        return formatter.string(from: date)
    }

    /// "Today" / "今天" ("Today" alone is already "今日" in the cost cells).
    static var todayText: String { String(localized: "weather.today", defaultValue: "Today") }
}

enum WeatherPalette {
    /// Muted temperature scale: frost blue-grey, fog, paper, sand, terracotta.
    private static let stops: [(Double, ClaudeQuotaRGB)] = [
        (-15, ClaudeQuotaRGB(hex: 0x9DB4C8)),
        (0, ClaudeQuotaRGB(hex: 0xC3CCD1)),
        (12, ClaudeQuotaRGB(hex: 0xD8D2C4)),
        (22, ClaudeQuotaRGB(hex: 0xD9B48A)),
        (32, ClaudeQuotaRGB(hex: 0xC98A6B)),
    ]

    static func rgb(_ celsius: Double) -> ClaudeQuotaRGB {
        guard let first = stops.first, let last = stops.last else { return ClaudeQuotaRGB(hex: 0xFFFFFF) }
        if celsius <= first.0 { return first.1 }
        if celsius >= last.0 { return last.1 }
        for (lower, upper) in zip(stops, stops.dropFirst()) where celsius <= upper.0 {
            return lower.1.mixed(with: upper.1, (celsius - lower.0) / (upper.0 - lower.0))
        }
        return last.1
    }

    static func colour(_ celsius: Double) -> Color { rgb(celsius).color }

    static let rain = ClaudeQuotaRGB(hex: 0x8AA9C2).color

    static func rainColour(_ probability: Int?) -> Color {
        (probability ?? 0) >= 30 ? rain : .gray
    }
}

// MARK: - Previews

#if DEBUG
enum WeatherPreviewData {
    static let now = Date()

    /// A forecast around `now` in the Mac's time zone.
    static func forecast(code: Int, isDay: Bool, base: Double, hourlyCodes: [Int]? = nil) -> WeatherForecast {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let hourStart = calendar.dateInterval(of: .hour, for: now)!.start
        let hours = (0..<24).map { index in
            WeatherForecast.Hour(
                time: hourStart.addingTimeInterval(Double(index) * 3600),
                temperature: base + 3 * sin(Double(index) / 3),
                code: hourlyCodes?[index % (hourlyCodes?.count ?? 1)] ?? code,
                precipitationProbability: [0, 0, 10, 35, 60, 40, 20, 5][index % 8],
                isDay: isDay
            )
        }
        let today = calendar.startOfDay(for: now)
        let days = (0..<6).map { index in
            WeatherForecast.Day(
                date: calendar.date(byAdding: .day, value: index, to: today)!,
                code: [code, 2, 61, 3, 0, 71][index],
                high: base + 4 + Double([0, 3, -2, 5, 1, -4][index]),
                low: base - 4 + Double([0, 1, -3, 2, -1, -6][index]),
                precipitationProbability: nil
            )
        }
        return WeatherForecast(
            timeZoneID: TimeZone.current.identifier,
            utcOffsetSeconds: TimeZone.current.secondsFromGMT(),
            current: .init(time: now, temperature: base, apparentTemperature: base - 3, code: code,
                           isDay: isDay, windSpeed: 14, humidity: 72, precipitation: 0),
            hours: hours,
            days: days
        )
    }

    static func content(_ forecast: WeatherForecast?, age: TimeInterval = 180, place: String? = "Toronto",
                        hasPlace: Bool = true, fetching: Bool = false, error: String? = nil) -> some View {
        WeatherTabContent(
            forecast: forecast, fetchedAt: forecast == nil ? nil : now.addingTimeInterval(-age),
            placeName: place, isLocation: false, hasPlace: hasPlace, isFetching: fetching,
            lastError: error, now: now, onRefresh: {}, onOpenSettings: {}
        )
        .frame(width: 616, height: 150)
        .padding(12)
        .background(.black)
    }
}

#Preview("Clear day") {
    WeatherPreviewData.content(WeatherPreviewData.forecast(code: 0, isDay: true, base: 24))
}

#Preview("Snowy night") {
    WeatherPreviewData.content(WeatherPreviewData.forecast(code: 73, isDay: false, base: -8))
}

#Preview("Stale (dimmed), update failed") {
    WeatherPreviewData.content(WeatherPreviewData.forecast(code: 3, isDay: true, base: 6), age: 3 * 3600, error: "HTTP 500")
}

#Preview("No city") {
    WeatherPreviewData.content(nil, place: nil, hasPlace: false)
}

#Preview("Loading") {
    WeatherPreviewData.content(nil, fetching: true)
}

#Preview("Long place name") {
    WeatherPreviewData.content(WeatherPreviewData.forecast(code: 2, isDay: true, base: 14), place: "Saint-Jean-sur-Richelieu")
}
#endif
