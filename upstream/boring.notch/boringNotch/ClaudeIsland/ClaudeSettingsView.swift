//
//  ClaudeSettingsView.swift
//  boringNotch
//
//  kxisland: "Claude Code" pane in Settings.
//

import SwiftUI

struct ClaudeSettingsView: View {
    @ObservedObject private var setup = ClaudeHookSetup.shared
    @ObservedObject private var model = ClaudeIslandModel.shared
    @State private var confirmInstall = false
    @AppStorage(ClaudeLiveActivitySettings.enabledKey) private var liveActivityEnabled = true
    @AppStorage(ClaudePopoutSettings.requestsEnabledKey) private var popoutRequests = true
    @AppStorage(ClaudePopoutSettings.completionEnabledKey) private var popoutCompletion = true
    @AppStorage(ClaudePopoutSettings.completionSecondsKey) private var completionSeconds = 5

    var body: some View {
        Form {
            Section {
                LabeledContent("Bridge") {
                    Text(model.isBridgeReady ? "Connected" : (model.bridgeError ?? "Not connected"))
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
                Toggle("Show Claude indicator in the closed notch", isOn: $liveActivityEnabled)
                    .onChange(of: liveActivityEnabled) { _, _ in
                        model.objectWillChange.send()
                    }
                Toggle("Open the notch when Claude asks for permission or a reply", isOn: $popoutRequests)
                Toggle("Show a card when Claude finishes", isOn: $popoutCompletion)
                Stepper("Hide the finished card after \(completionSeconds) s", value: $completionSeconds, in: 2...30)
                    .disabled(!popoutCompletion)
            } header: {
                Text("Notch")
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
        }
        .formStyle(.grouped)
        .navigationTitle("Claude Code")
        .onAppear { setup.refresh() }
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
}
