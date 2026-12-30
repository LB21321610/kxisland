//
//  SettingsStageScenes.swift
//  boringNotch
//
//  kxisland: what the Settings preview draws inside (and around) its notch.
//  Each scene reads only the settings it shows. Names, events and numbers are
//  examples, except the song, the forecast and the version.
//

import Defaults
import SwiftUI

// MARK: - Shared pieces

/// The closed notch: something left of the camera, something right of it.
struct StageClosedRow<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 0) {
            leading
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
    }
}

/// The line that slides out under the camera.
struct StageLine: View {
    let symbol: String
    let text: Text
    let tint: Color

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
            text
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .frame(height: 22)
    }
}

/// The open notch's top row: the tabs as they are arranged on the left, room
/// for the camera, icons on the right.
private struct StageHeader<Trailing: View>: View {
    @ObservedObject private var model = NotchTabsModel.shared
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 9) {
                ForEach(model.layout.visible) { tab in
                    Image(systemName: tab.symbol)
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(tab == .home ? 0.95 : 0.4))
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(SettingsMotion.select, value: model.layout.visible)
            Spacer(minLength: 0)
            HStack(spacing: 8) { trailing }
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.8))
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
    }
}

// MARK: - Opening the notch

struct StageTabs: View {
    @ObservedObject private var model = NotchTabsModel.shared

    var body: some View {
        HStack(spacing: 0) {
            ForEach(model.layout.visible) { tab in
                VStack(spacing: 7) {
                    Image(systemName: tab.symbol)
                        .font(.system(size: 18))
                        .frame(height: 22)
                    Text(LocalizedStringKey(tab.title))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                }
                .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(.white)
        .padding(.top, 42)
        .padding(.horizontal, 12)
    }
}

/// The pointer (or two fingers) on its way to the notch.
struct StagePointer: View {
    let swipes: Bool
    let isTouching: Bool
    let isOpen: Bool
    let zone: Bool
    let zoom: CGFloat

    var body: some View {
        ZStack(alignment: .top) {
            if zone {
                UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14)
                    .fill(.white.opacity(isOpen ? 0 : 0.28))
                    .frame(width: 246 * zoom, height: 50 * zoom)
                    .transition(.opacity)
            }
            if swipes {
                HStack(spacing: 5) {
                    ForEach(0..<2, id: \.self) { _ in
                        Circle().fill(.white.opacity(0.85)).frame(width: 11, height: 11)
                    }
                }
                .offset(y: isTouching ? 112 : 68)
                .opacity(isOpen ? 0 : 1)
            } else {
                Image(systemName: "cursorarrow")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
                    .offset(x: isOpen ? 60 : isTouching ? 50 : 170, y: isOpen ? 92 : isTouching ? 36 : 118)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Over the notch: the pointer is what touches it.
        .zIndex(1)
        .allowsHitTesting(false)
    }
}

// MARK: - Appearance

struct StageLook: View {
    @Default(.settingsIconInNotch) private var showsGear
    @Default(.showMirror) private var mirror
    @Default(.showBatteryIndicator) private var showsBattery
    @AppStorage(DeviceBatterySettings.showInHeaderKey) private var showsDevices = true
    @ObservedObject private var devices = DeviceBatteryModel.shared
    @Default(.mirrorShape) private var mirrorShape
    @Default(.useCustomAccentColor) private var custom
    @Default(.customAccentColorData) private var customData

    var body: some View {
        VStack(spacing: 6) {
            StageHeader {
                // As in the notch: only once a device was added.
                if showsDevices, let device = devices.headerDevices.first {
                    Image(systemName: DeviceBatteryStyle.symbol(for: device)).transition(.scale.combined(with: .opacity))
                }
                if mirror { Image(systemName: "web.camera") }
                if showsGear { Image(systemName: "gearshape.fill").transition(.scale.combined(with: .opacity)) }
                if showsBattery { Image(systemName: "battery.75percent").transition(.scale.combined(with: .opacity)) }
            }
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 9)
                    .fill(Color.effectiveAccent)
                    .frame(width: 62, height: 62)
                    .overlay(Image(systemName: "music.note").font(.system(size: 22)).foregroundStyle(.white))
                VStack(alignment: .leading, spacing: 7) {
                    Capsule().fill(.white.opacity(0.75)).frame(width: 96, height: 6)
                    Capsule().fill(.white.opacity(0.3)).frame(width: 64, height: 5)
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule().fill(Color.effectiveAccent).frame(width: 118)
                    }
                    .frame(height: 5)
                    .padding(.top, 5)
                }
                if mirror {
                    RoundedRectangle(cornerRadius: mirrorShape == .circle ? 31 : 9)
                        .fill(.white.opacity(0.14))
                        .frame(width: 62, height: 62)
                        .overlay(Image(systemName: "person.fill").font(.system(size: 24)).foregroundStyle(.white.opacity(0.55)))
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 14)
        }
        .animation(SettingsMotion.notch, value: mirror)
        .animation(SettingsMotion.notch, value: mirrorShape)
        .animation(SettingsMotion.select, value: showsGear)
        .animation(SettingsMotion.select, value: showsBattery)
        .animation(SettingsMotion.select, value: showsDevices)
        .id(custom ? customData : nil)
    }
}

// MARK: - AI

struct StageClaude: View {
    let style: ClaudeCompletionStyle
    @AppStorage(ClaudeLiveActivitySettings.enabledKey) private var indicator = true

