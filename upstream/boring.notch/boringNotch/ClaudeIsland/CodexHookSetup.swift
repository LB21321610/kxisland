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

    /// Asks Codex (`hooks/list`) whether kxisland's hooks are trusted.
    private func checkTrust() {
        trustTask?.cancel()
        guard isInstalled else {
            untrustedCount = nil
            return
        }
        trustTask = Task { @MainActor [weak self] in
            let result = await CodexHookTrustCheck.check()
            guard let self, !Task.isCancelled else { return }
            self.untrustedCount = result?.untrusted
            ClaudeIslandModel.logger.notice("Codex hooks trust managed=\(result?.managed ?? -1, privacy: .public) untrusted=\(result?.untrusted ?? -1, privacy: .public)")
        }
    }

    func install() {
        guard let source = ClaudeHookSetup.shared.bundledHooksBinaryURL else {
            lastError = String(localized: "The bundled hooks helper is missing from this app build.")
            return
        }
        do {
            status = try manager.install(hooksBinaryURL: source)
            lastError = nil
            lastMessage = String(localized: "Codex hooks installed. Changed files were backed up next to them. The next time Codex starts it asks you to trust the new hooks; they run only after you do.")
            ClaudeIslandModel.logger.notice("Codex hooks installed from \(source.path, privacy: .public)")
            checkTrust()
        } catch {
            lastError = String(localized: "Install failed: \(error.localizedDescription)")
            ClaudeIslandModel.logger.error("Codex hooks install failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func uninstall() {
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
