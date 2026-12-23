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

    @Published private(set) var status: ClaudeHookInstallationStatus?
    @Published private(set) var lastMessage: String?
    @Published private(set) var lastError: String?

    private let manager = ClaudeHookInstallationManager()

    private init() {}

    /// The hooks executable bundled at `Contents/Helpers/OpenIslandHooks`.
    var bundledHooksBinaryURL: URL? {
        let url = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers", isDirectory: true)
            .appendingPathComponent(ManagedHooksBinary.binaryName)
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    var settingsURL: URL {
        manager.claudeDirectory.appendingPathComponent("settings.json")
    }

    var managedHooksBinaryURL: URL { manager.managedHooksBinaryURL }

    var isInstalled: Bool { status?.managedHooksPresent == true }

    func refresh() {
        do {
            status = try manager.status()
            lastError = nil
        } catch {
            lastError = String(localized: "Could not read Claude settings: \(error.localizedDescription)")
        }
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
        do {
            let backup = try backupSettings()
            status = try manager.install(hooksBinaryURL: source)
            lastError = nil
            lastMessage = backup.map { String(localized: "Hooks installed. Backup: \($0.lastPathComponent)") } ?? String(localized: "Hooks installed.")
            ClaudeIslandModel.logger.notice("Claude hooks installed from \(source.path, privacy: .public)")
        } catch {
            lastError = String(localized: "Install failed: \(error.localizedDescription)")
            ClaudeIslandModel.logger.error("Claude hooks install failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func uninstall() {
        do {
            let backup = try backupSettings()
            status = try manager.uninstall()
            lastError = nil
            lastMessage = backup.map { String(localized: "Hooks removed. Backup: \($0.lastPathComponent)") } ?? String(localized: "Hooks removed.")
            ClaudeIslandModel.logger.notice("Claude hooks uninstalled")
        } catch {
            lastError = String(localized: "Uninstall failed: \(error.localizedDescription)")
            ClaudeIslandModel.logger.error("Claude hooks uninstall failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Copies settings.json to `settings.json.kxisland-backup-<timestamp>` before any change.
    private func backupSettings() throws -> URL? {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: settingsURL.path) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let directory = settingsURL.deletingLastPathComponent()
        let base = "settings.json.kxisland-backup-\(formatter.string(from: Date()))"
        // Never replace an existing backup: it may be the only copy of the
        // user's original settings (two changes within the same moment).
        var backupURL = directory.appendingPathComponent(base)
        var counter = 2
        while fileManager.fileExists(atPath: backupURL.path) {
            backupURL = directory.appendingPathComponent("\(base)-\(counter)")
            counter += 1
        }
        try fileManager.copyItem(at: settingsURL, to: backupURL)
        return backupURL
    }
}