    var body: some View {
        VStack(spacing: 0) {
            StageClosedRow {
                if indicator { ClaudeSparkIcon().frame(width: 18, height: 18) }
            } trailing: {
                if indicator, style == .off { ClaudeRunningDots() }
            }
            switch style {
            case .line:
                StageLine(symbol: "checkmark.circle.fill", text: Text("stage.claude.done"), tint: .white)
            case .card:
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(ClaudeQuotaAlertStyle.reset)
                        Text("stage.claude.done")
                    }
                    .font(.system(size: 13, weight: .semibold))
                    Text("stage.claude.reply")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.65))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.top, 8)
            case .off:
                EmptyView()
            }
        }
    }
}

/// The closed notch with the usage gauges, drawn by the real gauge from example numbers.
struct StageUsage: View {
    @ObservedObject private var quota = ClaudeQuotaModel.shared
    @AppStorage(ClaudeLiveActivitySettings.enabledKey) private var indicator = true
    @AppStorage(ClaudeQuotaSettings.enabledKey) private var isOn = true
    @AppStorage(ClaudeQuotaSettings.windowKey) private var window: ClaudeQuotaWindowChoice = .both
    @AppStorage(ClaudeQuotaSettings.paletteKey) private var palette: ClaudeQuotaPaletteChoice = .neon
    @AppStorage(ClaudeQuotaSettings.styleKey) private var style: ClaudeQuotaGaugeStyle = .number
    @AppStorage(ClaudeQuotaSettings.valueKey) private var value: ClaudeQuotaValueChoice = .used

    var body: some View {
        StageClosedRow {
            HStack(spacing: 8) {
                if indicator { ClaudeSparkIcon().frame(width: 18, height: 18) }
                if isOn, !layout.left.isEmpty { gauges(.left) }
            }
        } trailing: {
            HStack(spacing: 8) {
                if isOn { gauges(.right) }
                if indicator { ClaudeRunningDots().frame(width: 20) }
            }
        }
    }

    /// The chosen AIs: example numbers for one tool alone, else the real
    /// gauges, with examples for those without data.
    private var layout: QuotaClosedLayout {
        switch quota.closedShown {
        case [.claude], [.codex]:
            let tool: ClaudeQuotaReading.Provider = quota.closedShown == [.codex] ? .codex : .claude
            let five = reading(.fiveHour, 34, tool), seven = reading(.sevenDay, 61, tool)
            switch window {
            case .both: return QuotaClosedLayout([five, seven])
            case .fiveHour: return QuotaClosedLayout([five])
            case .sevenDay, .higher: return QuotaClosedLayout([seven])
            }
        default:
            return QuotaClosedLayout(quota.closedShown.map { ai in
                quota.reading(for: ai) ?? reading(.fiveHour, 34, ai.provider(named: ai.sourceID.flatMap(QuotaSourceModel.shared.name(of:)) ?? ""))
            }, showsMarks: quota.closedShown.count > 1)
        }
    }

    private func reading(_ kind: ClaudeQuotaReading.Kind, _ used: Double, _ tool: ClaudeQuotaReading.Provider) -> ClaudeQuotaReading {
        ClaudeQuotaReading(
            kind: kind, usedPercentage: used, resetsAt: .distantFuture, provider: tool,
            cachedAt: .distantFuture, showsProvider: quota.closedShown != [.claude]
        )
    }

