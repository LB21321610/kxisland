//
//  SettingsPagesNotch.swift
//  boringNotch
//
//  kxisland: Settings pages about the notch and the app itself:
//  Behaviour, Appearance, General, About.
//

import AVFoundation
import Defaults
import KeyboardShortcuts
import LaunchAtLogin
import Sparkle
import SwiftUI

// MARK: - Behaviour

struct BehaviourSettings: View {
    @ObservedObject private var coordinator = BoringViewCoordinator.shared
    @Default(.minimumHoverDuration) private var minimumHoverDuration
    @Default(.enableGestures) private var enableGestures
    @Default(.openNotchOnHover) private var openNotchOnHover
    @Default(.gestureSensitivity) private var gestureSensitivity
    @Default(.showOnAllDisplays) private var showOnAllDisplays
    @Default(.hideNotchOption) private var hideNotchOption
    @State private var screens = Self.currentScreens

    private static var currentScreens: [(uuid: String, name: String)] {
        NSScreen.screens.compactMap { screen in
            screen.displayUUID.map { ($0, screen.localizedName) }
        }
    }

    var body: some View {
        SettingsSection("Opening the notch") {
            SettingsDefaultsToggle("Open notch on hover", .openNotchOnHover) { on in
                // Without hover, a swipe is the only way in.
                if !on { enableGestures = true }
            }
            if openNotchOnHover {
                SettingsRow("Hover delay") {
                    SettingsSlider(value: $minimumHoverDuration, range: 0...1, step: 0.1, label: "Hover delay",
                                   text: Text("\(minimumHoverDuration, specifier: "%.1f")s"))
                }
                .onChange(of: minimumHoverDuration) {
                    NotificationCenter.default.post(name: Notification.Name.notchHeightChanged, object: nil)
                }
            }
            SettingsDefaultsToggle("Extend hover area", .extendHoverArea)
            SettingsDefaultsToggle("Enable haptic feedback", .enableHaptics)
            SettingsToggle("Remember last tab", isOn: $coordinator.openLastTabByDefault)
        }

        SettingsSection("Gesture control", badge: "Beta", info: "Two-finger swipe up on notch to close, two-finger swipe down on notch to open when **Open notch on hover** option is disabled") {
            SettingsDefaultsToggle("Enable gestures", .enableGestures)
                .disabled(!openNotchOnHover)
            if enableGestures {
                SettingsDefaultsToggle("Close gesture", .closeGestureEnabled)
                SettingsRow("Gesture sensitivity") {
                    SettingsChoice(selection: $gestureSensitivity, options: [300, 200, 100]) { value in
                        Text(value == 100 ? "High" : value == 200 ? "Medium" : "Low")
                    }
                }
                SettingsToggle("Change media with horizontal gestures", isOn: .constant(false), badge: "Coming soon")
                    .disabled(true)
            }
        }

        SettingsSection("Keyboard shortcuts") {
            SettingsRow("Toggle Notch Open:", title: Text("Open or close the notch")) {
                KeyboardShortcuts.Recorder(for: .toggleNotchOpen)
            }
            SettingsRow("Toggle Sneak Peek:", title: Text("Show the current song"),
                        detail: Text("Sneak Peek shows the media title and artist under the notch for a few seconds.")) {
                KeyboardShortcuts.Recorder(for: .toggleSneakPeek)
            }
        }

        SettingsSection("Displays") {
            SettingsDefaultsToggle("Show on all displays", .showOnAllDisplays) { _ in
                NotificationCenter.default.post(name: Notification.Name.showOnAllDisplaysChanged, object: nil)
            }
            SettingsRow("Preferred display") {
                SettingsMenu(label: "Preferred display", selection: $coordinator.preferredScreenUUID) {
                    ForEach(screens, id: \.uuid) { screen in
                        Text(screen.name).tag(screen.uuid as String?)
                    }
                }
            }
            .disabled(showOnAllDisplays)
            SettingsDefaultsToggle("Automatically switch displays", .automaticallySwitchDisplay) { _ in
                NotificationCenter.default.post(name: Notification.Name.automaticallySwitchDisplayChanged, object: nil)
            }
            .disabled(showOnAllDisplays)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = Self.currentScreens
        }

        SettingsSection("When to stay out of the way") {
            SettingsRow("Full screen behavior", badge: "Beta") {
                SettingsMenu(label: "Full screen behavior", selection: $hideNotchOption) {
                    Text("Hide for all apps").tag(HideNotchOption.always)
                    Text("Hide for media app only").tag(HideNotchOption.nowPlayingOnly)
                    Text("Never hide").tag(HideNotchOption.never)
                }
            }
            SettingsDefaultsToggle("Show notch on lock screen", .showOnLockScreen)
            SettingsDefaultsToggle("Hide from screen recording", .hideFromScreenRecording)
        }
    }
}

