//
//  SettingsStage.swift
//  boringNotch
//
//  kxisland: the preview at the top of the Settings window. The window's top
//  edge stands in for the top of the screen: the person's own desktop picture
//  with a small notch hanging in front of it.
//  It is one notch for every page: changing page or a setting reshapes it, so
//  people see what a switch does without looking up from the page.
//
//  Drawn for Settings only. The real notch's views are not touched; nothing
//  here runs on a timer, and it moves only in answer to a click.
//

import AppKit
import Defaults
import SwiftUI

// MARK: - Stage

struct SettingsStage: View {
    @ObservedObject private var navigator = SettingsNavigator.shared
    @ObservedObject private var buddy = NotchBuddyPreview.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Everything that changes the notch's outline is read here; what only
    // changes its contents is read by the scene that draws it.
    @Default(.openNotchOnHover) private var opensOnHover
    @Default(.minimumHoverDuration) private var hoverDelay
    @Default(.extendHoverArea) private var extendHoverArea
    @Default(.enableShadow) private var hasShadow
    @Default(.cornerRadiusScaling) private var scalesCorners
    @Default(.notchHeight) private var notchHeight
    @Default(.notchHeightMode) private var notchHeightMode
    @Default(.showCalendar) private var showCalendar
    @Default(.showTodo) private var showTodo
    @Default(.boringShelf) private var shelfOn
    @Default(.enableSneakPeek) private var sneakPeek
    @Default(.sneakPeekStyles) private var sneakPeekStyle
    @Default(.enableLyrics) private var lyrics
    @Default(.hudReplacement) private var hudOn
    @Default(.inlineHUD) private var hudInline
    @Default(.showPowerStatusNotifications) private var powerNotices
    @Default(.useCustomAccentColor) private var usesCustomAccent
    @Default(.customAccentColorData) private var customAccent
    @AppStorage("musicLiveActivityEnabled") private var musicActivity = true
    @AppStorage(ClaudeLiveActivitySettings.enabledKey) private var claudeIndicator = true
    @AppStorage(ClaudeCompletionSettings.styleKey) private var completion: ClaudeCompletionStyle = ClaudeCompletionSettings.style
    @AppStorage(ClaudeQuotaSettings.enabledKey) private var usageOn = true
    @AppStorage(ClaudeQuotaSettings.styleKey) private var usageStyle: ClaudeQuotaGaugeStyle = .number
    @AppStorage(ClaudeQuotaAlertSettings.lowEnabledKey) private var lowAlert = true
    @AppStorage(ClaudeQuotaAlertSettings.criticalEnabledKey) private var criticalAlert = true
    @AppStorage(WeatherAlertSettings.enabledKey) private var weatherAlerts = false
    @AppStorage(DeviceBatterySettings.popOnConnectKey) private var popOnConnect = true
    @AppStorage(SportsSettings.showsClosedKey) private var closedScores = true

    @State private var demo: Demo = .rest
    @State private var demoRun = 0
    /// The height setting was just changed: show the closed notch for a moment.
    @State private var showsClosedHeight = false
    @State private var heightTask: Task<Void, Never>?

    private enum Demo { case rest, touching, open }

    private var page: SettingsPage { navigator.page }
    private var sub: SettingsSubpage? { navigator.subpage(of: navigator.page) }

    private struct Outline: Equatable {
        var width: CGFloat
        var height: CGFloat
        var top: CGFloat = 6
        var bottom: CGFloat = 14

        /// The camera moves in on a closed notch, so there is always something to see.
        var zoom: CGFloat { height > 70 ? 1 : min(1.6, max(1, 540 / width)) }

        static let closed = Outline(width: 196, height: 32)
        static func line(_ width: CGFloat = 316) -> Outline { Outline(width: width, height: 62, top: 6, bottom: 16) }
        static func open(_ width: CGFloat, _ height: CGFloat) -> Outline { Outline(width: width, height: height, top: 15, bottom: 22) }
    }