    private func gauges(_ position: QuotaGaugeRow.Position) -> some View {
        QuotaGaugeRow(layout: layout, position: position, side: 20)
            .id("\(style.rawValue).\(window.rawValue)")
    }
}

// MARK: - Music

/// Four bars; they move for a second when the scene appears, then hold.
private struct StageBars: View {
    let colour: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var played = 0

    private static let shapes: [[CGFloat]] = [
        [0.45, 0.9, 0.6, 0.35], [0.8, 0.4, 1, 0.6], [0.35, 0.75, 0.5, 0.9], [0.9, 0.55, 0.3, 0.7], [0.5, 1, 0.7, 0.4],
    ]

    var body: some View {
        PhaseAnimator(Self.shapes.indices, trigger: played) { index in
            HStack(spacing: 2) {
                ForEach(0..<4, id: \.self) { bar in
                    Capsule().fill(colour).frame(width: 2.5, height: 14 * Self.shapes[index][bar])
                }
            }
            .frame(width: 18, height: 16)
        } animation: { _ in .smooth(duration: 0.24) }
        .onAppear { if !reduceMotion { played += 1 } }
    }
}

private struct StageArt: View {
    @ObservedObject private var music = MusicManager.shared
    let side: CGFloat
    let radius: CGFloat

    var body: some View {
        Image(nsImage: music.albumArt)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: radius))
    }
}

struct StageMusicClosed: View {
    @ObservedObject private var music = MusicManager.shared
    @AppStorage("musicLiveActivityEnabled") private var isOn = true
    @Default(.enableSneakPeek) private var sneakPeek
    @Default(.sneakPeekStyles) private var style
    @Default(.coloredSpectrogram) private var coloured
    @Default(.playerColorTinting) private var tinted

    var body: some View {
        if isOn {
            VStack(spacing: 0) {
                StageClosedRow {
                    HStack(spacing: 8) {
                        StageArt(side: 20, radius: 4)
                        if sneakPeek, style == .inline { name(music.songTitle, alignment: .leading) }
                    }
                } trailing: {
                    HStack(spacing: 8) {
                        if sneakPeek, style == .inline { name(music.artistName, alignment: .trailing) }
                        StageBars(colour: coloured ? Color(nsColor: music.avgColor) : .gray)
                    }
                }
                if sneakPeek, style == .standard {
                    HStack(spacing: 6) {
                        Image(systemName: "music.note")
                        Text(verbatim: "\(music.songTitle) – \(music.artistName)").lineLimit(1)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(tinted ? Color(nsColor: music.avgColor).ensureMinimumBrightness(factor: 0.6) : .gray)
                    .padding(.horizontal, 10)
                    .frame(height: 18)
                }
            }
        }
    }

    private func name(_ text: String, alignment: Alignment) -> some View {
        Text(verbatim: text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white)
            .lineLimit(1)
            .frame(width: 92, alignment: alignment)
    }
}

struct StagePlayer: View {
    @ObservedObject private var music = MusicManager.shared
    @Default(.lightingEffect) private var glow
    @Default(.playerColorTinting) private var tinted
    @Default(.coloredSpectrogram) private var coloured
    @Default(.sliderColor) private var sliderColour
    @Default(.enableLyrics) private var lyrics
    @Default(.musicControlSlots) private var slots
    @Default(.albumArtTilt) private var tilts
    @State private var tilt = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var artColour: Color { Color(nsColor: music.avgColor).ensureMinimumBrightness(factor: 0.6) }