// MARK: - Appearance

/// Plays any act at the top of the window, without waiting for rain.
private struct BuddyActPicker: View {
    @ObservedObject private var preview = NotchBuddyPreview.shared
    @ObservedObject private var skins = BuddySkinStore.shared // each has its own acts

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(NotchBuddyPreview.kinds, id: \.titleKey) { kind in
                    Menu(LocalizedStringKey(kind.titleKey)) {
                        ForEach(kind.acts, id: \.self) { act in
                            Button(LocalizedStringKey(skins.worn.title(of: act))) { preview.play(act) }
                        }
                    }
                }
            } label: {
                Text(LocalizedStringKey(preview.shown.map(skins.worn.title) ?? "Choose an act"))
            }
            .fixedSize()
            Button("buddy.next") { preview.playNext() }
        }
        .controlSize(.small)
    }
}

struct LookSettings: View {
    @Default(.mirrorShape) private var mirrorShape
    @Default(.nonNotchHeight) private var nonNotchHeight
    @Default(.nonNotchHeightMode) private var nonNotchHeightMode
    @Default(.notchHeight) private var notchHeight
    @Default(.notchHeightMode) private var notchHeightMode
    @Default(.showNotHumanFace) private var hasBuddy
    @AppStorage(NotchBuddySettings.followsKey) private var buddyFollows = true
    @AppStorage(NotchBuddySettings.reactsKey) private var buddyReacts = true
    @AppStorage(NotchBuddySettings.staysKey) private var buddyStays = true
    @ObservedObject private var medals = BuddyMedalStore.shared
    @ObservedObject private var skins = BuddySkinStore.shared
    @ObservedObject private var outfit = BuddyOutfitStore.shared
    @State private var hasCamera = true

