//
//  ClaudeHookSetup.swift
//  boringNotch
//
//  kxisland: installs / uninstalls the Claude Code hooks that feed the bridge.
//  Claude's settings change only when the user presses a button in Settings,
//  never at launch; the installed helper is kept up to date at launch.
//

import Foundation
import OpenIslandCore

@MainActor
final class ClaudeHookSetup: ObservableObject {
    static let shared = ClaudeHookSetup()

    /// The folders whose settings.json gets the hooks; see
    /// `ClaudeCodeLookup.configDirectories`.
    @Published private(set) var directories = [ClaudeConfigDirectory.resolved()]
    /// The ones that have them: some, all or none of `directories`.
    @Published private(set) var installed: [URL] = []
    /// The user's shell has been asked for its folder, so `directories` is complete.
    @Published private(set) var isReady = false
    @Published private(set) var lastMessage: String?
    @Published private(set) var lastError: String?

    private var shellDirectory: URL?
    private var shellTask: Task<Void, Never>?

    private init() {}

    /// The hooks executable bundled at `Contents/Helpers/OpenIslandHooks`.
    var bundledHooksBinaryURL: URL? {
        let url = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers", isDirectory: true)
            .appendingPathComponent(ManagedHooksBinary.binaryName)
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    var managedHooksBinaryURL: URL { ManagedHooksBinary.defaultURL() }

    var isInstalled: Bool { installed == directories }

    /// Reads the hooks, and once per launch asks the shell for its folder first
    /// (in the background: what is known without it shows meanwhile).
    func refresh() {
        readStatus()
        guard shellTask == nil else { return }
        shellTask = Task {
            shellDirectory = await Task.detached(priority: .userInitiated) { ClaudeCodeLookup.shellConfigDirectory }.value
            isReady = true
            readStatus()
            ClaudeIslandModel.logger.notice("Claude settings folders: \(self.directories.map(\.path).joined(separator: ", "), privacy: .private)")
        }
    }

    private func readStatus() {
        directories = ClaudeCodeLookup.configDirectories(base: ClaudeConfigDirectory.resolved(), shell: shellDirectory)
        var found: [URL] = []
        let error = forEachDirectory { directory, manager in
            if try manager.status().managedHooksPresent { found.append(directory) }
        }
        installed = found
        lastError = error.map { String(localized: "Could not read Claude settings: \($0.localizedDescription)") }
    }

    /// Every folder gets its turn, also after one that failed; the first error.
    private func forEachDirectory(_ action: (URL, ClaudeHookInstallationManager) throws -> Void) -> Error? {
        var first: Error?
        for directory in directories {
            do {
                try action(directory, ClaudeHookInstallationManager(claudeDirectory: directory))
            } catch {
                first = first ?? error
            }
        }
        return first
    }

    /// The hooks (Claude's and Codex's) run a copy of the bundled helper, which
    /// an app update does not touch: replaces that copy at launch when it is not
    /// this build's. Does nothing when no hooks were ever installed. Not in
    /// Debug builds, which share the copy with the installed app.
    func updateHelperIfNeeded() {
        #if !DEBUG
        guard let source = bundledHooksBinaryURL else { return }
        Task.detached(priority: .utility) {
            do {
                if try ManagedHooksBinary.updateIfNeeded(from: source) {
                    ClaudeIslandModel.logger.notice("Hooks helper updated to this version")
                }
            } catch {
                ClaudeIslandModel.logger.error("Hooks helper update failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        #endif
    }

    func install() {
        guard let source = bundledHooksBinaryURL else {
            lastError = String(localized: "The bundled hooks helper is missing from this app build.")
            return
        }
        var backups: [String] = []
        let error = forEachDirectory { directory, manager in
            if let backup = try backupSettings(in: directory) { backups.append(backup.lastPathComponent) }
            try manager.install(hooksBinaryURL: source)
        }
        readStatus()
        if let error {
            lastMessage = nil
            lastError = String(localized: "Install failed: \(error.localizedDescription)")
            ClaudeIslandModel.logger.error("Claude hooks install failed: \(error.localizedDescription, privacy: .public)")
        } else {
            lastMessage = backups.isEmpty ? String(localized: "Hooks installed.") : String(localized: "Hooks installed. Backup: \(backups.joined(separator: ", "))")
            ClaudeIslandModel.logger.notice("Claude hooks installed from \(source.path, privacy: .public)")
        }
    }

    func uninstall() {
        var backups: [String] = []
        let error = forEachDirectory { directory, manager in
            if let backup = try backupSettings(in: directory) { backups.append(backup.lastPathComponent) }
            try manager.uninstall()
        }
        readStatus()
        if let error {
            lastMessage = nil
            lastError = String(localized: "Uninstall failed: \(error.localizedDescription)")
            ClaudeIslandModel.logger.error("Claude hooks uninstall failed: \(error.localizedDescription, privacy: .public)")
        } else {
            lastMessage = backups.isEmpty ? String(localized: "Hooks removed.") : String(localized: "Hooks removed. Backup: \(backups.joined(separator: ", "))")
            ClaudeIslandModel.logger.notice("Claude hooks uninstalled")
        }
    }

    /// Copies settings.json to `settings.json.kxisland-backup-<timestamp>` before any change.
    private func backupSettings(in directory: URL) throws -> URL? {
        let fileManager = FileManager.default
        let settingsURL = directory.appendingPathComponent("settings.json")
        guard fileManager.fileExists(atPath: settingsURL.path) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let base = "settings.json.kxisland-backup-\(formatter.string(from: Date()))"
        // Never replace an existing backup: it may be the only copy of the
        // user's original settings (two changes within the same moment).
        var backupURL = directory.appendingPathComponent(base)
        var counter = 2
        while fileManager.fileExists(atPath: backupURL.path) {
            backupURL = directory.appendingPathComponent("\(base)-\(counter)")
            counter += 1
        }
        // The file behind a link: a copy of the link would show the changed settings.
        try fileManager.copyItem(at: settingsURL.resolvingSymlinksInPath(), to: backupURL)
        return backupURL
    }
}