    private var trackColour: Color {
        switch sliderColour {
        case .white: return .white
        case .albumArt: return artColour
        case .accent: return .effectiveAccent
        }
    }

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                if glow {
                    Circle()
                        .fill(Color(nsColor: music.avgColor))
                        .frame(width: 84, height: 84)
                        .blur(radius: 22)
                        .opacity(0.7)
                        .transition(.opacity)
                }
                StageArt(side: 82, radius: 11)
                    .rotation3DEffect(.degrees(tilt ? 16 : 0), axis: (x: -0.5, y: 1, z: 0), perspective: 0.6)
            }
            .frame(width: 82, height: 82)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: music.songTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                        Text(verbatim: music.artistName)
                            .font(.system(size: 11))
                            .foregroundStyle(tinted ? artColour : .gray)
                        if lyrics {
                            Text("stage.music.lyric")
                                .font(.system(size: 10))
                                .foregroundStyle(.white.opacity(0.5))
                                .transition(.opacity)
                        }
                    }
                    .lineLimit(1)
                    Spacer(minLength: 6)
                    StageBars(colour: coloured ? artColour : .gray)
                }
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2))
                    Capsule().fill(trackColour).frame(width: 104)
                }
                .frame(height: 4)
                .padding(.vertical, 4)
                HStack(spacing: 0) {
                    ForEach(Array(slots.prefix(5).enumerated()), id: \.offset) { _, slot in
                        Group {
                            if slot == .none {
                                Color.clear
                            } else {
                                Image(systemName: slot == .playPause ? "pause.fill" : slot.iconName)
                                    .font(.system(size: slot.prefersLargeScale ? 17 : 12, weight: .medium))
                            }
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 20)
                        .id(slot)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 34)
        .animation(SettingsMotion.select, value: slots)
        .animation(SettingsMotion.reveal, value: glow)
        .animation(SettingsMotion.reveal, value: lyrics)
        .onChange(of: tilts) { _, on in
            guard on, !reduceMotion else { return }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.6)) { tilt = true }
            withAnimation(.spring(response: 0.6, dampingFraction: 0.6).delay(0.5)) { tilt = false }
        }
    }
}

// MARK: - Calendar

/// The day, its events and the to-do list; what is turned off gives its place to the rest.
struct StageCalendar: View {
    var showsCalendar = true
    var showsTodo = false
    @Default(.hideAllDayEvents) private var hidesAllDay
    @Default(.hideCompletedReminders) private var hidesCompleted
    @Default(.showFullEventTitles) private var fullTitles

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            if !(showsCalendar && showsTodo) { day }
            if showsCalendar { events }
            if showsTodo { todos.transition(.todoBlur(x: 14)) }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.top, 38)
        .animation(SettingsMotion.reveal, value: hidesAllDay)
        .animation(SettingsMotion.reveal, value: hidesCompleted)
        .animation(SettingsMotion.reveal, value: fullTitles)
        .animation(SettingsMotion.notch, value: showsCalendar)
        .animation(SettingsMotion.notch, value: showsTodo)
    }

    private var day: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(Date(), format: .dateTime.month(.wide))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
            Text(Date(), format: .dateTime.day())
                .font(.system(size: 38, weight: .light))
            Text(Date(), format: .dateTime.weekday(.wide))
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.6))
        }
        .frame(width: 104, alignment: .leading)
    }

    private var events: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !hidesAllDay { event(.orange, "stage.calendar.trip", "stage.calendar.allDay") }
            event(.cyan, "stage.calendar.review", nil, time: "10:00", long: true)
            if !hidesCompleted { event(.green, "stage.calendar.milk", nil, time: "09:00", done: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var todos: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "plus").font(.system(size: 8, weight: .bold))
                Text("Add a to-do…").font(.system(size: 10))
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white.opacity(0.5))
            .padding(.horizontal, 8)
            .frame(height: 19)
            .background(Capsule().fill(.white.opacity(0.1)))
            todo(.orange, "stage.todo.passport")
            todo(.green, "stage.todo.milk", done: true)
            todo(.cyan, "stage.todo.call")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func todo(_ colour: Color, _ title: LocalizedStringKey, done: Bool = false) -> some View {
        HStack(spacing: 6) {
            ZStack {
                Circle().strokeBorder(colour, lineWidth: 1.3)
                if done {
                    Circle().fill(colour)
                    TodoCheckMark().stroke(.white, style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
                }
            }
            .frame(width: 11, height: 11)
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .opacity(done ? 0.45 : 1)
                .overlay { if done { TodoScribble(seed: 7).stroke(.white.opacity(0.7), style: StrokeStyle(lineWidth: 1.2, lineCap: .round)) } }
        }
    }

    private func event(_ colour: Color, _ title: LocalizedStringKey, _ note: LocalizedStringKey?, time: String? = nil, long: Bool = false, done: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 7) {
            RoundedRectangle(cornerRadius: 1.5).fill(colour).frame(width: 3)
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .strikethrough(done)
                .lineLimit(long && fullTitles ? 2 : 1)
                .opacity(done ? 0.5 : 1)
            Spacer(minLength: 4)
            Group {
                if let note { Text(note) } else if let time { Text(verbatim: time) }
            }
            .font(.system(size: 10).monospacedDigit())
            .foregroundStyle(.white.opacity(0.5))
        }
        .fixedSize(horizontal: false, vertical: true)
        .transition(.opacity)
    }
}