    var body: some View {
        SettingsSection("Notch buddy", badge: medals.hasUnseen || (hasBuddy && (skins.hasUnseen || (outfit.hasUnseen && !skins.worn.pieces.isEmpty))) ? "New" : nil) {
            SettingsDefaultsToggle("Show the notch buddy", .showNotHumanFace, detail: "Stands beside the camera. Now and then it does something: blows a bubble, goes fishing, hangs its tongue out of the notch.") { on in
                if on { NotchBuddyPreview.shared.play(.dangle) }
            }
            if hasBuddy {
                SettingsToggle("Stays while music plays and Claude works", isOn: $buddyStays, detail: "Takes the place of the audio bars and the running dots. Dances in headphones, hits the keys each time Claude does something, and waits along when a command takes long.")
                SettingsToggle("Eyes follow the pointer", isOn: $buddyFollows, detail: "Up close it goes cross-eyed. Draw quick circles and it gets dizzy.")
                SettingsToggle("Reacts to the weather, the time and your Mac", isOn: $buddyReacts, detail: "Puts up its umbrella when rain is due within two hours, has coffee in the morning, falls asleep when you are away and runs out of battery when your Mac does. The weather is for the city or location set on the Weather page.")
            }
            SettingsRow("Buddy preview", title: Text("Preview"), detail: Text("When Claude finishes and its line slides out under the camera, the buddy celebrates, also while music plays.")) {
                BuddyActPicker()
            }
            if hasBuddy {
                BuddySkinShop()
                BuddyDressing()
            }
            if hasBuddy || medals.showsBoard {
                BuddyMedalBoard()
            }
        }

        TopRowSettings(hasCamera: hasCamera)

        AccentColourSection()

        SettingsSection("Notch sizing") {
            SettingsRow("Notch height on notch displays") {
                SettingsMenu(label: "Notch height on notch displays", selection: $notchHeightMode) {
                    Text("Match real notch height").tag(WindowHeightMode.matchRealNotchSize)
                    Text("Match menu bar height").tag(WindowHeightMode.matchMenuBar)
                    Text("Custom height").tag(WindowHeightMode.custom)
                }
            }
            .onChange(of: notchHeightMode) {
                switch notchHeightMode {
                case .matchRealNotchSize: notchHeight = 38
                case .matchMenuBar: notchHeight = 44
                case .custom: notchHeight = 38
                }
                Self.heightChanged()
            }
            if notchHeightMode == .custom {
                SettingsRow("Custom height") {
                    SettingsSlider(value: $notchHeight, range: 15...45, step: 1, label: "Custom height",
                                   text: Text(verbatim: "\(Int(notchHeight)) pt"))
                }
                .onChange(of: notchHeight) { Self.heightChanged() }
            }
            SettingsRow("Notch height on non-notch displays") {
                SettingsMenu(label: "Notch height on non-notch displays", selection: $nonNotchHeightMode) {
                    Text("Match menubar height").tag(WindowHeightMode.matchMenuBar)
                    Text("Match real notch height").tag(WindowHeightMode.matchRealNotchSize)
                    Text("Custom height").tag(WindowHeightMode.custom)
                }
            }
            .onChange(of: nonNotchHeightMode) {
                switch nonNotchHeightMode {
                case .matchMenuBar: nonNotchHeight = 24
                case .matchRealNotchSize: nonNotchHeight = 32
                case .custom: nonNotchHeight = 32
                }
                Self.heightChanged()
            }
            if nonNotchHeightMode == .custom {
                SettingsRow("Custom height (non-notch)", title: Text("Custom height")) {
                    SettingsSlider(value: $nonNotchHeight, range: 0...40, step: 1, label: "Custom height",
                                   text: Text(verbatim: "\(Int(nonNotchHeight)) pt"))
                }
                .onChange(of: nonNotchHeight) { Self.heightChanged() }
            }
        }

        SettingsSection("Open notch window") {
            SettingsDefaultsToggle("Show settings icon in notch", .settingsIconInNotch)
            SettingsDefaultsToggle("Enable window shadow", .enableShadow)
            SettingsDefaultsToggle("Corner radius scaling", .cornerRadiusScaling)
            SettingsDefaultsToggle("Hide title bar", .hideTitleBar)
        }

        SettingsSection("Mirror") {
            SettingsDefaultsToggle("Enable boring mirror", .showMirror, detail: "Shows you through the camera in the open notch.")
                .disabled(!hasCamera)
            SettingsRow("Mirror shape") {
                SettingsChoice(selection: $mirrorShape, options: [.circle, .rectangle]) { shape in
                    Text(shape == .circle ? "Circle" : "Square")
                }
            }
        }
        .onAppear { hasCamera = AVCaptureDevice.default(for: .video) != nil }

        SettingsSection("Settings window") {
            SettingsRow("Preview background", detail: "The picture at the top of this window is your desktop wallpaper.",
                        info: "Changed your wallpaper, or moved to another desktop, while this window was open? Refresh shows the one on the current desktop. If it is a plain colour, you see the macOS default instead.") {
                Button("Refresh") { StageWallpaperRefresh.shared.request() }
            }
        }

        SettingsSection("App icon", badge: "Coming soon") {
            HStack(spacing: 12) {
                Image("logo2")
                    .resizable()
                    .frame(width: 48, height: 48)
                Text("Default")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.vertical, 8)
        }
    }

    private static func heightChanged() {
        NotificationCenter.default.post(name: Notification.Name.notchHeightChanged, object: nil)
    }
}

private struct AccentColourSection: View {
    @Default(.useCustomAccentColor) private var useCustomAccentColor
    @Default(.customAccentColorData) private var customAccentColorData

    /// The macOS accent colours.
    private enum Preset: String, CaseIterable, Identifiable {
        case blue = "Blue"
        case purple = "Purple"
        case pink = "Pink"
        case red = "Red"
        case orange = "Orange"
        case yellow = "Yellow"
        case green = "Green"
        case graphite = "Graphite"

        var id: String { rawValue }

