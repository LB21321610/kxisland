//
//  KxislandGetStartedView.swift
//  boringNotch
//
//  kxisland: Settings > Get started. The one place that asks macOS for what
//  kxisland needs: each row shows whether it is allowed, and its button shows
//  the system dialog (or opens the right System Settings page if it was turned
//  down). The first-launch window no longer asks for anything; it ends here.
//  The other panes keep their own buttons.
//

import Combine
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

    /// Opens the Settings window on this page (from the first-launch window).
    @MainActor static func showWindow() {
        SettingsWindowController.shared.showWindow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { open(tab) }
    }
}

struct KxislandGetStartedView: View {
    @ObservedObject private var permissions = KxislandPermissions.shared
    @ObservedObject private var setup = ClaudeHookSetup.shared
    @ObservedObject private var codexSetup = CodexHookSetup.shared
    @ObservedObject private var quota = ClaudeQuotaModel.shared
    @ObservedObject private var rhythm = MusicRhythmController.shared
    @ObservedObject private var devices = DeviceBatteryModel.shared
    @ObservedObject private var weather = WeatherModel.shared
    @ObservedObject private var location = WeatherLocationProvider.shared
    @ObservedObject private var phone = PhoneCompanionModel.shared

    /// Picks up changes made in System Settings while this page is open.
    private let ticker = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    private enum Mark {
        case done
        case todo
        case denied
        case optional
        case unavailable
    }

    private typealias Action = (title: LocalizedStringKey, run: () -> Void)

