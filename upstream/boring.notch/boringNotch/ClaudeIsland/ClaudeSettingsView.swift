//
//  ClaudeSettingsView.swift
//  boringNotch
//
//  kxisland: Settings > AI (Claude Code and Codex): Connection, In the notch,
//  Usage and Alerts.
//

import OpenIslandCore
import SwiftUI

struct ClaudeSettingsView: View {
    let tab: SettingsSubpage
    @ObservedObject private var setup = ClaudeHookSetup.shared
    @ObservedObject private var codexSetup = CodexHookSetup.shared
    @State private var confirmCodexInstall = false
    @ObservedObject private var workBuddySetup = WorkBuddyHookSetup.shared
    @State private var confirmWorkBuddyInstall = false
    @AppStorage(ClaudeQuotaSettings.useCodexAccountKey) private var useCodexAccount = true
    @AppStorage(ClaudeQuotaSettings.planKey) private var claudePlan: ClaudePlanChoice = .auto
    @ObservedObject private var model = ClaudeIslandModel.shared
    @State private var confirmInstall = false
    @AppStorage(ClaudeLiveActivitySettings.enabledKey) private var liveActivityEnabled = true
    @AppStorage(ClaudePopoutSettings.requestsEnabledKey) private var popoutRequests = true
    @AppStorage(ClaudeCompletionSettings.styleKey) private var completionStyle: ClaudeCompletionStyle = ClaudeCompletionSettings.style
    @AppStorage(ClaudePopoutSettings.completionSecondsKey) private var completionSeconds = 5
    @ObservedObject private var quota = ClaudeQuotaModel.shared
    @ObservedObject private var cost = ClaudeCostModel.shared
    @AppStorage(ClaudeQuotaSettings.enabledKey) private var quotaEnabled = true
    @AppStorage(ClaudeQuotaSettings.windowKey) private var quotaWindow: ClaudeQuotaWindowChoice = .both
    @AppStorage(ClaudeQuotaSettings.paletteKey) private var quotaPalette: ClaudeQuotaPaletteChoice = .neon
    @AppStorage(ClaudeQuotaSettings.styleKey) private var quotaStyle: ClaudeQuotaGaugeStyle = .number
    @AppStorage(ClaudeQuotaSettings.valueKey) private var quotaValue: ClaudeQuotaValueChoice = .used
    @AppStorage(ClaudeQuotaSettings.refreshSecondsKey) private var quotaRefreshSeconds = ClaudeQuotaSettings.defaultRefreshSeconds
    @AppStorage(ClaudeQuotaSettings.useAccountKey) private var quotaUseAccount = true
    @AppStorage(ClaudeQuotaSettings.showWhenIdleKey) private var quotaShowWhenIdle = true
    @AppStorage(ClaudeQuotaSettings.useClaudeCodeKey) private var quotaUseClaudeCode = ClaudeQuotaSettings.useClaudeCode
    @AppStorage(ClaudeChatSettings.sendEnabledKey) private var chatSendEnabled = false
    @AppStorage(ClaudeQuotaAlertSettings.lowEnabledKey) private var lowUsageAlert = true
    @AppStorage(ClaudeQuotaAlertSettings.exhaustedSoundKey) private var usedUpSound = true
    @AppStorage(ClaudeQuotaAlertSettings.criticalEnabledKey) private var criticalUsageAlert = true
    @AppStorage(ClaudeQuotaAlertSettings.resetNoticeKey) private var resetNotice = true
    @AppStorage(ClaudeQuotaAlertSettings.planNoticeKey) private var planNotice = false
    @State private var accessibilityTrusted = ClaudeDesktopComposer.isTrusted
    private let trustTicker = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        switch tab {
        case .aiNotch: notch
        case .aiUsage: usage
        case .aiAlerts: alerts
        default: connection
        }
    }

    // MARK: Connection

    @ViewBuilder
    private var connection: some View {
        SettingsSection("Status") {
            SettingsValue(
                key: "Bridge",
                value: Text(verbatim: model.isBridgeReady ? String(localized: "Connected") : (model.bridgeError ?? String(localized: "Not connected"))),
                tint: model.isBridgeReady ? .green : .secondary
            )
            SettingsValue(key: "Sessions", value: Text("\(model.sessions.count) tracked · \(model.runningCount) running · \(model.attentionCount) waiting"))
        }
        .onAppear {
            setup.refresh()
            codexSetup.refresh()
            workBuddySetup.refresh()
        }

        SettingsSection("Claude Code hooks", info: "Installing edits Claude Code's settings.json so it reports to the notch: the one in ~/.claude, and the one in CLAUDE_CONFIG_DIR if your shell sets that. A backup named settings.json.kxisland-backup-<time> is saved first. Quit Open Island while this app runs; both use the same bridge socket.") {
            SettingsValue(
                key: "Hooks",
                value: setup.isInstalled ? Text("Installed")
                    : setup.installed.first.map { Text("Installed in \(($0.path as NSString).abbreviatingWithTildeInPath) only") }
                    ?? Text("Not installed"),
                tint: setup.isInstalled ? .green : .secondary
            )
            // Keys of their own: two rows of a section with the same key would be drawn as one.
            ForEach(Array(setup.directories.enumerated()), id: \.element) { index, directory in
                pathRow(index == 0 ? "Settings file" : "Settings file (Terminal)", directory.appendingPathComponent("settings.json").path)
            }
            pathRow("Helper", setup.managedHooksBinaryURL.path)
            hookButtons(
                isInstalled: setup.isInstalled,
                install: { confirmInstall = true },
                uninstall: { setup.uninstall() },
                refresh: { setup.refresh() },
                canUninstall: !setup.installed.isEmpty
            )
            .disabled(!setup.isReady)
            if let message = setup.lastMessage { SettingsNote(verbatim: message) }
            if let error = setup.lastError { SettingsNote(verbatim: error, tint: .red) }
        }
        .confirmationDialog("Install Claude Code hooks?", isPresented: $confirmInstall) {
            Button("Install") { setup.install() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This edits Claude Code's settings.json after saving a backup.")
        }

        SettingsSection("Codex hooks", info: "Codex hooks show Codex sessions (the command line and the desktop app) in the Claude tab, with permission and finished cards. Installing adds kxisland's entries to Codex's hooks.json, in ~/.codex and in CODEX_HOME if your shell sets that, and keeps every other hook there; each file it changes is copied to <file>.backup.<time> first.") {
            if codexSetup.isInstalled, let untrusted = codexSetup.untrustedCount, untrusted > 0 {
                SettingsValue(key: "Codex hooks status", title: "Hooks", value: Text("Installed · not trusted in Codex yet"), tint: .orange)
                SettingsNote("kxisland could not trust its \(untrusted) hooks in Codex. Trust them yourself: in the Codex app, open Settings > Hooks; in the command line, Codex asks when it starts (\"Hooks need review\"). They run OpenIslandHooks. Then click Refresh.")
            } else if codexSetup.isInstalled, codexSetup.isIgnoredByCodex {
                SettingsValue(key: "Codex hooks status", title: "Hooks", value: Text("Installed · not running in Codex"), tint: .orange)
                SettingsNote("Codex does not run kxisland's hooks, so its sessions do not show up in the notch. Hooks are probably turned off in Codex (hooks = false in config.toml). Reinstall the hooks to turn them on.")
            } else {
                SettingsValue(
                    key: "Codex hooks status", title: "Hooks",
                    value: codexSetup.isInstalled ? Text("Installed")
                        : codexSetup.installed.first.map { Text("Installed in \(($0.path as NSString).abbreviatingWithTildeInPath) only") }
                        ?? Text("Not installed"),
                    tint: codexSetup.isInstalled ? .green : .secondary
                )
            }
            ForEach(Array(codexSetup.directories.enumerated()), id: \.element) { index, directory in
                pathRow(index == 0 ? "Hooks file" : "Hooks file (Terminal)", directory.appendingPathComponent("hooks.json").path)
            }
            hookButtons(
                isInstalled: codexSetup.isInstalled,
                install: { confirmCodexInstall = true },
                uninstall: { codexSetup.uninstall() },
                refresh: { codexSetup.refresh() },
                canUninstall: !codexSetup.installed.isEmpty
            )
            .disabled(codexSetup.isInstalling || !codexSetup.isReady)
            if let message = codexSetup.lastMessage { SettingsNote(verbatim: message) }
            if let error = codexSetup.lastError { SettingsNote(verbatim: error, tint: .red) }
        }
        .confirmationDialog("Install Codex hooks?", isPresented: $confirmCodexInstall) {
            Button("Install") { Task { await codexSetup.install() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This edits Codex's hooks.json (and turns on hooks in its config.toml if they are off) after saving backups, then marks kxisland's own hooks as trusted in Codex so they run without asking. Other hooks are not changed.")
        }

        SettingsSection("WorkBuddy hooks", info: "WorkBuddy hooks show WorkBuddy tasks in the Claude tab, with permission and finished cards. Installing adds kxisland's entries to settings.json in ~/.workbuddy (and ~/.workbuddy-ai for WorkBuddy AI) and keeps every other setting there; each file it changes is copied to <file>.backup.<time> first. Questions WorkBuddy asks are answered in WorkBuddy.") {
            SettingsValue(
                key: "WorkBuddy hooks status", title: "Hooks",
                value: workBuddySetup.isInstalled ? Text("Installed")
                    : workBuddySetup.installed.first.map { Text("Installed in \($0.rawValue) only") }
                    ?? Text(workBuddySetup.isPresent ? "Not installed" : "WorkBuddy was not found on this Mac"),
                tint: workBuddySetup.isInstalled ? .green : .secondary
            )
            // Named after the app: two rows of a section with the same key would be drawn as one.
            ForEach(workBuddySetup.apps, id: \.self) { pathRow($0.rawValue, $0.directory.appendingPathComponent("settings.json").path) }
            hookButtons(
                isInstalled: workBuddySetup.isInstalled,
                install: { confirmWorkBuddyInstall = true },
                uninstall: { workBuddySetup.uninstall() },
                refresh: { workBuddySetup.refresh() },
                canInstall: workBuddySetup.isPresent,
                canUninstall: !workBuddySetup.installed.isEmpty
            )
            if let message = workBuddySetup.lastMessage { SettingsNote(verbatim: message) }
            if let error = workBuddySetup.lastError { SettingsNote(verbatim: error, tint: .red) }
        }
        .confirmationDialog("Install WorkBuddy hooks?", isPresented: $confirmWorkBuddyInstall) {
            Button("Install") { workBuddySetup.install() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This edits WorkBuddy's settings.json after saving a backup.")
        }

        SettingsSection("Experimental") {
            SettingsToggle(
                "Send messages to Claude desktop app sessions from the notch", isOn: $chatSendEnabled,
                detail: "Unstable; not recommended.",
                info: "Unstable; not recommended. It works by driving the Claude desktop app's window: it switches sessions in the app's sidebar behind your other windows, and if the window is closed it pops it open for a moment. It depends on the desktop app's internal layout and private macOS calls, so an update to either can break it. If a send fails, the text is copied to the clipboard; it is never sent to another session. Viewing conversations in the notch works without this."
            )
            SettingsRow(
                "Accessibility",
                info: "Only used to type messages from the notch into Claude desktop app sessions. If sending still fails after you allow it, restart kxisland. Updates may need it allowed again."
            ) {
                HStack {
                    Text(accessibilityTrusted ? String(localized: "Allowed") : String(localized: "Not allowed"))
                        .font(.system(size: 12))
                        .foregroundStyle(accessibilityTrusted ? .green : .secondary)
                    if !accessibilityTrusted {
                        Button("Allow") {
                            Task {
                                _ = await XPCHelperClient.shared.ensureAccessibilityAuthorization(promptIfNeeded: true)
                                accessibilityTrusted = ClaudeDesktopComposer.isTrusted
                            }
                        }
                    }
                }
            }
            .onReceive(trustTicker) { _ in
                let trusted = ClaudeDesktopComposer.isTrusted
                if trusted != accessibilityTrusted { accessibilityTrusted = trusted }
            }
            .disabled(!chatSendEnabled)
        }
    }

    private func pathRow(_ key: String, _ path: String) -> some View {
        SettingsRow(key) {
            Text(verbatim: (path as NSString).abbreviatingWithTildeInPath)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(Text(verbatim: path))
        }
    }

    private func hookButtons(isInstalled: Bool, install: @escaping () -> Void, uninstall: @escaping () -> Void, refresh: @escaping () -> Void, canInstall: Bool = true, canUninstall: Bool? = nil) -> some View {
        HStack {
            Button("Refresh", action: refresh)
            Spacer()
            Button("Uninstall hooks", action: uninstall)
                .disabled(!(canUninstall ?? isInstalled))
            Button(isInstalled ? "Reinstall hooks" : "Install hooks", action: install)
                .disabled(setup.bundledHooksBinaryURL == nil || !canInstall)
        }
        .padding(.vertical, 9)
    }

    // MARK: In the notch

    @ViewBuilder
    private var notch: some View {
        SettingsSection("While Claude works") {
            SettingsToggle("Show Claude indicator in the closed notch", isOn: $liveActivityEnabled)
                .onChange(of: liveActivityEnabled) { _, _ in model.objectWillChange.send() }
            SettingsToggle("Open the notch when Claude asks for permission or a reply", isOn: $popoutRequests)
        }
        SettingsSection("When Claude finishes", info: "Nothing shows while the session's own terminal or app is in front. Click the line to open the Claude tab.") {
            SettingsRow("Show") {
                SettingsChoice(selection: $completionStyle, options: ClaudeCompletionStyle.allCases) { Text($0.title) }
            }
            SettingsRow("Hide it after", title: Text("Hide it after \(completionSeconds) s")) {
                Stepper("Hide it after \(completionSeconds) s", value: $completionSeconds, in: 2...30)
                    .labelsHidden()
            }
            .disabled(completionStyle == .off)
        }
    }

    // MARK: Usage

    @ViewBuilder
    private var usage: some View {
        QuotaPickerSettingsSection(place: .closedNotch)

        SettingsSection("In the closed notch") {
            SettingsToggle("Show usage in the closed notch", isOn: $quotaEnabled)
            Group {
                SettingsToggle("Also show usage when the notch is idle", isOn: $quotaShowWhenIdle)
                SettingsRow("Style", info: "Numbers are narrower, so the closed notch covers less of the menu bar. Bars also show the window (5H / 7D).") {
                    SettingsChoice(selection: $quotaStyle, options: ClaudeQuotaGaugeStyle.allCases) { Text($0.title) }
                }
                SettingsRow("Window") {
                    SettingsMenu(label: "Window", selection: $quotaWindow) {
                        ForEach(ClaudeQuotaWindowChoice.allCases) { Text($0.title).tag($0) }
                    }
                }
                SettingsRow("Show", title: Text("Number")) {
                    SettingsChoice(selection: $quotaValue, options: ClaudeQuotaValueChoice.allCases) { Text($0.title) }
                }
                SettingsRow("Colours") {
                    SettingsChoice(selection: $quotaPalette, options: ClaudeQuotaPaletteChoice.allCases) { choice in
                        HStack(spacing: 6) {
                            ClaudeQuotaPaletteSwatch(palette: ClaudeQuotaPalette.of(choice))
                            Text(choice.title)
                        }
                    }
                }
            }
            .disabled(!quotaEnabled)
        }

        QuotaPickerSettingsSection(place: .usageTab)

        SettingsSection("In the Usage tab") {
            SettingsRow("Claude plan", info: "For the plan suggestion in the Usage tab (Quota record). Automatic reads it from Claude Code's login. Suggestions only: nothing is bought or changed.") {
                SettingsMenu(label: "Claude plan", selection: $claudePlan) {
                    ForEach(ClaudePlanChoice.allCases) { choice in
                        Text(choice == .auto ? Self.automaticPlanTitle(quota.detectedPlan) : choice.title).tag(choice)
                    }
                }
            }
            SettingsRow("Prices", info: "Estimated API prices for the Claude Code and Codex logs in the Usage tab. They come from models.dev when it can be reached, otherwise from the built-in tables.") {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    status(ClaudePricingStatusText.text(cost.pricingStatus, now: context.date))
                }
            }
        }

        QuotaSourceSettingsSection()

        SettingsSection("Where Claude's numbers come from", info: "With account reading on, the notch asks Anthropic for your plan usage (the same numbers as /usage in Claude Code) using Claude Code's login in your Keychain, at most once a minute. The first time, click Refresh now and allow Keychain access. When the Keychain can't be used, the usage can be read through Claude Code instead. The Claude Code status line is used too; whichever is newer wins.") {
            SettingsRow("Current") {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    status(Self.quotaSummary(quota.snapshot, source: quota.snapshotSource, remaining: quotaValue == .remaining, now: context.date))
                }
            }
            // Not tied to the gauge: the Usage tab and the alerts read too.
            SettingsToggle("Read usage from your Claude account", isOn: $quotaUseAccount)
            if quotaUseAccount {
                SettingsRow("Account") {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        VStack(alignment: .trailing, spacing: 3) {
                            status(
                                Self.accountSummary(quota.accountStatus, checkedAt: quota.accountCheckedAt, now: context.date),
                                tint: quota.accountStatus == .ok || quota.accountStatus == .viaClaudeCode || quota.accountStatus == .viaClaudeCodeRateLimited ? .green : .secondary
                            )
                            if let notice = ClaudeLoginExpiryNotice.text(expiresAt: quota.loginExpiresAt, now: context.date) {
                                status(notice, tint: .orange)
                            }
                        }
                    }
                }
            }
            SettingsToggle(
                "Read usage through Claude Code when the Keychain can't be used", isOn: $quotaUseClaudeCode,
                info: "Claude Code rewrites its Keychain item each time it renews the login, which takes away kxisland's access. kxisland then starts Claude Code in the background for a few seconds and reads its /usage panel, at most every 15 minutes (Refresh now reads at once). This also renews an expired login. Nothing is sent to the model."
            )
            .disabled(!quotaUseAccount)
            SettingsRow("Refresh every") {
                HStack(spacing: 10) {
                    Button("Refresh now") { quota.reloadNow(reason: "settings button", userInitiated: true) }
                    SettingsMenu(label: "Refresh every", selection: $quotaRefreshSeconds) {
                        ForEach(ClaudeQuotaSettings.refreshChoices, id: \.self) { Text(Self.refreshTitle($0)).tag($0) }
                    }
                }
            }
        }

        SettingsSection("Where Codex's numbers come from") {
            SettingsRow("Current Codex usage", title: Text("Current")) {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    status(quota.closedShown.contains(.codex) || quota.tabShown.contains(.codex) || lowUsageAlert || usedUpSound
                        ? Self.codexSummary(quota.codexSnapshot, source: quota.codexSource, failure: useCodexAccount ? quota.codexAccountFailure : nil, now: context.date)
                        : String(localized: "Not read: choose Codex above to show it"))
                }
            }
            SettingsToggle(
                "Read Codex usage from your Codex account", isOn: $useCodexAccount,
                info: "Starts Codex in the background for about a second (no session, nothing sent to the model) and asks for your rate limits with Codex's own login, at most every 5 minutes while Codex usage is shown. Without it, the numbers come from Codex's session logs and only change when Codex answers."
            )
        }
    }

    /// "Other AI" is offered once a service was added (or while it is chosen).
    private func status(_ text: String, tint: Color = .secondary) -> some View {
        Text(verbatim: text)
            .font(.system(size: 12))
            .foregroundStyle(tint)
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 380, alignment: .trailing)
    }

    // MARK: Alerts

    @ViewBuilder
    private var alerts: some View {
        SettingsSection("Usage alerts", info: "Alerts cover Claude, Codex and other AI services, every window. A balance alerts below the amount you set for that service. While an alert is on, usage is read even when the usage bar is off or shows only one tool.") {
            SettingsToggle(
                "Low usage", title: Text("Alert at \(Int(ClaudeQuotaAlertSettings.lowThreshold))% used (no sound)"), isOn: $lowUsageAlert,
                info: "A short line slides out under the camera, and the gauge for that window flashes if it is in the closed notch; its label turns orange. Once per window."
            )
            SettingsToggle(
                "Almost used up", title: Text("Alert again at \(Int(ClaudeQuotaAlertSettings.criticalThreshold))% used (no sound)"), isOn: $criticalUsageAlert,
                info: "The same line, in red. Once per window."
            )
            SettingsRow("Play a sound when usage runs out", info: "Plays once when a window is used up, with the same line. A rate-limited usage read does not count.") {
                HStack(spacing: 12) {
                    Button("Play sound") { ClaudeQuotaAlertModel.shared.playSound() }
                        .controlSize(.small)
                    Toggle(isOn: $usedUpSound) { Text("Play a sound when usage runs out") }
                        .settingsSwitch()
                }
            }
            SettingsToggle(
                "Say when the 5-hour quota resets", isOn: $resetNotice,
                info: "When a 5-hour window you used reaches its reset time, a line says the quota has reset. Not shown if the Mac was asleep then."
            )
            SettingsToggle(
                "Suggest a plan change (at most once a week)", isOn: $planNotice,
                info: "When the Claude plan suggestion (Usage tab > Quota record, two weeks of records or more) turns into an upgrade or a downgrade, a line says so, at most once in 7 days; the same suggestion is not repeated. Suggestions only: nothing is bought or changed."
            )
        }
    }

    private static func codexSummary(_ snapshot: CodexQuotaSnapshot?, source: String?, failure: CodexQuotaProbe.Failure?, now: Date) -> String {
        var parts: [String] = []
        if let snapshot, !snapshot.isEmpty {
            for window in snapshot.windows {
                parts.append("\(ClaudeQuotaReading(kind: .init(windowMinutes: window.windowMinutes), usedPercentage: 0, resetsAt: nil).label.lowercased()) \(Int(window.usedPercentage.rounded()))%")
            }
            if let plan = snapshot.planType { parts.append(plan) }
            if let cachedAt = snapshot.cachedAt {
                parts.append(String(localized: "updated \(relative(cachedAt, now: now))"))
            }
            if let source { parts.append(String(localized: "from \(L(source))")) }
        } else {
            parts.append(String(localized: "No data yet"))
        }
        if let failure { parts.append(Self.codexFailureText(failure)) }
        return parts.joined(separator: " · ")
    }

    private static func codexFailureText(_ failure: CodexQuotaProbe.Failure) -> String {
        switch failure {
        case .codexNotFound: return String(localized: "account: Codex not found")
        case .launchFailed: return String(localized: "account: Codex could not start")
        case .timedOut: return String(localized: "account: no answer")
        case let .serverError(message): return String(localized: "account: \(message)")
        case .badResponse: return String(localized: "account: unexpected answer")
        }
    }

    private static func refreshTitle(_ seconds: Int) -> String {
        seconds < 60 ? String(localized: "\(seconds) s") : String(localized: "\(seconds / 60) min")
    }

    /// "Automatic (Pro)", "Automatic (not found)", "Automatic (team: no suggestion)".
    static func automaticPlanTitle(_ detected: ClaudePlanDetection) -> String {
        switch detected {
        case let .plan(plan): return String(localized: "Automatic (\(plan.displayName))")
        case let .unsupported(raw): return String(localized: "Automatic (\(raw): no suggestion)")
        case .unknown: return String(localized: "Automatic (not found)")
        }
    }

    private static func accountSummary(_ status: ClaudeQuotaAccountStatus, checkedAt: Date?, now: Date) -> String {
        guard let checkedAt else { return status.summary }
        switch status {
        case .ok: return String(localized: "Connected · checked \(relative(checkedAt, now: now))")
        case .viaClaudeCode: return String(localized: "Read through Claude Code \(relative(checkedAt, now: now)) (Keychain not available)")
        case .viaClaudeCodeRateLimited: return String(localized: "Read through Claude Code \(relative(checkedAt, now: now)) (account rate limited)")
        default: return status.summary
        }
    }

    private static func relative(_ date: Date, now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
        switch minutes {
        case 0: return String(localized: "just now")
        case ..<60: return String(localized: "\(minutes) min ago")
        case ..<(24 * 60): return String(localized: "\(minutes / 60) h ago")
        default: return String(localized: "\(minutes / (24 * 60)) d ago")
        }
    }

    private static func quotaSummary(_ snapshot: OpenIslandCore.ClaudeUsageSnapshot?, source: String?, remaining: Bool, now: Date) -> String {
        guard let snapshot, !snapshot.isEmpty else { return String(localized: "No data yet") }
        func shown(_ window: OpenIslandCore.ClaudeUsageWindow) -> String {
            remaining
                ? String(localized: "\(max(0, 100 - window.roundedUsedPercentage))% left")
                : "\(window.roundedUsedPercentage)%"
        }
        var parts: [String] = []
        if let five = snapshot.fiveHour { parts.append("5h \(shown(five))") }
        if let seven = snapshot.sevenDay { parts.append("7d \(shown(seven))") }
        if let cachedAt = snapshot.cachedAt {
            parts.append(String(localized: "updated \(relative(cachedAt, now: now))"))
        }
        if let source { parts.append(String(localized: "from \(L(source))")) }
        return parts.joined(separator: " · ")
    }
}

/// Four dots showing a palette's tier colours.
private struct ClaudeQuotaPaletteSwatch: View {
    let palette: ClaudeQuotaPalette

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<4, id: \.self) { index in
                Circle()
                    .fill(LinearGradient(
                        colors: [palette.dark[index].color, palette.bright[index].color],
                        startPoint: .bottomLeading, endPoint: .topTrailing
                    ))
                    .frame(width: 8, height: 8)
            }
        }
        .accessibilityHidden(true)
    }
}
