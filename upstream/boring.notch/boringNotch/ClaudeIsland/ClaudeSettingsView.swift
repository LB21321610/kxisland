//
//  ClaudeSettingsView.swift
//  boringNotch
//
//  kxisland: "AI" pane in Settings (Claude Code and Codex).
//

import OpenIslandCore
import SwiftUI

struct ClaudeSettingsView: View {
    @ObservedObject private var setup = ClaudeHookSetup.shared
    @ObservedObject private var codexSetup = CodexHookSetup.shared
    @State private var confirmCodexInstall = false
    @AppStorage(ClaudeQuotaSettings.closedProviderKey) private var closedProvider: QuotaProviderChoice = .claude
    @AppStorage(ClaudeQuotaSettings.tabProviderKey) private var tabProvider: QuotaProviderChoice = .claude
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
    @AppStorage(ClaudeQuotaSettings.styleKey) private var quotaStyle: ClaudeQuotaGaugeStyle = .ring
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
        Form {
            Section {
                LabeledContent("Bridge") {
                    Text(model.isBridgeReady ? String(localized: "Connected") : (model.bridgeError ?? String(localized: "Not connected")))
                        .foregroundStyle(model.isBridgeReady ? .green : .secondary)
                }
                LabeledContent("Sessions") {
                    Text("\(model.sessions.count) tracked · \(model.runningCount) running · \(model.attentionCount) waiting")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Status")
            }

            Section {
                Toggle(isOn: $chatSendEnabled) {
                    Text("Send messages to Claude desktop app sessions from the notch")
                    Text("Unstable; not recommended. It works by driving the Claude desktop app's window: it switches sessions in the app's sidebar behind your other windows, and if the window is closed it pops it open for a moment. It depends on the desktop app's internal layout and private macOS calls, so an update to either can break it. If a send fails, the text is copied to the clipboard; it is never sent to another session. Viewing conversations in the notch works without this.")
                }
                LabeledContent {
                    HStack {
                        Text(accessibilityTrusted ? String(localized: "Allowed") : String(localized: "Not allowed"))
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
                } label: {
                    Text("Accessibility")
                    Text("Only used to type messages from the notch into Claude desktop app sessions. If sending still fails after you allow it, restart kxisland. Updates may need it allowed again.")
                }
                .onReceive(trustTicker) { _ in accessibilityTrusted = ClaudeDesktopComposer.isTrusted }
                .disabled(!chatSendEnabled)
            } header: {
                Text("Experimental")
            }

            Section {
                Toggle("Show Claude indicator in the closed notch", isOn: $liveActivityEnabled)
                    .onChange(of: liveActivityEnabled) { _, _ in
                        model.objectWillChange.send()
                    }
                Toggle("Open the notch when Claude asks for permission or a reply", isOn: $popoutRequests)
                Picker(selection: $completionStyle) {
                    ForEach(ClaudeCompletionStyle.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                } label: {
                    Text("When Claude finishes")
                    Text("Nothing shows while the session's own terminal or app is in front. Click the line to open the Claude tab.")
                }
                Stepper("Hide it after \(completionSeconds) s", value: $completionSeconds, in: 2...30)
                    .disabled(completionStyle == .off)
            } header: {
                Text("Notch")
            }

            Section {
                Toggle("Show usage in the closed notch", isOn: $quotaEnabled)
                Picker("Closed notch shows", selection: $closedProvider) {
                    ForEach(QuotaProviderChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(!quotaEnabled)
                Picker("Usage tab shows", selection: $tabProvider) {
                    ForEach(QuotaProviderChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .pickerStyle(.segmented)
                Picker(selection: $quotaStyle) {
                    ForEach(ClaudeQuotaGaugeStyle.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                } label: {
                    Text("Style")
                    Text("Rings are as wide as the album art, so the closed notch covers less of the menu bar. Bars also show the window (5H / 7D).")
                }
                .pickerStyle(.segmented)
                .disabled(!quotaEnabled)
                Toggle("Also show usage when the notch is idle", isOn: $quotaShowWhenIdle)
                    .disabled(!quotaEnabled)
                Picker("Window", selection: $quotaWindow) {
                    ForEach(ClaudeQuotaWindowChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .disabled(!quotaEnabled)
                Picker("Show", selection: $quotaValue) {
                    ForEach(ClaudeQuotaValueChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(!quotaEnabled)
                Picker("Colours", selection: $quotaPalette) {
                    ForEach(ClaudeQuotaPaletteChoice.allCases) { choice in
                        HStack(spacing: 6) {
                            Text(choice.title)
                            ClaudeQuotaPaletteSwatch(palette: ClaudeQuotaPalette.of(choice))
                        }
                        .tag(choice)
                    }
                }
                .pickerStyle(.radioGroup)
                .disabled(!quotaEnabled)
                Picker("Refresh every", selection: $quotaRefreshSeconds) {
                    ForEach(ClaudeQuotaSettings.refreshChoices, id: \.self) { seconds in
                        Text(Self.refreshTitle(seconds)).tag(seconds)
                    }
                }
                .disabled(!quotaEnabled)
                Toggle("Read usage from your Claude account", isOn: $quotaUseAccount)
                    .disabled(!quotaEnabled)
                Toggle(isOn: $quotaUseClaudeCode) {
                    Text("Read usage through Claude Code when the Keychain can't be used")
                    Text("Claude Code rewrites its Keychain item each time it renews the login, which takes away kxisland's access. kxisland then starts Claude Code in the background for a few seconds and reads its /usage panel, at most every 15 minutes (Refresh now reads at once). This also renews an expired login. Nothing is sent to the model.")
                }
                .disabled(!quotaEnabled || !quotaUseAccount)
                if quotaUseAccount {
                    LabeledContent("Account") {
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            Text(Self.accountSummary(quota.accountStatus, checkedAt: quota.accountCheckedAt, now: context.date))
                                .foregroundStyle(quota.accountStatus == .ok || quota.accountStatus == .viaClaudeCode || quota.accountStatus == .viaClaudeCodeRateLimited ? Color.green : Color.secondary)
                        }
                    }
                }
                LabeledContent("Current") {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text(Self.quotaSummary(quota.snapshot, source: quota.snapshotSource, remaining: quotaValue == .remaining, now: context.date))
                            .foregroundStyle(.secondary)
                    }
                }
                Picker(selection: $claudePlan) {
                    ForEach(ClaudePlanChoice.allCases) { choice in
                        Text(choice == .auto ? Self.automaticPlanTitle(quota.detectedPlan) : choice.title).tag(choice)
                    }
                } label: {
                    Text("Claude plan")
                    Text("For the plan suggestion in the Usage tab (Quota record). Automatic reads it from Claude Code's login. Suggestions only: nothing is bought or changed.")
                }
                LabeledContent("Prices") {
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        Text(ClaudePricingStatusText.text(cost.pricingStatus, now: context.date))
                            .foregroundStyle(.secondary)
                    }
                }
                Button("Refresh now") {
                    quota.reloadNow(reason: "settings button", userInitiated: true)
                }
                .disabled(!quotaEnabled)
            } header: {
                Text("Usage bar")
            } footer: {
                Text("With account reading on, the notch asks Anthropic for your plan usage (the same numbers as /usage in Claude Code) using Claude Code's login in your Keychain, at most once a minute. The first time, click Refresh now and allow Keychain access. When the Keychain can't be used, the usage can be read through Claude Code instead. The Claude Code status line is used too; whichever is newer wins.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle(isOn: $lowUsageAlert) {
                    Text("Alert at \(Int(ClaudeQuotaAlertSettings.lowThreshold))% used (no sound)")
                    Text("A short line slides out under the camera, and the gauge for that window flashes if it is in the closed notch; its label turns orange. Once per window.")
                }
                Toggle(isOn: $criticalUsageAlert) {
                    Text("Alert again at \(Int(ClaudeQuotaAlertSettings.criticalThreshold))% used (no sound)")
                    Text("The same line, in red. Once per window.")
                }
                Toggle(isOn: $usedUpSound) {
                    Text("Play a sound when usage runs out")
                    Text("Plays once when a window is used up, with the same line. A rate-limited usage read does not count.")
                }
                Toggle(isOn: $resetNotice) {
                    Text("Say when the 5-hour quota resets")
                    Text("When a 5-hour window you used reaches its reset time, a line says the quota has reset. Not shown if the Mac was asleep then.")
                }
                Toggle(isOn: $planNotice) {
                    Text("Suggest a plan change (at most once a week)")
                    Text("When the Claude plan suggestion (Usage tab > Quota record, two weeks of records or more) turns into an upgrade or a downgrade, a line says so, at most once in 7 days; the same suggestion is not repeated. Suggestions only: nothing is bought or changed.")
                }
                Button("Play sound") {
                    ClaudeQuotaAlertModel.shared.playSound()
                }
            } header: {
                Text("Usage alerts")
            } footer: {
                Text("Alerts cover Claude and Codex, every window. While an alert is on, usage is read even when the usage bar is off or shows only one tool.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Hooks") {
                    Text(setup.isInstalled ? "Installed" : "Not installed")
                        .foregroundStyle(setup.isInstalled ? .green : .secondary)
                }
                LabeledContent("Settings file") {
                    Text(setup.settingsURL.path)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                LabeledContent("Helper") {
                    Text(setup.managedHooksBinaryURL.path)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                HStack {
                    Button(setup.isInstalled ? "Reinstall hooks" : "Install hooks") {
                        confirmInstall = true
                    }
                    .disabled(setup.bundledHooksBinaryURL == nil)
                    Button("Uninstall hooks") {
                        setup.uninstall()
                    }
                    .disabled(!setup.isInstalled)
                    Spacer()
                    Button("Refresh") {
                        setup.refresh()
                    }
                }
                if let message = setup.lastMessage {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
                if let error = setup.lastError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("Claude Code hooks")
            } footer: {
                Text("Installing edits ~/.claude/settings.json so Claude Code reports to the notch. A backup named settings.json.kxisland-backup-<time> is saved first. Quit Open Island while this app runs; both use the same bridge socket.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Hooks") {
                    if codexSetup.isInstalled, let untrusted = codexSetup.untrustedCount, untrusted > 0 {
                        Text("Installed · not trusted in Codex yet")
                            .foregroundStyle(.orange)
                    } else {
                        Text(codexSetup.isInstalled ? "Installed" : "Not installed")
                            .foregroundStyle(codexSetup.isInstalled ? .green : .secondary)
                    }
                }
                if codexSetup.isInstalled, let untrusted = codexSetup.untrustedCount, untrusted > 0 {
                    Text("kxisland could not trust its \(untrusted) hooks in Codex. Trust them yourself: in the Codex app, open Settings > Hooks; in the command line, Codex asks when it starts (\"Hooks need review\"). They run OpenIslandHooks. Then click Refresh.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Hooks file") {
                    Text(codexSetup.codexDirectory.appendingPathComponent("hooks.json").path)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                HStack {
                    Button(codexSetup.isInstalled ? "Reinstall hooks" : "Install hooks") {
                        confirmCodexInstall = true
                    }
                    .disabled(setup.bundledHooksBinaryURL == nil)
                    Button("Uninstall hooks") {
                        codexSetup.uninstall()
                    }
                    .disabled(!codexSetup.isInstalled)
                    Spacer()
                    Button("Refresh") {
                        codexSetup.refresh()
                    }
                }
                if let message = codexSetup.lastMessage {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
                if let error = codexSetup.lastError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                Toggle(isOn: $useCodexAccount) {
                    Text("Read Codex usage from your Codex account")
                    Text("Starts Codex in the background for about a second (no session, nothing sent to the model) and asks for your rate limits with Codex's own login, at most every 5 minutes while Codex usage is shown. Without it, the numbers come from Codex's session logs and only change when Codex answers.")
                }
                LabeledContent("Current") {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text(closedProvider.showsCodex || tabProvider.showsCodex || lowUsageAlert || usedUpSound
                             ? Self.codexSummary(quota.codexSnapshot, source: quota.codexSource, failure: useCodexAccount ? quota.codexAccountFailure : nil, now: context.date)
                             : String(localized: "Not read: choose Codex or Both above to show it"))
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Codex")
            } footer: {
                Text("Codex hooks show Codex sessions (the command line and the desktop app) in the Claude tab, with permission and finished cards. Installing adds kxisland's entries to ~/.codex/hooks.json and keeps every other hook there; each file it changes is copied to <file>.backup.<time> first.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("AI")
        .onAppear {
            setup.refresh()
            codexSetup.refresh()
        }
        .confirmationDialog(
            "Install Codex hooks?",
            isPresented: $confirmCodexInstall
        ) {
            Button("Install") { codexSetup.install() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This edits ~/.codex/hooks.json (and turns on hooks in ~/.codex/config.toml if they are off) after saving backups, then marks kxisland's own hooks as trusted in Codex so they run without asking. Other hooks are not changed.")
        }
        .confirmationDialog(
            "Install Claude Code hooks?",
            isPresented: $confirmInstall
        ) {
            Button("Install") { setup.install() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This edits ~/.claude/settings.json after saving a backup.")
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