        var colour: NSColor {
            switch self {
            case .blue: return NSColor(srgbRed: 0.0, green: 0.478, blue: 1.0, alpha: 1)
            case .purple: return NSColor(srgbRed: 0.686, green: 0.322, blue: 0.871, alpha: 1)
            case .pink: return NSColor(srgbRed: 1.0, green: 0.176, blue: 0.333, alpha: 1)
            case .red: return NSColor(srgbRed: 1.0, green: 0.271, blue: 0.227, alpha: 1)
            case .orange: return NSColor(srgbRed: 1.0, green: 0.584, blue: 0.0, alpha: 1)
            case .yellow: return NSColor(srgbRed: 1.0, green: 0.8, blue: 0.0, alpha: 1)
            case .green: return NSColor(srgbRed: 0.4, green: 0.824, blue: 0.176, alpha: 1)
            case .graphite: return NSColor(srgbRed: 0.557, green: 0.557, blue: 0.576, alpha: 1)
            }
        }
    }

    private var custom: NSColor? {
        customAccentColorData.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: $0) }
    }

    private var preset: Preset? {
        custom.flatMap { colour in Preset.allCases.first { Self.same($0.colour, colour) } }
    }

    var body: some View {
        SettingsSection("Colour") {
            SettingsRow("Accent color", detail: useCustomAccentColor ? nil : "Your macOS system accent color") {
                SettingsChoice(selection: $useCustomAccentColor, options: [false, true]) { custom in
                    Text(custom ? "Custom" : "System")
                }
            }
            if useCustomAccentColor {
                HStack(spacing: 10) {
                    ForEach(Preset.allCases) { option in
                        swatch(option)
                    }
                    Spacer(minLength: 8)
                    Text("Pick a Color")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    ColorPicker(selection: Binding(
                        get: { custom.map { Color(nsColor: $0) } ?? .accentColor },
                        set: { save(NSColor($0)) }
                    ), supportsOpacity: false) { Text("Pick a Color") }
                        .labelsHidden()
                }
                .padding(.vertical, 11)
            }
        }
        .onChange(of: useCustomAccentColor) { Self.accentChanged() }
    }

    private func swatch(_ option: Preset) -> some View {
        let isSelected = preset == option
        return Button {
            withAnimation(SettingsMotion.select) { save(option.colour) }
        } label: {
            Circle()
                .fill(Color(nsColor: option.colour))
                .frame(width: 20, height: 20)
                .padding(3)
                .overlay(Circle().strokeBorder(Color(nsColor: option.colour), lineWidth: 1.5).opacity(isSelected ? 1 : 0))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(Text(LocalizedStringKey(option.rawValue)))
        .accessibilityLabel(Text(LocalizedStringKey(option.rawValue)))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func save(_ colour: NSColor) {
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: colour, requiringSecureCoding: false) else { return }
        customAccentColorData = data
        Self.accentChanged()
    }

    private static func accentChanged() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Notification.Name("AccentColorChanged"), object: nil)
        }
    }

    private static func same(_ a: NSColor, _ b: NSColor) -> Bool {
        let a = a.usingColorSpace(.sRGB) ?? a
        let b = b.usingColorSpace(.sRGB) ?? b
        return abs(a.redComponent - b.redComponent) < 0.01
            && abs(a.greenComponent - b.greenComponent) < 0.01
            && abs(a.blueComponent - b.blueComponent) < 0.01
    }
}

// MARK: - General

struct AppSettings: View {
    @State private var language = AppLanguage.current