    var body: some View {
        Form {
            Section {
                Text("Everything kxisland asks macOS for is on this page. Each button shows the macOS dialog; if you turned it down before, it opens the right page in System Settings instead. Nothing is asked until you click.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                row(
                    mark: setup.isInstalled ? .done : .todo,
                    title: "Claude Code hooks",
                    detail: setup.isInstalled
                        ? Text("Installed. Permission and question cards, the Claude indicator and the Claude tab work.")
                        : Text("Needed for everything Claude in the notch. Installing edits ~/.claude/settings.json (a backup is saved first)."),
                    error: setup.lastError,
                    action: setup.isInstalled ? nil : ("Install", { setup.install() }),
                    secondary: ("Open AI", { KxislandGetStarted.open("Claude") })
                )
                row(
                    mark: usageDone ? .done : .todo,
                    title: "Claude usage (Keychain)",
                    detail: usageDone
                        ? Text("Read. The closed notch and the Usage tab show your quota.")
                        : Text("Click Refresh now and choose Always Allow when macOS asks for Keychain access. Without it, the usage is read through Claude Code instead."),
                    action: usageDone ? nil : ("Refresh now", { quota.reloadNow(reason: "get started", userInitiated: true) })
                )
            } header: {
                Text("Needed for Claude")
            }

            Section {
                permissionRow(
                    permissions.accessibility,
                    title: "Accessibility",
                    detail: Text("Lets the volume and brightness HUD replace the system one, and lets the notch send messages to the Claude app."),
                    ask: permissions.requestAccessibility
                )
                audioRow
                ForEach(KxislandPermissions.players.filter(\.isInstalled)) { player in
                    automationRow(player)
                }
            } header: {
                Text("Recommended")
            }

            Section {
                if permissions.hasCamera {
                    permissionRow(
                        permissions.camera,
                        title: "Camera",
                        detail: Text("For the mirror in the notch. Nothing is recorded."),
                        ask: permissions.requestCamera
                    )
                }
                permissionRow(
                    permissions.calendar,
                    title: "Calendar",
                    detail: Text("Shows your upcoming events in the notch."),
                    ask: permissions.requestCalendar
                )
                permissionRow(
                    permissions.reminders,
                    title: "Reminders",
                    detail: Text("Shows your reminders next to the events."),
                    ask: permissions.requestReminders
                )
                permissionRow(
                    location.servicesEnabled ? permissions.location : .denied,
                    title: "Location",
                    detail: location.servicesEnabled
                        ? Text("Weather for where you are. Only coordinates rounded to about 1 km leave this Mac. You can pick a city in Weather instead.")
                        : Text("Location Services is off in System Settings."),
                    ask: permissions.requestLocation,
                    secondary: ("Open Weather", { KxislandGetStarted.open("Weather") })
                )
                permissionRow(
                    permissions.bluetooth,
                    title: "Bluetooth",
                    detail: devices.devices.isEmpty
                        ? Text("Reads the battery of the iPhone or AirPods you add in Devices.")
                        : Text("Reads the battery of the iPhone or AirPods you add in Devices.") + Text(verbatim: " · ") + Text("\(devices.devices.count) added"),
                    ask: permissions.requestBluetooth,
                    secondary: ("Open Devices", { KxislandGetStarted.open("Devices") })
                )
                if codexSetup.isCodexPresent {
                    row(
                        mark: codexSetup.isInstalled ? .done : .optional,
                        title: "Codex hooks",
                        detail: codexSetup.isInstalled ? Text("Installed.") : Text("Shows Codex sessions and cards in the notch too."),
                        error: codexSetup.lastError,
                        action: codexSetup.isInstalled ? nil : ("Install", { codexSetup.install() }),
                        secondary: ("Open AI", { KxislandGetStarted.open("Claude") })
                    )
                }
                row(
                    mark: phone.isEnabled ? .done : .optional,
                    title: "Phone second screen",
                    detail: phone.isEnabled
                        ? Text("On.")
                        : Text("Turn it on in Phone. The first time, macOS may ask whether to accept incoming connections: allow it, or the phone can't connect."),
                    action: nil,
                    secondary: ("Open Phone", { KxislandGetStarted.open("Phone") })
                )
            } header: {
                Text("Optional")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Get started")
        .onAppear {
            setup.refresh()
            codexSetup.refresh()
            permissions.refresh()
        }
        .onReceive(ticker) { _ in permissions.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissions.refresh()
        }
        .onChange(of: location.authorization) { permissions.refresh() }
    }

    // MARK: Rows

    @ViewBuilder
    private var audioRow: some View {
        if case .unsupported = rhythm.status {
            row(
                mark: .unavailable,
                title: "System audio recording",
                detail: Text(verbatim: rhythm.status.settingsText),
                action: nil
            )
        } else if permissions.audioCapture == .unknown {
            // The status call is missing on this macOS: go by what the bars report.
            row(
                mark: rhythm.status.followsMusic ? .done : .optional,
                title: "System audio recording",
                detail: Text(verbatim: rhythm.status.settingsText),
                action: rhythm.status.followsMusic ? nil : ("Open System Settings", { KxislandPermissions.openPrivacy("Privacy_ScreenCapture") })
            )
        } else {
            permissionRow(
                permissions.audioCapture,
                title: "System audio recording",
                detail: Text("Lets the audio bars follow the music. Only the music app's sound is read; nothing is recorded or saved."),
                ask: permissions.requestAudioCapture
            )
        }
    }

    private func automationRow(_ player: KxislandPermissions.Player) -> some View {
        let state = permissions.automation[player.bundleID] ?? .unknown
        let busy = permissions.busy.contains(player.bundleID)
        let detail = state == .appNotRunning
            ? Text(String(format: L("Play, pause, volume and lyrics for %@. It opens in the background first so macOS can ask."), player.name))
            : Text(String(format: L("Play, pause, volume and lyrics for %@."), player.name))
        return permissionRow(
            state == .appNotRunning || state == .unknown ? .notAsked : state,
            title: "Control \(player.name)",
            detail: detail,
            ask: busy ? nil : { permissions.requestAutomation(player) }
        )
    }

    private func permissionRow(
        _ state: KxislandPermissionState,
        title: LocalizedStringKey,
        detail: Text,
        ask: (() -> Void)?,
        secondary: Action? = nil
    ) -> some View {
        let mark: Mark
        let action: Action?
        var note: Text?
        switch state {
        case .granted:
            mark = .done
            action = nil
        case .notAsked, .appNotRunning:
            mark = .optional
            action = ask.map { ("Allow…", $0) }
        case .denied:
            mark = .denied
            note = Text("Not allowed: turn on Boring Notch in System Settings.")
            action = ask.map { ("Open System Settings", $0) }
        case .unknown:
            mark = .unavailable
            action = nil
        }
        return row(mark: mark, title: title, detail: detail, note: note, action: action, secondary: secondary)
    }

    private var usageDone: Bool {
        switch quota.accountStatus {
        case .ok, .viaClaudeCode, .viaClaudeCodeRateLimited: return true
        default: return quota.snapshot != nil
        }
    }

    @ViewBuilder
    private func row(mark: Mark, title: LocalizedStringKey, detail: Text, note: Text? = nil, error: String? = nil, action: Action?, secondary: Action? = nil) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol(mark))
                .font(.system(size: 16))
                .foregroundStyle(colour(mark))
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                detail
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let note {
                    note
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let error {
                    Text(verbatim: error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                if let action {
                    Button(action.title, action: action.run)
                        .controlSize(.small)
                }
                if let secondary {
                    Button(secondary.title, action: secondary.run)
                        .buttonStyle(.link)
                        .controlSize(.small)
                        .font(.caption)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func symbol(_ mark: Mark) -> String {
        switch mark {
        case .done: return "checkmark.circle.fill"
        case .todo: return "exclamationmark.circle.fill"
        case .denied: return "xmark.circle.fill"
        case .optional: return "circle.dashed"
        case .unavailable: return "minus.circle"
        }
    }

    private func colour(_ mark: Mark) -> Color {
        switch mark {
        case .done: return .green
        case .todo, .denied: return .orange
        case .optional, .unavailable: return .secondary
        }
    }
}