    var body: some View {
        let outline = outline
        ZStack(alignment: .top) {
            StageWallpaper(position: drift, isClose: outline.zoom > 1)
            backdrop(outline.zoom)
                .transition(.opacity)
            notch(outline)
                .scaleEffect(outline.zoom, anchor: .top)
            caption
        }
        .frame(height: SettingsMetrics.stageHeight)
        .frame(maxWidth: .infinity)
        .clipped()
        .background(SettingsWindowDragArea())
        .animation(reduceMotion ? .linear(duration: 0.15) : SettingsMotion.notch, value: outline)
        .animation(reduceMotion ? nil : .smooth(duration: 0.6), value: page)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Preview: \(Text(LocalizedStringKey(captionKey)))"))
        .task(id: demoKey) { await runDemo() }
        .onChange(of: notchHeight) { showHeight() }
        .onChange(of: notchHeightMode) { showHeight() }
    }

    /// Where the page sits in the sidebar, from -1 to 1.
    private var drift: CGFloat {
        let order = SettingsPage.allCases
        let index = CGFloat(order.firstIndex(of: page) ?? 0)
        return reduceMotion ? 0 : index / CGFloat(order.count - 1) * 2 - 1
    }

    // MARK: Outline

    private var outline: Outline {
        switch page {
        case .start, .behaviour:
            switch demo {
            case .rest: return .closed
            case .touching: return Outline(width: 206, height: 36, top: 6, bottom: 15)
            case .open: return .open(392, 118)
            }
        case .look:
            if buddy.act != nil { return Outline(width: 268, height: 32) }
            if showsClosedHeight {
                return Outline(width: 196, height: closedHeight)
            }
            var open = Outline.open(430, 122)
            if !scalesCorners { open.top = 6; open.bottom = 14 }
            return open
        case .ai:
            switch sub {
            case .aiNotch:
                switch completion {
                case .line: return .line()
                case .card: return .open(392, 116)
                case .off: return Outline(width: claudeIndicator ? 268 : 196, height: 32)
                }
            case .aiAlerts:
                return lowAlert || criticalAlert ? .line() : closedWithUsage
            case .aiConnection:
                return Outline(width: 268, height: 32)
            default:
                return closedWithUsage
            }
        case .music:
            switch sub {
            case .musicControls, .musicLook: return .open(430, lyrics ? 142 : 134)
            default:
                guard musicActivity else { return .closed }
                guard sneakPeek else { return Outline(width: 268, height: 32) }
                return sneakPeekStyle == .standard ? Outline(width: 268, height: 58, top: 6, bottom: 16) : Outline(width: 470, height: 32)
            }
        case .calendar:
            return showCalendar || showTodo ? .open(430, 134) : .closed
        case .weather:
            guard sub == .weatherAlerts else { return .open(430, 128) }
            return weatherAlerts ? .line() : .closed
        case .sports:
            return closedScores ? Outline(width: 344, height: 34) : .closed
        case .shelf:
            return shelfOn ? .open(430, 128) : .closed
        case .battery:
            if sub == .batteryDevices { return popOnConnect ? .line() : .closed }
            return powerNotices ? Outline(width: 408, height: 32) : .closed
        case .sound:
            guard hudOn else { return .closed }
            return hudInline ? Outline(width: 430, height: 32) : Outline(width: 268, height: 62, top: 6, bottom: 16)
        case .phone, .app:
            return .closed
        case .about:
            return .open(392, 118)
        }
    }

    private var closedHeight: CGFloat {
        switch notchHeightMode {
        case .matchRealNotchSize: return 32
        case .matchMenuBar: return 24 + 8
        case .custom: return notchHeight
        }
    }

    private var closedWithUsage: Outline {
        guard usageOn else { return Outline(width: claudeIndicator ? 268 : 196, height: 32) }
        return Outline(width: usageStyle == .number ? 336 : 396, height: 32)
    }

    // MARK: Notch

