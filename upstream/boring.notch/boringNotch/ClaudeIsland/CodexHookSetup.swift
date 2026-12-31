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
//  All of this is done for ~/.codex and for the CODEX_HOME of the user's shell.
//

import Foundation
import OpenIslandCore

@MainActor
final class CodexHookSetup: ObservableObject {
    static let shared = CodexHookSetup()

    /// The folders whose hooks.json gets the hooks; see
    /// `ClaudeCodeLookup.configDirectories`.
    @Published private(set) var directories = [CodexConfigDirectory.resolved()]
    /// The ones that have them: some, all or none of `directories`.
    @Published private(set) var installed: [URL] = []
    /// The user's shell has been asked for its folder, so `directories` is complete.
    @Published private(set) var isReady = false
    @Published private(set) var lastMessage: String?
    @Published private(set) var lastError: String?
    /// kxisland's hooks that Codex has not been told to trust yet (nil: unknown).
    @Published private(set) var untrustedCount: Int?
    /// Codex answered, but does not list kxisland's hooks at all: its hooks
    /// feature is off. False while that is unknown.
    @Published private(set) var isIgnoredByCodex = false
    /// The files are being changed: nothing else may touch them meanwhile.
    @Published private(set) var isInstalling = false
    private var trustTask: Task<Void, Never>?
    private var shellDirectory: URL?
    private var shellTask: Task<Void, Never>?

    private init() {}

    /// The command kxisland's installer writes into hooks.json (the quoted
    /// path of the managed hooks helper); the trust check matches it exactly.
    private var managedCommand: String {
        CodexHookInstaller.hookCommand(for: ManagedHooksBinary.defaultURL().path)
    }

