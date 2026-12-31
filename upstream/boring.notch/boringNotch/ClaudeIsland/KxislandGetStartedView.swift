//
//  KxislandGetStartedView.swift
//  boringNotch
//
//  kxisland: Settings > Get started. The one place that asks macOS for what
//  kxisland needs: each row shows whether it is allowed, and its button shows
//  the system dialog (or opens the right System Settings page if it was turned
//  down). The first-launch window no longer asks for anything; it ends here.
//  The other pages keep their own buttons.
//

import Combine
import Defaults
import SwiftUI

enum KxislandGetStarted {
    /// Opens the Settings window on this page (from the first-launch window).
    @MainActor static func showWindow() {
        SettingsNavigator.shared.go(to: .start)
        SettingsWindowController.shared.showWindow()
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
    @Default(.showNotHumanFace) private var hasBuddy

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
    /// The settings that go with a row.
    private typealias Place = (page: SettingsPage, sub: SettingsSubpage?)

    var body: some View {
        SettingsSection("Needed for Claude") {
            row(
                mark: setup.isInstalled ? .done : .todo,
                key: "Claude Code hooks",
                detail: setup.isInstalled
                    ? Text("Installed. Permission and question cards, the Claude indicator and the Claude tab work.")
                    : Text("Needed for everything Claude in the notch. Installing edits Claude Code's settings.json (a backup is saved first)."),
                error: setup.lastError,
                action: setup.isInstalled ? nil : ("Install", { setup.install() }),
                more: (.ai, .aiConnection)
            )
            .disabled(!setup.isReady)
            row(
                mark: usageDone ? .done : .todo,
                key: "Claude usage (Keychain)",
                detail: usageDone
                    ? Text("Read. The closed notch and the Usage tab show your quota.")
                    : Text("Click Refresh now and choose Always Allow when macOS asks for Keychain access. Without it, the usage is read through Claude Code instead."),
                action: usageDone ? nil : ("Refresh now", { quota.reloadNow(reason: "get started", userInitiated: true) }),
                more: (.ai, .aiUsage)
            )
        }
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

        SettingsSection("Recommended") {
            permissionRow(
                permissions.accessibility,
                key: "Accessibility",
                detail: Text("Lets the volume and brightness HUD replace the system one, and lets the notch send messages to the Claude app."),
                ask: permissions.requestAccessibility,
                more: (.sound, nil)
            )
            audioRow
            ForEach(KxislandPermissions.players.filter(\.isInstalled)) { player in
                automationRow(player)
            }
        }

        SettingsSection("Optional") {
            if permissions.hasCamera {
                permissionRow(
                    permissions.camera,
                    key: "Camera",
                    detail: Text("For the mirror in the notch. Nothing is recorded."),
                    ask: permissions.requestCamera,
                    more: (.look, nil)
                )
            }
            permissionRow(
                permissions.calendar,
                key: "Calendar",
                detail: Text("Shows your upcoming events in the notch."),
                ask: permissions.requestCalendar,
                more: (.calendar, nil)
            )
            permissionRow(
                permissions.reminders,
                key: "Reminders",
                detail: Text("Your to-do list on the Home tab, and reminders next to the events."),
                ask: permissions.requestReminders,
                more: (.calendar, nil)
            )
            permissionRow(
                location.servicesEnabled ? permissions.location : .denied,
                key: "Location",
                detail: location.servicesEnabled
                    ? Text("Weather for where you are. Only coordinates rounded to about 1 km leave this Mac. You can pick a city in Weather instead.")
                    : Text("Location Services is off in System Settings."),
                ask: permissions.requestLocation,
                more: (.weather, .weatherPlace)
            )
            permissionRow(
                permissions.bluetooth,
                key: "Bluetooth",
                detail: devices.devices.isEmpty
                    ? Text("Reads the battery of the iPhone or AirPods you add in Devices.")
                    : Text("Reads the battery of the iPhone or AirPods you add in Devices.") + Text(verbatim: " · ") + Text("\(devices.devices.count) added"),
                ask: permissions.requestBluetooth,
                more: (.battery, .batteryDevices)
            )
            if codexSetup.isInstalled, codexSetup.isIgnoredByCodex {
                row(
                    mark: .todo,
                    key: "Codex hooks",
                    detail: Text("Codex does not run kxisland's hooks, so its sessions do not show up in the notch. Hooks are probably turned off in Codex (hooks = false in config.toml). Reinstall the hooks to turn them on."),
                    error: codexSetup.lastError,
                    action: ("Reinstall hooks", { Task { await codexSetup.install() } }),
                    more: (.ai, .aiConnection)
                )
                .disabled(codexSetup.isInstalling || !codexSetup.isReady)
            } else if codexSetup.isCodexPresent {
                row(
                    mark: codexSetup.isInstalled ? .done : .optional,
                    key: "Codex hooks",
                    detail: codexSetup.isInstalled ? Text("Installed.") : Text("Shows Codex sessions and cards in the notch too."),
                    error: codexSetup.lastError,
                    action: codexSetup.isInstalled ? nil : ("Install", { Task { await codexSetup.install() } }),
                    more: (.ai, .aiConnection)
                )
                .disabled(codexSetup.isInstalling || !codexSetup.isReady)
            }
            row(
                mark: phone.isEnabled ? .done : .optional,
                key: "Phone second screen",
                detail: phone.isEnabled
                    ? Text("On.")
                    : Text("Turn it on in Phone. The first time, macOS may ask whether to accept incoming connections: allow it, or the phone can't connect."),
                action: nil,
                more: (.phone, nil)
            )
            row(
                mark: hasBuddy ? .done : .optional,
                key: "Notch buddy",
                detail: Text("Stands beside the camera. Now and then it does something: blows a bubble, goes fishing, hangs its tongue out of the notch."),
                action: hasBuddy ? nil : ("Turn on", { hasBuddy = true }),
                more: (.look, nil)
            )
        }
    }

    // MARK: Rows

    @ViewBuilder
    private var audioRow: some View {
        if case .unsupported = rhythm.status {
            row(
                mark: .unavailable,
                key: "System audio recording",
                detail: Text(verbatim: rhythm.status.settingsText),
                action: nil
            )
        } else if permissions.audioCapture == .unknown {
            // The status call is missing on this macOS: go by what the bars report.
            row(
                mark: rhythm.status.followsMusic ? .done : .optional,
                key: "System audio recording",
                detail: Text(verbatim: rhythm.status.settingsText),
                action: rhythm.status.followsMusic ? nil : ("Open System Settings", { KxislandPermissions.openPrivacy("Privacy_ScreenCapture") })
            )
        } else {
            permissionRow(
                permissions.audioCapture,
                key: "System audio recording",
                detail: Text("Lets the audio bars follow the music. Only the music app's sound is read; nothing is recorded or saved."),
                ask: permissions.requestAudioCapture,
                more: (.music, .musicLook)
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
            key: "Control \(player.name)",
            title: Text("Control \(player.name)"),
            detail: detail,
            ask: busy ? nil : { permissions.requestAutomation(player) },
            more: (.music, .musicPlayback)
        )
    }

    private func permissionRow(
        _ state: KxislandPermissionState,
        key: String,
        title: Text? = nil,
        detail: Text,
        ask: (() -> Void)?,
        more: Place? = nil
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
            note = Text("Not allowed: turn on kxisland in System Settings.")
            action = ask.map { ("Open System Settings", $0) }
        case .unknown:
            mark = .unavailable
            action = nil
        }
        return row(mark: mark, key: key, title: title, detail: detail, note: note, action: action, more: more)
    }

    private var usageDone: Bool {
        switch quota.accountStatus {
        case .ok, .viaClaudeCode, .viaClaudeCodeRateLimited: return true
        default: return quota.snapshot != nil
        }
    }

    /// What is done shrinks to one line, so what is left stands out.
    private func row(mark: Mark, key: String, title: Text? = nil, detail: Text, note: Text? = nil, error: String? = nil, action: Action?, more: Place? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol(mark))
                .font(.system(size: 14))
                .foregroundStyle(colour(mark))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                (title ?? Text(LocalizedStringKey(key)))
                    .font(.system(size: 13))
                if mark != .done {
                    detail
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let note {
                    note
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let error {
                    Text(verbatim: error)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if let action {
                Button(action.title, action: action.run)
                    .controlSize(.small)
            }
            if let more {
                Button {
                    SettingsNavigator.shared.go(to: more.page, sub: more.sub)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Text(LocalizedStringKey(more.page.title)))
                .accessibilityLabel(Text(LocalizedStringKey(more.page.title)))
            }
        }
        .padding(.vertical, 9)
        .help(mark == .done ? detail : Text(verbatim: ""))
        .animation(SettingsMotion.reveal, value: mark)
        .settingsAnchor(key)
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