// MARK: - Weather

/// The real forecast once there is one; dashes before that.
struct StageWeather: View {
    @ObservedObject private var model = WeatherModel.shared

    var body: some View {
        HStack(spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: model.forecast.map { WeatherCode.symbol($0.current.code, isDay: $0.current.isDay) } ?? "cloud.sun.fill")
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 28))
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: degrees(model.forecast?.current.temperature))
                        .font(.system(size: 28, weight: .light))
                    Text(verbatim: model.placeName ?? model.city?.displayName ?? L("stage.weather.noPlace"))
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
            .frame(width: 138, alignment: .leading)
            HStack(spacing: 0) {
                ForEach(Array(upcoming.enumerated()), id: \.offset) { _, hour in
                    VStack(spacing: 6) {
                        Text(verbatim: hour.label).foregroundStyle(.white.opacity(0.5))
                        Image(systemName: hour.symbol)
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 13))
                            .frame(height: 16)
                        Text(verbatim: hour.temperature)
                    }
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.top, 44)
    }

    private func degrees(_ value: Double?) -> String { value.map { "\(Int($0.rounded()))°" } ?? "–°" }

    private var upcoming: [(label: String, symbol: String, temperature: String)] {
        guard let forecast = model.forecast else {
            return (0..<5).map { ("\(9 + $0 * 2)", "cloud.fill", "–°") }
        }
        let hours = forecast.hours.filter { $0.time > Date() }.prefix(5)
        return hours.map { hour in
            ("\(forecast.calendar.component(.hour, from: hour.time))", WeatherCode.symbol(hour.code, isDay: hour.isDay), degrees(hour.temperature))
        }
    }
}

// MARK: - Shelf

struct StageShelf: View {
    @Default(.expandedDragDetection) private var wide
    @Default(.copyOnDrag) private var copies

    private static let files: [(symbol: String, name: String)] = [
        ("photo", "IMG_2041.heic"), ("doc.text", "notes.md"), ("doc.zipper", "assets.zip"),
    ]

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 11)
                .fill(.white.opacity(0.08))
                .frame(width: 74)
                .overlay {
                    VStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 16))
                        Text("Quick Share").font(.system(size: 9, weight: .medium)).lineLimit(1)
                    }
                    .foregroundStyle(.white.opacity(0.7))
                }
            RoundedRectangle(cornerRadius: 11)
                .strokeBorder(.white.opacity(wide ? 0.5 : 0.22), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                .overlay {
                    HStack(spacing: 0) {
                        ForEach(Self.files, id: \.name) { file in
                            VStack(spacing: 6) {
                                Image(systemName: file.symbol)
                                    .font(.system(size: 21, weight: .light))
                                    .frame(height: 26)
                                    .overlay(alignment: .topTrailing) {
                                        if copies {
                                            Image(systemName: "plus.circle.fill")
                                                .font(.system(size: 10))
                                                .symbolRenderingMode(.palette)
                                                .foregroundStyle(.white, .green)
                                                .offset(x: 6, y: -3)
                                                .transition(.scale.combined(with: .opacity))
                                        }
                                    }
                                Text(verbatim: file.name)
                                    .font(.system(size: 9))
                                    .foregroundStyle(.white.opacity(0.6))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                }
        }
        .frame(height: 76)
        .padding(.horizontal, 14)
        .padding(.top, 36)
        .animation(SettingsMotion.reveal, value: wide)
        .animation(SettingsMotion.select, value: copies)
    }
}

// MARK: - Battery

struct StagePower: View {
    @Default(.showBatteryPercentage) private var percentage

    var body: some View {
        StageClosedRow {
            Text("Charging")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
        } trailing: {
            HStack(spacing: 6) {
                if percentage {
                    Text(verbatim: "82%")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.75))
                        .transition(.opacity)
                }
                Image(systemName: "battery.100percent.bolt")
                    .font(.system(size: 15))
                    .foregroundStyle(.green, .white.opacity(0.5))
            }
        }
        .animation(SettingsMotion.reveal, value: percentage)
    }
}

