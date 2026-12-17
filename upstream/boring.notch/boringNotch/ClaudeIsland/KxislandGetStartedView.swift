//
//  KxislandGetStartedView.swift
//  boringNotch
//
//  kxisland: Settings > Get started. One list of what kxisland needs set up,
//  whether each is done, and a button to the place that does it. Nothing is
//  installed or allowed from this page itself, except "Refresh now" for the
//  usage (which asks for Keychain access the same way Settings > AI does).
//

import SwiftUI

enum KxislandGetStarted {
    static let tab = "Get started"

    /// Settings opens here until the Claude hooks are installed.
    @MainActor static var initialTab: String {
        ClaudeHookSetup.shared.isInstalled ? "General" : tab
    }

    static func open(_ tab: String) {
        NotificationCenter.default.post(name: NSNotification.Name("kxisland.selectSettingsTab"), object: tab)
    }
}

struct KxislandGetStartedView: View {
    @ObservedObject private var setup = ClaudeHookSetup.shared
    @ObservedObject private var codexSetup = CodexHookSetup.shared
    @ObservedObject private var quota = ClaudeQuotaModel.shared
    @ObservedObject private var rhythm = MusicRhythmController.shared
    @ObservedObject private var devices = DeviceBatteryModel.shared
    @ObservedObject private var weather = WeatherModel.shared

    private enum State {
        case done
        case todo
        case optional
        case unavailable
    }

    var body: some View {
        Form {
            Section {
                row(
                    state: setup.isInstalled ? .done : .todo,
                    title: "Claude Code hooks",
                    detail: setup.isInstalled
                        ? Text("Installed. Permission and question cards, the Claude indicator and the Claude tab work.")
                        : Text("Needed for everything Claude in the notch. Installing edits ~/.claude/settings.json (a backup is saved first)."),
                    action: setup.isInstalled ? nil : ("Set up in AI", { KxislandGetStarted.open("Claude") })
                )
                row(
                    state: usageDone ? .done : .todo,
                    title: "Claude usage",
                    detail: usageDone
                        ? Text("Read. The closed notch and the Usage tab show your quota.")
                        : Text("Click Refresh now and choose Always Allow when macOS asks for Keychain access. Without it, the usage is read through Claude Code instead."),
                    action: usageDone ? nil : ("Refresh now", { quota.reloadNow(reason: "get started", userInitiated: true) })
                )
            }

            Section {
                row(
                    state: !codexSetup.isCodexPresent ? .unavailable : codexSetup.isInstalled ? .done : .optional,
                    title: "Codex hooks",
                    detail: !codexSetup.isCodexPresent
                        ? Text("Codex is not used on this Mac. Skip this.")
                        : codexSetup.isInstalled ? Text("Installed.") : Text("Shows Codex sessions and cards in the notch too."),
                    action: codexSetup.isCodexPresent && !codexSetup.isInstalled ? ("Set up in AI", { KxislandGetStarted.open("Claude") }) : nil
                )
                row(
                    state: rhythmState,
                    title: "Audio bars follow the music",
                    detail: Text(verbatim: rhythm.status.settingsText),
                    action: { if case .silent = rhythm.status { return ("Open Privacy Settings…", openAudioPrivacy) }; return nil }()
                )
                row(
                    state: devices.devices.isEmpty ? .optional : .done,
                    title: "Device battery",
                    detail: devices.devices.isEmpty
                        ? Text("Add your iPhone or AirPods to see their battery in the notch.")
                        : Text("\(devices.devices.count) added"),
                    action: ("Open Devices", { KxislandGetStarted.open("Devices") })
                )
                row(
                    state: weatherDone ? .done : .optional,
                    title: "Weather",
                    detail: weatherDone ? Text(verbatim: weather.placeName ?? "") : Text("Pick a city, or use your current location, for the Weather tab."),
                    action: ("Open Weather", { KxislandGetStarted.open("Weather") })
                )
            } header: {
                Text("Optional")
            } footer: {
                Text("This page only shows what is set up. Each button goes to the place that changes it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Get started")
        .onAppear {
            setup.refresh()
            codexSetup.refresh()
        }
    }

    private var usageDone: Bool {
        switch quota.accountStatus {
        case .ok, .viaClaudeCode, .viaClaudeCodeRateLimited: return true
        default: return quota.snapshot != nil
        }
    }

    private var weatherDone: Bool {
        weather.city != nil || weather.useLocation
    }

    private var rhythmState: State {
        switch rhythm.status {
        case .live: return .done
        case .unsupported: return .unavailable
        default: return .optional
        }
    }

    private func openAudioPrivacy() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    @ViewBuilder
    private func row(state: State, title: LocalizedStringKey, detail: Text, action: (LocalizedStringKey, () -> Void)?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol(state))
                .font(.system(size: 16))
                .foregroundStyle(colour(state))
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                detail
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let action {
                Button(action.0, action: action.1)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 2)
    }

    private func symbol(_ state: State) -> String {
        switch state {
        case .done: return "checkmark.circle.fill"
        case .todo: return "exclamationmark.circle.fill"
        case .optional: return "circle.dashed"
        case .unavailable: return "minus.circle"
        }
    }

    private func colour(_ state: State) -> Color {
        switch state {
        case .done: return .green
        case .todo: return .orange
        case .optional, .unavailable: return .secondary
        }
    }
}