    var body: some View {
        SettingsSection {
            SettingsRow("Interface language", detail: "The app restarts to switch language, then reopens Settings.") {
                SettingsChoice(selection: $language, options: AppLanguage.allCases) { Text(verbatim: $0.nativeName) }
            }
            .onChange(of: language) { _, language in AppLanguage.switchTo(language) }
            SettingsRow("Launch at login") {
                LaunchAtLogin.Toggle { Text("Launch at login") }
                    .settingsSwitch()
            }
            SettingsDefaultsToggle("Show menu bar icon", .menubarIcon, detail: "Settings also open from the gear in the open notch.")
        }
        SettingsSection {
            SettingsRow("Quit app", title: Text("Quit kxisland"), detail: Text("The notch goes back to being just a notch until you open the app again.")) {
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
    }
}

// MARK: - About

struct AboutSettings: View {
    let updater: SPUUpdater?
    @State private var showsBuild = false

    private struct Repository: Identifiable {
        let name: String
        let detail: LocalizedStringKey
        let url: URL
        var id: String { name }
    }

    private let repositories: [Repository] = [
        Repository(name: "kxisland", detail: "This app",
                   url: URL(string: "https://github.com/LB21321610/kxisland")!),
        Repository(name: "Boring Notch", detail: "Notch, music, calendar, shelf, HUD",
                   url: URL(string: "https://github.com/TheBoredTeam/boring.notch")!),
        Repository(name: "Open Island", detail: "Claude Code hooks and cards",
                   url: URL(string: "https://github.com/Octane0411/open-vibe-island")!),
    ]

    /// Features made for kxisland itself: neither Boring Notch nor Open Island has them.
    private let features: [LocalizedStringKey] = [
        "Claude status in the closed notch, on the corner of the album art while music plays",
        "Claude and Codex quota in the closed notch, as numbers or bars; once used up, the time until it resets",
        "Usage tab: limits and reset times, extra usage, estimated Claude Code cost, and when the 5-hour quota runs out at the current pace",
        "Usage alerts at 80% and 95%, a sound when a quota runs out, and a line when the 5-hour quota resets",
        "Quota record: keeps your Claude quota history and suggests whether your plan fits",
        "Click a session in the Claude tab to read its latest messages",
        "One line under the camera when a task finishes, instead of opening the notch",
        "Audio bars that follow the music that is playing (macOS 14.2 or later)",
        "Album art that tilts toward the pointer",
        "Weather tab: now, the next 8 hours and the next 5 days",
        "Weather alerts under the camera, from the forecast and from official alerts in Canada and the US",
        "Scores: a tab for the leagues and teams you follow, the score in the closed notch, and score alerts",
        "Phone second screen: clock, usage, weather and music on a phone on the same Wi-Fi",
        "iPhone and Bluetooth device battery, with a notice when a device connects or runs low",
        "Choose the tabs and icons at the top of the open notch, and reorder the tabs",
        "Redesigned Settings window with search and a live notch preview",
        "An opening for the first launch: the notch wakes up and pulls the welcome window out with its tongue",
        "Get started page: hooks and every permission in one place",
        "Automatic updates from this project's GitHub Releases",
        "Chinese / English interface",
    ]

    /// "kx.8" from "2.7.3-kx.8"; builds without a kx suffix (Debug) show the app name.
    private var releaseName: String {
        let version = Bundle.main.releaseVersionNumber ?? ""
        if let range = version.range(of: "-kx.") { return "kx." + version[range.upperBound...] }
        return "kxisland"
    }

    var body: some View {
        SettingsSection {
            SettingsValue(key: "Release name", value: Text(verbatim: releaseName))
            SettingsRow("Version") {
                Text(verbatim: (Bundle.main.releaseVersionNumber ?? "") + (showsBuild ? " (\(Bundle.main.buildVersionNumber ?? ""))" : ""))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
                    .onTapGesture { withAnimation(SettingsMotion.reveal) { showsBuild.toggle() } }
                    .help(Text("Click to show the build number"))
            }
        }

        if let updater { UpdaterSettingsView(updater: updater) }

        SettingsSection("About this version") {
            SettingsNote("Made with Claude. It combines Boring Notch and Open Island into one notch app: music, calendar, shelf and HUD come from Boring Notch; the Claude permission, question and finished cards come from Open Island.")
            ForEach(repositories) { repository in
                Button { NSWorkspace.shared.open(repository.url) } label: {
                    HStack(spacing: 10) {
                        Image("Github").renderingMode(.template).resizable().aspectRatio(contentMode: .fit).frame(width: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: repository.name).font(.system(size: 13))
                            Text(repository.detail).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "arrow.up.forward").font(.system(size: 10)).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(repository.url.absoluteString)
            }
            SettingsNote("All three are GPL-3.0. Click a repository to open it on GitHub.")
        }

        SettingsSection("New features I made") {
            ForEach(features.indices, id: \.self) { index in
                Text(features[index])
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            }
        }
    }
}