    private func notch(_ outline: Outline) -> some View {
        NotchShape(topCornerRadius: outline.top, bottomCornerRadius: outline.bottom)
            .fill(.black)
            .frame(width: outline.width, height: outline.height)
            .overlay(alignment: .top) {
                ZStack(alignment: .top) {
                    scene
                        .frame(width: outline.width - 2 * outline.top)
                        .id(sceneID)
                        .transition(.asymmetric(
                            insertion: .opacity.animation(.easeOut(duration: 0.2).delay(reduceMotion ? 0 : 0.1)),
                            removal: .opacity.animation(.easeIn(duration: 0.08))
                        ))
                }
                .frame(width: outline.width, height: outline.height, alignment: .top)
                .clipShape(NotchShape(topCornerRadius: outline.top, bottomCornerRadius: outline.bottom))
            }
            .notchBuddy(buddy.act, isShown: page == .look && buddy.act != nil, isAlive: false, notchHeight: 32, inset: 26)
            .shadow(color: .black.opacity(outline.height > 70 && hasShadow ? 0.45 : 0), radius: 10, y: 4)
            .environment(\.colorScheme, .dark)
    }

    /// Contents cross-fade when this changes; within one scene they update in place.
    private var sceneID: String {
        switch page {
        case .start, .behaviour: return "\(page.rawValue).\(demo == .open)"
        case .look: return "look.\(showsClosedHeight || buddy.act != nil)"
        case .ai: return "ai.\(sub?.rawValue ?? "").\(sub == .aiNotch ? completion.rawValue : "")"
        case .music: return sub == .musicPlayback ? "music.closed" : "music.open"
        case .weather, .battery: return "\(page.rawValue).\(sub?.rawValue ?? "")"
        default: return page.rawValue
        }
    }