    /// Codex has been used on this Mac (~/.codex exists).
    var isCodexPresent: Bool {
        directories.contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    var isInstalled: Bool { installed == directories }

    /// Reads the hooks, and once per launch asks the shell for its folder first
    /// (in the background: what is known without it shows meanwhile).
    func refresh() {
        guard !isInstalling else { return }
        readStatus()
        if isReady { checkTrust() }
        guard shellTask == nil else { return }
        shellTask = Task {
            shellDirectory = await Task.detached(priority: .userInitiated) { ClaudeCodeLookup.shellCodexHome }.value
            isReady = true
            refresh()
        }
    }

    private func readStatus() {
        directories = ClaudeCodeLookup.configDirectories(base: CodexConfigDirectory.resolved(), shell: shellDirectory)
        var found: [URL] = []
        let error = Self.forEach(directories) { manager in
            if try manager.status().managedHooksPresent { found.append(manager.codexDirectory) }
        }
        installed = found
        lastError = error.map { String(localized: "Could not read Codex settings: \($0.localizedDescription)") }
    }

    /// Every folder gets its turn, also after one that failed; the first error.
    private nonisolated static func forEach(_ directories: [URL], _ action: (CodexHookInstallationManager) throws -> Void) -> Error? {
        var first: Error?
        for directory in directories {
            do {
                try action(CodexHookInstallationManager(codexDirectory: directory))
            } catch {
                first = first ?? error
            }
        }
        return first
    }

    /// Asks Codex (`hooks/list`) whether kxisland's hooks are trusted and
    /// trusts the ones that are not.
    private func checkTrust(afterInstall: Bool = false) {
        trustTask?.cancel()
        guard !installed.isEmpty else {
            untrustedCount = nil
            isIgnoredByCodex = false
            return
        }
        let command = managedCommand
        // Codex finds ~/.codex by itself; the shell's folder it has to be told.
        let homes = installed.map { $0 == shellDirectory ? $0 : nil }
        trustTask = Task { @MainActor [weak self] in
            var results: [CodexHookTrustCheck.Result?] = []
            for home in homes {
                var result = await CodexHookTrustCheck.check(command: command, home: home)
                // Cancelled by Install / Uninstall meanwhile: write nothing to Codex.
                guard !Task.isCancelled else { return }
                if let untrusted = result?.untrusted, untrusted > 0 {
                    let outcome = await CodexHookTrustCheck.trustPending(command: command, home: home)
                    guard let self, !Task.isCancelled else { return }
                    ClaudeIslandModel.logger.notice("Codex hooks auto-trust \(String(describing: outcome), privacy: .public)")
                    switch outcome {
                    case .trusted:
                        result = await CodexHookTrustCheck.check(command: command, home: home)
                    case .overridden:
                        self.lastError = String(localized: "Codex settings managed elsewhere decide which hooks run, so kxisland could not trust its hooks.")
                    case let .failed(reason):
                        self.lastError = String(localized: "Could not trust the hooks in Codex: \(reason)")
                    case .nothingToTrust:
                        break
                    }
                }
                ClaudeIslandModel.logger.notice("Codex hooks trust managed=\(result?.managed ?? -1, privacy: .public) untrusted=\(result?.untrusted ?? -1, privacy: .public)")
                results.append(result)
            }
            guard let self, !Task.isCancelled else { return }
            let known = results.compactMap { $0 }
            self.untrustedCount = known.isEmpty ? nil : known.reduce(0) { $0 + $1.untrusted }
            self.isIgnoredByCodex = known.contains { $0.managed == 0 }
            // managed == 0: Codex does not list the hooks at all (its hooks
            // feature is off, or they were removed meanwhile), so they are not
            // "trusted"; keep the plain "installed" message.
            if afterInstall, results.allSatisfy({ $0.map { $0.managed > 0 && $0.untrusted == 0 } ?? false }) {
                self.lastMessage = String(localized: "Codex hooks installed and trusted in Codex. New Codex sessions use them. Changed files were backed up next to them.")
            }
        }
    }

    /// Stops a trust check still running from an earlier install or refresh,
    /// so its result cannot overwrite what this action reports.
    private func cancelTrustCheck() {
        trustTask?.cancel()
        trustTask = nil
        untrustedCount = nil
        isIgnoredByCodex = false
    }

    /// Off the main thread: the installer asks Codex which feature flag it
    /// knows, and a Codex that hangs keeps it waiting for seconds.
    func install() async {
        guard !isInstalling else { return }
        cancelTrustCheck()
        guard let source = ClaudeHookSetup.shared.bundledHooksBinaryURL else {
            lastError = String(localized: "The bundled hooks helper is missing from this app build.")
            return
        }
        isInstalling = true
        defer { isInstalling = false }
        let error = await Task.detached(priority: .userInitiated) { [directories] in
            Self.forEach(directories) { try $0.install(hooksBinaryURL: source) }
        }.value
        readStatus()
        if let error {
            lastError = String(localized: "Install failed: \(error.localizedDescription)")
            ClaudeIslandModel.logger.error("Codex hooks install failed: \(error.localizedDescription, privacy: .public)")
        } else {
            lastMessage = String(localized: "Codex hooks installed. Changed files were backed up next to them.")
            ClaudeIslandModel.logger.notice("Codex hooks installed from \(source.path, privacy: .public)")
            checkTrust(afterInstall: true)
        }
    }

    func uninstall() {
        guard !isInstalling else { return }
        cancelTrustCheck()
        let error = Self.forEach(directories) { try $0.uninstall() }
        readStatus()
        if let error {
            lastError = String(localized: "Uninstall failed: \(error.localizedDescription)")
            ClaudeIslandModel.logger.error("Codex hooks uninstall failed: \(error.localizedDescription, privacy: .public)")
        } else if !installed.isEmpty {
            lastMessage = nil
            lastError = String(localized: "Codex hooks are still in hooks.json. Try to uninstall them again.")
            ClaudeIslandModel.logger.error("Codex hooks still present after uninstall")
        } else {
            lastMessage = String(localized: "Codex hooks removed. Changed files were backed up next to them.")
            ClaudeIslandModel.logger.notice("Codex hooks uninstalled")
        }
    }
}
