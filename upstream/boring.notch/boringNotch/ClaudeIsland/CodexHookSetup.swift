//
//  CodexHookSetup.swift
//  boringNotch
//
//  kxisland: installs / uninstalls the Codex hooks that feed the bridge
//  (~/.codex/hooks.json, plus `hooks = true` under [features] in
//  ~/.codex/config.toml when it is not on). Uses the same hooks helper as the
//  Claude hooks. Only runs when the user presses a button in Settings.
//  Open Island's installer keeps every other hook in hooks.json and copies
//  each file it changes to `<file>.backup.<time>` first.
//  Codex runs new hooks only once they are trusted: after installing, and
//  whenever Settings finds kxisland's own hooks untrusted (for example after
//  an update changed them), kxisland trusts them in Codex the way the Codex
//  app does (CodexHookTrustCheck.trustPending). Only hooks whose command is
//  exactly the one kxisland installs are trusted; other hooks, including
//  other copies of OpenIslandHooks, are never touched.
//

import Foundation
import OpenIslandCore

@MainActor
final class CodexHookSetup: ObservableObject {
    static let shared = CodexHookSetup()

    @Published private(set) var status: CodexHookInstallationStatus?
    @Published private(set) var lastMessage: String?
    @Published private(set) var lastError: String?
    /// kxisland's hooks that Codex has not been told to trust yet (nil: unknown).
    @Published private(set) var untrustedCount: Int?
    private var trustTask: Task<Void, Never>?

    private let manager = CodexHookInstallationManager()

    private init() {}

    var codexDirectory: URL { manager.codexDirectory }

    /// The command kxisland's installer writes into hooks.json (the quoted
    /// path of the managed hooks helper); the trust check matches it exactly.
    private var managedCommand: String {
        CodexHookInstaller.hookCommand(for: manager.managedHooksBinaryURL.path)
    }

    /// Codex has been used on this Mac (~/.codex exists).
    var isCodexPresent: Bool {
        FileManager.default.fileExists(atPath: manager.codexDirectory.path)
    }

    var isInstalled: Bool { status?.managedHooksPresent == true }

    func refresh() {
        do {
            status = try manager.status()
            lastError = nil
        } catch {
            lastError = String(localized: "Could not read Codex settings: \(error.localizedDescription)")
        }
        checkTrust()
    }

    /// Asks Codex (`hooks/list`) whether kxisland's hooks are trusted and
    /// trusts the ones that are not.
    private func checkTrust(afterInstall: Bool = false) {
        trustTask?.cancel()
        guard isInstalled else {
            untrustedCount = nil
            return
        }
        let command = managedCommand
        trustTask = Task { @MainActor [weak self] in
            var result = await CodexHookTrustCheck.check(command: command)
            // Cancelled by Install / Uninstall meanwhile: write nothing to Codex.
            guard !Task.isCancelled else { return }
            if let untrusted = result?.untrusted, untrusted > 0 {
                let outcome = await CodexHookTrustCheck.trustPending(command: command)
                guard let self, !Task.isCancelled else { return }
                ClaudeIslandModel.logger.notice("Codex hooks auto-trust \(String(describing: outcome), privacy: .public)")
                switch outcome {
                case .trusted:
                    result = await CodexHookTrustCheck.check(command: command)
                case .overridden:
                    self.lastError = String(localized: "Codex settings managed elsewhere decide which hooks run, so kxisland could not trust its hooks.")
                case let .failed(reason):
                    self.lastError = String(localized: "Could not trust the hooks in Codex: \(reason)")
                case .nothingToTrust:
                    break
                }
            }
            guard let self, !Task.isCancelled else { return }
            self.untrustedCount = result?.untrusted
            // managed == 0: Codex does not list the hooks at all (its hooks
            // feature is off, or they were removed meanwhile), so they are not
            // "trusted"; keep the plain "installed" message.
            if afterInstall, let result, result.managed > 0, result.untrusted == 0 {
                self.lastMessage = String(localized: "Codex hooks installed and trusted in Codex. New Codex sessions use them. Changed files were backed up next to them.")
            }
            ClaudeIslandModel.logger.notice("Codex hooks trust managed=\(result?.managed ?? -1, privacy: .public) untrusted=\(result?.untrusted ?? -1, privacy: .public)")
        }
    }

    /// Stops a trust check still running from an earlier install or refresh,
    /// so its result cannot overwrite what this action reports.
    private func cancelTrustCheck() {
        trustTask?.cancel()
        trustTask = nil
        untrustedCount = nil
    }

    func install() {
        cancelTrustCheck()
        guard let source = ClaudeHookSetup.shared.bundledHooksBinaryURL else {
            lastError = String(localized: "The bundled hooks helper is missing from this app build.")
            return
        }
        do {
            status = try manager.install(hooksBinaryURL: source)
            lastError = nil
            lastMessage = String(localized: "Codex hooks installed. Changed files were backed up next to them.")
            ClaudeIslandModel.logger.notice("Codex hooks installed from \(source.path, privacy: .public)")
            checkTrust(afterInstall: true)
        } catch {
            lastError = String(localized: "Install failed: \(error.localizedDescription)")
            ClaudeIslandModel.logger.error("Codex hooks install failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func uninstall() {
        cancelTrustCheck()
        do {
            status = try manager.uninstall()
            lastError = nil
            lastMessage = String(localized: "Codex hooks removed. Changed files were backed up next to them.")
            ClaudeIslandModel.logger.notice("Codex hooks uninstalled")
        } catch {
            lastError = String(localized: "Uninstall failed: \(error.localizedDescription)")
            ClaudeIslandModel.logger.error("Codex hooks uninstall failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