    @ViewBuilder
    private var scene: some View {
        switch page {
        case .start, .behaviour:
            if demo == .open { StageTabs() }
        case .look:
            if !showsClosedHeight, buddy.act == nil { StageLook() }
        case .ai:
            switch sub {
            case .aiConnection:
                StageClosedRow(leading: { ClaudeSparkIcon().frame(width: 18, height: 18) }, trailing: { ClaudeRunningDots() })
            case .aiNotch:
                StageClaude(style: completion)
            case .aiAlerts:
                VStack(spacing: 0) {
                    StageUsage()
                    if lowAlert || criticalAlert {
                        StageLine(
                            symbol: "exclamationmark.triangle.fill",
                            text: Text(lowAlert ? "stage.alert.low" : "stage.alert.critical"),
                            tint: lowAlert ? ClaudeQuotaAlertStyle.low : ClaudeQuotaAlertStyle.usedUp
                        )
                    }
                }
            default:
                StageUsage()
            }
        case .music:
            if sub == .musicPlayback { StageMusicClosed() } else { StagePlayer() }
        case .calendar:
            if showCalendar || showTodo { StageCalendar(showsCalendar: showCalendar, showsTodo: showTodo) }
        case .weather:
            if sub == .weatherAlerts {
                if weatherAlerts {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: 34)
                        StageLine(symbol: "cloud.rain.fill", text: Text("stage.weather.rain"), tint: WeatherAlertStyle.rain)
                    }
                }
            } else {
                StageWeather()
            }
        case .sports:
            if closedScores { StageSports() }
        case .shelf:
            if shelfOn { StageShelf() }
        case .battery:
            if sub == .batteryDevices {
                if popOnConnect {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: 34)
                        StageLine(symbol: "airpodspro", text: Text("stage.device.connected"), tint: .white)
                    }
                }
            } else if powerNotices {
                StagePower()
            }
        case .sound:
            if hudOn { StageVolume() }
        case .phone, .app:
            EmptyView()
        case .about:
            StageAbout()
        }
    }

    // MARK: Around the notch

    @ViewBuilder
    private func backdrop(_ zoom: CGFloat) -> some View {
        switch page {
        case .start, .behaviour:
            StagePointer(
                swipes: page == .behaviour && !opensOnHover,
                isTouching: demo != .rest,
                isOpen: demo == .open,
                zone: page == .behaviour && extendHoverArea,
                zoom: zoom
            )
        case .phone:
            StagePhone()
        case .app:
            StageMenuBar()
        default:
            EmptyView()
        }
    }

    private var caption: some View {
        HStack(spacing: 8) {
            Text(LocalizedStringKey(captionKey))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .id(captionKey)
                .transition(.opacity)
            if page == .start || page == .behaviour {
                Button {
                    demoRun += 1
                    StageWallpaperRefresh.shared.request() // it sits on the picture, so people expect it to
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .contentShape(Rectangle().inset(by: -5))
                }
                .buttonStyle(.plain)
                .help(Text("Play again and refresh the background"))
            }
        }
        .animation(.easeOut(duration: 0.2), value: captionKey)
        .padding(.horizontal, SettingsMetrics.margin)
        .padding(.bottom, 13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .background(alignment: .bottom) {
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                .frame(height: 74)
                .allowsHitTesting(false)
        }
    }

    /// When people would see what the preview shows.
    private var captionKey: String {
        switch page {
        case .start: return "stage.caption.hover"
        case .behaviour: return opensOnHover ? "stage.caption.hover" : "stage.caption.swipe"
        case .look:
            if buddy.act != nil { return buddy.captionKey }
            return showsClosedHeight ? "stage.caption.closed" : "stage.caption.open"
        case .ai:
            switch sub {
            case .aiNotch: return completion == .off ? "stage.caption.running" : "stage.caption.finished"
            case .aiUsage: return usageOn ? "stage.caption.usage" : "stage.caption.usageOff"
            case .aiAlerts: return lowAlert || criticalAlert ? "stage.caption.alert" : "stage.caption.alertOff"
            default: return "stage.caption.running"
            }
        case .music:
            if sub != .musicPlayback { return "stage.caption.player" }
            guard musicActivity else { return "stage.caption.musicOff" }
            return sneakPeek ? "stage.caption.songChange" : "stage.caption.playing"
        case .calendar:
            if showCalendar { return "stage.caption.calendar" }
            return showTodo ? "stage.caption.todo" : "stage.caption.calendarOff"
        case .weather:
            guard sub == .weatherAlerts else { return "stage.caption.weather" }
            return weatherAlerts ? "stage.caption.rain" : "stage.caption.rainOff"
        case .sports: return closedScores ? "stage.caption.sports" : "stage.caption.sportsOff"
        case .shelf: return shelfOn ? "stage.caption.shelf" : "stage.caption.shelfOff"
        case .battery:
            if sub == .batteryDevices { return popOnConnect ? "stage.caption.device" : "stage.caption.deviceOff" }
            return powerNotices ? "stage.caption.power" : "stage.caption.powerOff"
        case .sound: return hudOn ? "stage.caption.volume" : "stage.caption.volumeOff"
        case .phone: return "stage.caption.phone"
        case .app: return "stage.caption.menuBar"
        case .about: return "stage.caption.about"
        }
    }

    // MARK: Movement

    /// Plays when the page opens, when one of its settings changes, and on its button.
    private var demoKey: String {
        guard page == .start || page == .behaviour else { return "none" }
        return "\(page.rawValue).\(demoRun)" + (page == .behaviour ? ".\(opensOnHover).\(hoverDelay)" : "")
    }

    private func runDemo() async {
        guard page == .start || page == .behaviour else {
            demo = .rest
            return
        }
        func pause(_ seconds: Double) async -> Bool {
            try? await Task.sleep(for: .seconds(seconds))
            return !Task.isCancelled
        }
        withAnimation(SettingsMotion.notch) { demo = .rest }
        guard !reduceMotion else {
            demo = .open
            return
        }
        guard await pause(0.7) else { return }
        withAnimation(.smooth(duration: 0.55)) { demo = .touching }
        guard await pause(0.55 + (page == .behaviour && opensOnHover ? hoverDelay : 0.3)) else { return }
        withAnimation(SettingsMotion.notch) { demo = .open }
    }

    private func showHeight() {
        guard page == .look else { return }
        heightTask?.cancel()
        showsClosedHeight = true
        heightTask = Task {
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            showsClosedHeight = false
        }
    }
}

/// Lets the preview move the window, like a title bar.
struct SettingsWindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override var mouseDownCanMoveWindow: Bool { true }
    }

    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