// MARK: - Volume

struct StageVolume: View {
    @Default(.inlineHUD) private var inline
    @Default(.enableGradient) private var gradient
    @Default(.systemEventIndicatorShadow) private var glows
    @Default(.systemEventIndicatorUseAccent) private var accent
    @Default(.showClosedNotchHUDPercentage) private var percentage
    /// Moves a step whenever a setting changes, like pressing the volume key.
    @State private var level: CGFloat = 0.35

    var body: some View {
        VStack(spacing: 0) {
            if inline {
                StageClosedRow {
                    HStack(spacing: 6) {
                        Image(systemName: "speaker.wave.2.fill").font(.system(size: 12))
                        Text("Volume").font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(.white)
                } trailing: {
                    HStack(spacing: 6) {
                        bar.frame(width: percentage ? 62 : 90, height: 5)
                        if percentage { number.foregroundStyle(.gray) }
                    }
                }
            } else {
                Color.clear.frame(height: 32)
                HStack(spacing: 10) {
                    Image(systemName: "speaker.wave.2.fill").font(.system(size: 13)).foregroundStyle(.white)
                    bar.frame(height: 6)
                    if percentage { number.foregroundStyle(.white) }
                }
                .padding(.horizontal, 12)
                .frame(height: 20)
            }
        }
        .onAppear { withAnimation(.smooth(duration: 0.5).delay(0.25)) { level = 0.65 } }
        .onChange(of: "\(inline)\(gradient)\(glows)\(accent)\(percentage)") {
            withAnimation(.smooth(duration: 0.4)) { level = level > 0.55 ? 0.45 : 0.65 }
        }
    }

    private var number: some View {
        Text(verbatim: "\(Int((level * 100).rounded()))%")
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .contentTransition(.numericText())
            .frame(width: 32, alignment: .trailing)
    }

    private var bar: some View {
        let colour = accent ? Color.effectiveAccent : .white
        return GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.2))
                Capsule()
                    .fill(gradient
                        ? AnyShapeStyle(LinearGradient(colors: [colour.opacity(0.2), colour], startPoint: .leading, endPoint: .trailing))
                        : AnyShapeStyle(colour))
                    .frame(width: geometry.size.width * level)
                    .shadow(color: glows ? colour : .clear, radius: 8, x: 3)
            }
        }
    }
}

// MARK: - Around the notch

struct StagePhone: View {
    @ObservedObject private var phone = PhoneCompanionModel.shared

    var body: some View {
        RoundedRectangle(cornerRadius: 22)
            .fill(.black)
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.22), lineWidth: 1.5))
            .overlay {
                HStack(spacing: 22) {
                    Text(Date(), format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute())
                        .font(.system(size: 46, weight: .thin).monospacedDigit())
                        .fixedSize()
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach([0.66, 0.39], id: \.self) { value in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.2))
                                Capsule().fill(.white.opacity(0.85)).frame(width: 74 * value)
                            }
                            .frame(width: 74, height: 3)
                        }
                    }
                }
                .foregroundStyle(.white)
                .opacity(phone.isEnabled ? 1 : 0.3)
            }
            .frame(width: 290, height: 134)
            .offset(y: phone.isEnabled ? 66 : 84)
            .animation(SettingsMotion.notch, value: phone.isEnabled)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)
    }
}

struct StageMenuBar: View {
    @Default(.menubarIcon) private var showsIcon

    var body: some View {
        HStack(spacing: 13) {
            Spacer()
            if showsIcon {
                Image(systemName: "sparkle").transition(.scale(scale: 0.4).combined(with: .opacity))
            }
            Image(systemName: "wifi")
            Image(systemName: "battery.75percent")
            Text(Date(), format: .dateTime.hour().minute())
        }
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.4), radius: 3)
        .padding(.horizontal, 20)
        .frame(height: 44)
        .animation(SettingsMotion.select, value: showsIcon)
        .allowsHitTesting(false)
    }
}

struct StageAbout: View {
    var body: some View {
        VStack(spacing: 3) {
            Text(verbatim: "kxisland")
                .font(.system(size: 26, weight: .semibold))
                .tracking(-0.4)
                .foregroundStyle(.white)
            Text(verbatim: Bundle.main.releaseVersionNumber ?? "")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.white.opacity(0.55))
        }
        .padding(.top, 44)
    }
}
