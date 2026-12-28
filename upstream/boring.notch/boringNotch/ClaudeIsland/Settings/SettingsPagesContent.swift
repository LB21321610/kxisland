//
//  SettingsPagesContent.swift
//  boringNotch
//
//  kxisland: Settings pages for what the notch shows that comes from Boring
//  Notch: Music, Calendar, Shelf, this Mac's battery, Volume and brightness.
//

import Defaults
import EventKit
import SwiftUI

// MARK: - Music

struct MusicSettings: View {
    let tab: SettingsSubpage

    var body: some View {
        switch tab {
        case .musicControls: MusicControlsSettings()
        case .musicLook: MusicLookSettings()
        default: MusicPlaybackSettings()
        }
    }
}

private struct MusicPlaybackSettings: View {
    @ObservedObject private var coordinator = BoringViewCoordinator.shared
    @Default(.waitInterval) private var waitInterval
    @Default(.mediaController) private var mediaController
    @Default(.sneakPeekStyles) private var sneakPeekStyles

    /// Only the sources this macOS version supports.
    private var sources: [MediaControllerType] {
        MusicManager.shared.isNowPlayingDeprecated
            ? MediaControllerType.allCases.filter { $0 != .nowPlaying }
            : MediaControllerType.allCases
    }

    var body: some View {
        SettingsSection("Media Source") {
            SettingsRow("Music Source") {
                SettingsMenu(label: "Music Source", selection: $mediaController) {
                    ForEach(sources) { Text(L($0.rawValue)).tag($0) }
                }
            }
            .onChange(of: mediaController) {
                NotificationCenter.default.post(name: Notification.Name.mediaControllerChanged, object: nil)
            }
            if MusicManager.shared.isNowPlayingDeprecated {
                VStack(alignment: .leading, spacing: 2) {
                    Text("YouTube Music requires this third-party app to be installed: ")
                        .foregroundStyle(.secondary)
                    Link("https://github.com/pear-devs/pear-desktop",
                         destination: URL(string: "https://github.com/pear-devs/pear-desktop")!)
                }
                .font(.system(size: 11))
                .padding(.vertical, 8)
            } else {
                SettingsNote("'Now Playing' was the only option on previous versions and works with all media apps.")
            }
        }

        SettingsSection("In the closed notch") {
            SettingsToggle("Show music live activity", isOn: $coordinator.musicLiveActivityEnabled)
            SettingsRow("Media inactivity timeout", detail: "How long the song stays after you pause.") {
                Stepper(value: $waitInterval, in: 0...10, step: 1) {
                    Text("\(waitInterval, specifier: "%.0f") seconds")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            SettingsDefaultsToggle("Show sneak peek on playback changes", .enableSneakPeek)
            SettingsRow("Sneak Peek Style") {
                SettingsChoice(selection: $sneakPeekStyles, options: SneakPeekStyle.allCases) { Text(L($0.rawValue)) }
            }
        }
    }
}

private struct MusicControlsSettings: View {
    var body: some View {
        SettingsSection("Media controls") {
            MusicSlotConfigurationView()
                .padding(.vertical, 8)
        }
        SettingsSection("Lyrics") {
            SettingsDefaultsToggle("Show lyrics below artist name", .enableLyrics, badge: "Beta")
        }
    }
}

private struct MusicLookSettings: View {
    @Default(.sliderColor) private var sliderColor
    @Default(.useMusicVisualizer) private var useMusicVisualizer
    @Default(.customVisualizers) private var customVisualizers
    @Default(.selectedVisualizer) private var selectedVisualizer
    @State private var isAdding = false

    var body: some View {
        SettingsSection("Player") {
            SettingsDefaultsToggle("Player tinting", .playerColorTinting)
            SettingsDefaultsToggle("Enable blur effect behind album art", .lightingEffect)
            SettingsDefaultsToggle("Tilt album art toward the pointer, with a highlight", .albumArtTilt)
            SettingsRow("Slider color") {
                SettingsChoice(selection: $sliderColor, options: SliderColorEnum.allCases) { Text(L($0.rawValue)) }
            }
        }

        SettingsSection("Audio bars and animation") {
            SettingsDefaultsToggle("Colored spectrogram", .coloredSpectrogram)
            if useMusicVisualizer {
                MusicRhythmStatusRow()
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 9)
                    .settingsAnchor("Audio bars")
            }
            SettingsToggle("Use music visualizer spectrogram", isOn: $useMusicVisualizer, badge: "Coming soon")
                .disabled(true)
            if !useMusicVisualizer {
                SettingsRow("Selected animation") {
                    if customVisualizers.isEmpty {
                        Text("No custom animation available").font(.system(size: 12)).foregroundStyle(.secondary)
                    } else {
                        SettingsMenu(label: "Selected animation", selection: $selectedVisualizer) {
                            ForEach(customVisualizers, id: \.self) { Text($0.name).tag($0 as CustomVisualizer?) }
                        }
                    }
                }
            }
        }

        SettingsSection("Custom vizualizers (Lottie)") {
            if customVisualizers.isEmpty {
                SettingsNote("No custom visualizer")
            }
            ForEach(customVisualizers, id: \.self) { visualizer in
                HStack(spacing: 10) {
                    LottieView(url: visualizer.url, speed: visualizer.speed, loopMode: .loop)
                        .frame(width: 30, height: 30)
                    Text(visualizer.name).font(.system(size: 13))
                    if selectedVisualizer == visualizer {
                        Text("selected").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { remove(visualizer) } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(Text("Remove"))
                }
                .padding(.vertical, 6)
            }
            HStack {
                Spacer()
                Button("Add…") { isAdding = true }
            }
            .padding(.vertical, 8)
        }
        .sheet(isPresented: $isAdding) { AddVisualizerSheet(isPresented: $isAdding) }
    }

    private func remove(_ visualizer: CustomVisualizer) {
        withAnimation(SettingsMotion.reveal) {
            customVisualizers.removeAll { $0 == visualizer }
            if visualizer == selectedVisualizer, let first = customVisualizers.first { selectedVisualizer = first }
        }
    }
}

private struct AddVisualizerSheet: View {
    @Binding var isPresented: Bool
    @Default(.customVisualizers) private var customVisualizers
    @State private var name = ""
    @State private var url = ""
    @State private var speed: CGFloat = 1

    private var parsed: URL? {
        guard let parsed = URL(string: url.trimmingCharacters(in: .whitespaces)), parsed.scheme != nil else { return nil }
        return parsed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add new visualizer").font(.headline)
            TextField("Name", text: $name)
            TextField("Lottie JSON URL", text: $url)
            HStack {
                Text("Speed")
                Spacer()
                SettingsSlider(value: $speed, range: 0...2, step: 0.1, label: "Speed", text: Text("\(speed, specifier: "%.1f")s"))
            }
            HStack {
                Spacer()
                Button("Cancel") { isPresented = false }
                    .keyboardShortcut(.cancelAction)
                Button("Add") {
                    guard let parsed else { return }
                    customVisualizers.append(CustomVisualizer(UUID: UUID(), name: name, url: parsed, speed: speed))
                    isPresented = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(parsed == nil || name.isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20)
        .frame(width: 400)
    }
}

// MARK: - Calendar

struct CalendarSettings: View {
    @ObservedObject private var calendarManager = CalendarManager.shared
    @Default(.showCalendar) private var showCalendar
    @Default(.showTodo) private var showTodo

    var body: some View {
        SettingsSection {
            SettingsDefaultsToggle("Show calendar", .showCalendar)
            SettingsDefaultsToggle("Show to-do list", .showTodo,
                                   detail: "Your Apple Reminders on the Home tab: add, tick off. With the calendar on too, a switch goes between them.") { isOn in
                guard isOn else { return }
                Defaults[.homeSideMode] = .todo // what was just turned on is what shows
                TodoModel.shared.requestAccess()
            }
            SettingsDefaultsToggle("Hide completed reminders", .hideCompletedReminders)
            SettingsDefaultsToggle("Hide all-day events", .hideAllDayEvents)
            SettingsDefaultsToggle("Always show full event titles", .showFullEventTitles)
            SettingsDefaultsToggle("Auto-scroll to next event", .autoScrollToNextEvent)
        }
        .task {
            await calendarManager.checkCalendarAuthorization()
            await calendarManager.checkReminderAuthorization()
        }

        SettingsSection("Calendars") {
            if calendarManager.calendarAuthorizationStatus != .fullAccess {
                denied("Calendar access is denied. Please enable it in System Settings.", button: "Open Calendar Settings", pane: "Privacy_Calendars")
            } else {
                list(calendarManager.eventCalendars, isUsed: showCalendar)
            }
        }
        SettingsSection("Reminders") {
            if calendarManager.reminderAuthorizationStatus != .fullAccess {
                denied("Reminder access is denied. Please enable it in System Settings.", button: "Open Reminder Settings", pane: "Privacy_Reminders")
            } else {
                list(calendarManager.reminderLists, isUsed: showCalendar || showTodo)
            }
        }
    }

    private func denied(_ text: LocalizedStringKey, button: LocalizedStringKey, pane: String) -> some View {
        HStack(spacing: 16) {
            SettingsNote(text, tint: .orange)
            Button(button) { KxislandPermissions.openPrivacy(pane) }
        }
        .padding(.vertical, 4)
    }

    private func list(_ calendars: [CalendarModel], isUsed: Bool) -> some View {
        ForEach(calendars, id: \.id) { calendar in
            HStack(spacing: 9) {
                Circle().fill(lighterColor(from: calendar.color)).frame(width: 9, height: 9)
                Text(calendar.title).font(.system(size: 13)).lineLimit(1)
                Spacer(minLength: 12)
                Toggle(isOn: Binding(
                    get: { calendarManager.getCalendarSelected(calendar) },
                    set: { isSelected in
                        Task { await calendarManager.setCalendarSelected(calendar, isSelected: isSelected) }
                    }
                )) { Text(calendar.title) }
                    .settingsSwitch()
            }
            .padding(.vertical, 7)
            .opacity(isUsed ? 1 : 0.45)
            .disabled(!isUsed)
        }
    }
}

func lighterColor(from nsColor: NSColor, amount: CGFloat = 0.14) -> Color {
    let srgb = nsColor.usingColorSpace(.sRGB) ?? nsColor
    var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
    srgb.getRed(&r, green: &g, blue: &b, alpha: &a)
    func lighten(_ c: CGFloat) -> Double { Double(min(max(c + (1 - c) * amount, 0), 1)) }
    return Color(red: lighten(r), green: lighten(g), blue: lighten(b), opacity: Double(a))
}

// MARK: - Shelf

struct ShelfSettings: View {
    @Default(.quickShareProvider) private var quickShareProvider
    @StateObject private var quickShareService = QuickShareService.shared

    var body: some View {
        SettingsSection {
            SettingsDefaultsToggle("Enable shelf", .boringShelf)
            SettingsDefaultsToggle("Open shelf by default if items are present", .openShelfByDefault)
            SettingsDefaultsToggle("Expanded drag detection area", .expandedDragDetection) { _ in
                NotificationCenter.default.post(name: Notification.Name.expandedDragDetectionChanged, object: nil)
            }
            SettingsDefaultsToggle("Copy items on drag", .copyOnDrag)
            SettingsDefaultsToggle("Remove from shelf after dragging", .autoRemoveShelfItems)
        }
        .task { await quickShareService.discoverAvailableProviders() }

        SettingsSection("Quick Share") {
            SettingsRow("Quick Share Service", detail: "Files dropped on the shelf will be shared via this service",
                        info: "Choose which service to use when sharing files from the shelf. Click the shelf button to select files, or drag files onto it to share immediately.") {
                SettingsMenu(label: "Quick Share Service", selection: $quickShareProvider) {
                    ForEach(quickShareService.availableProviders, id: \.id) { provider in
                        Label {
                            Text(L(provider.id))
                        } icon: {
                            if let data = provider.imageData, let image = NSImage(data: data) {
                                Image(nsImage: Self.menuIcon(image))
                            } else {
                                Image(systemName: "square.and.arrow.up")
                            }
                        }
                        .tag(provider.id)
                    }
                }
            }
        }
    }

    /// Menus draw an image at its own size.
    private static func menuIcon(_ image: NSImage) -> NSImage {
        let icon = image.copy() as? NSImage ?? image
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }
}

// MARK: - Battery (this Mac)

struct MacBatterySettings: View {
    var body: some View {
        SettingsSection {
            SettingsDefaultsToggle("Show power status notifications", .showPowerStatusNotifications)
            SettingsDefaultsToggle("Show battery indicator", .showBatteryIndicator)
            SettingsDefaultsToggle("Show battery percentage", .showBatteryPercentage)
            SettingsDefaultsToggle("Show power status icons", .showPowerStatusIcons)
        }
    }
}

// MARK: - Volume and brightness

struct VolumeSettings: View {
    @Default(.inlineHUD) private var inlineHUD
    @Default(.enableGradient) private var enableGradient
    @Default(.optionKeyAction) private var optionKeyAction
    @Default(.hudReplacement) private var hudReplacement
    @Default(.systemEventIndicatorShadow) private var glow
    @Default(.showOpenNotchHUD) private var showOpenNotchHUD
    @State private var isAuthorized = false

    var body: some View {
        SettingsSection {
            SettingsToggle("Replace system HUD", isOn: $hudReplacement,
                           detail: "Replaces the standard macOS volume, display brightness, and keyboard brightness HUDs with a custom design.")
                .disabled(!isAuthorized)
            if !isAuthorized {
                SettingsRow("Accessibility", detail: "Accessibility access is required to replace the system HUD.") {
                    Button("Request Accessibility") { XPCHelperClient.shared.requestAccessibilityAuthorization() }
                }
            }
            SettingsRow("Option key behaviour", detail: "When you hold Option and press a volume or brightness key.") {
                SettingsMenu(label: "Option key behaviour", selection: $optionKeyAction) {
                    ForEach(OptionKeyAction.allCases) { Text(L($0.rawValue)).tag($0) }
                }
            }
            .disabled(!hudReplacement)
        }
        .task { isAuthorized = await XPCHelperClient.shared.isAccessibilityAuthorized() }
        .onAppear { XPCHelperClient.shared.startMonitoringAccessibilityAuthorization() }
        .onDisappear { XPCHelperClient.shared.stopMonitoringAccessibilityAuthorization() }
        .onReceive(NotificationCenter.default.publisher(for: .accessibilityAuthorizationChanged)) { notification in
            if let granted = notification.userInfo?["granted"] as? Bool { isAuthorized = granted }
        }

        SettingsSection("Look") {
            SettingsRow("HUD style") {
                SettingsChoice(selection: $inlineHUD, options: [false, true]) { Text($0 ? "Inline" : "Default") }
            }
            .onChange(of: inlineHUD) { _, inline in
                guard inline else { return }
                withAnimation(SettingsMotion.reveal) {
                    glow = false
                    enableGradient = false
                }
            }
            SettingsRow("Progress bar style") {
                SettingsChoice(selection: $enableGradient, options: [false, true]) { Text($0 ? "Gradient" : "Hierarchical") }
            }
            SettingsDefaultsToggle("Enable glowing effect", .systemEventIndicatorShadow)
            SettingsDefaultsToggle("Tint progress bar with accent color", .systemEventIndicatorUseAccent)
            SettingsDefaultsToggle("Show percentage", .showClosedNotchHUDPercentage)
        }
        .disabled(!hudReplacement)

        SettingsSection("While the notch is open", badge: "Beta") {
            SettingsDefaultsToggle("Show HUD in open notch", .showOpenNotchHUD)
            SettingsRow("Show percentage in open notch", title: Text("Show percentage")) {
                OpenPercentageSwitch()
            }
            .disabled(!showOpenNotchHUD)
        }
        .disabled(!hudReplacement)
    }

    private struct OpenPercentageSwitch: View {
        @Default(.showOpenNotchHUDPercentage) private var isOn
        var body: some View {
            Toggle(isOn: $isOn) { Text("Show percentage") }
                .settingsSwitch()
        }
    }
}
