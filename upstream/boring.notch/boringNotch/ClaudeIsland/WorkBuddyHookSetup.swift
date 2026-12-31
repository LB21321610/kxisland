//
//  WorkBuddyHookSetup.swift
//  boringNotch
//
//  kxisland: WorkBuddy (Tencent's desktop agent). Installs / uninstalls its
//  hooks, which are Claude Code's under another folder: ~/.workbuddy, and
//  ~/.workbuddy-ai for the international app, WorkBuddy AI. Only runs when the
//  user presses a button in Settings. Open Island's installer keeps every other
//  setting and copies a file it changes to `<file>.backup.<time>` first.
//

import AppKit
import OpenIslandCore

extension AgentTool {
    /// Shows no prompt of its own while its PermissionRequest hook waits.
    var waitsForTheNotch: Bool { self == .codex || self == .workbuddy }
}

@MainActor
final class WorkBuddyHookSetup: ObservableObject {
    static let shared = WorkBuddyHookSetup()

    /// The apps that have the hooks: some, all or none of `apps`.
    @Published private(set) var installed: [WorkBuddyApp] = []
    /// The WorkBuddy apps used on this Mac.
    @Published private(set) var apps: [WorkBuddyApp] = []
    @Published private(set) var lastMessage: String?
    @Published private(set) var lastError: String?

    var isPresent: Bool { !apps.isEmpty }
    var isInstalled: Bool { isPresent && installed == apps }

    private init() {}

    /// Every app gets its turn, also after one that failed; the first error.
    private func forEachApp(_ action: (WorkBuddyApp, ClaudeHookInstallationManager) throws -> Void) -> Error? {
        var first: Error?
        for app in apps {
            do {
                try action(app, ClaudeHookInstallationManager(claudeDirectory: app.directory, hookSource: "workbuddy"))
            } catch {
                first = first ?? error
            }
        }
        return first
    }

    func refresh() {
        apps = WorkBuddyApp.used
        var found: [WorkBuddyApp] = []
        let error = forEachApp { app, manager in
            if try manager.status().managedHooksPresent { found.append(app) }
        }
        installed = found
        lastError = error.map { String(localized: "Could not read WorkBuddy settings: \($0.localizedDescription)") }
    }

    func install() {
        guard let source = ClaudeHookSetup.shared.bundledHooksBinaryURL else {
            lastError = String(localized: "The bundled hooks helper is missing from this app build.")
            return
        }
        apps = WorkBuddyApp.used
        let error = forEachApp { _, manager in try manager.install(hooksBinaryURL: source) }
        refresh()
        if let error {
            lastMessage = nil
            lastError = String(localized: "Install failed: \(error.localizedDescription)")
            ClaudeIslandModel.logger.error("WorkBuddy hooks install failed: \(error.localizedDescription, privacy: .public)")
        } else {
            lastMessage = String(localized: "WorkBuddy hooks installed. If its tasks do not show up, quit WorkBuddy and open it again.")
            ClaudeIslandModel.logger.notice("WorkBuddy hooks installed from \(source.path, privacy: .public)")
        }
    }

    func uninstall() {
        apps = WorkBuddyApp.used
        let error = forEachApp { _, manager in try manager.uninstall() }
        refresh()
        if let error {
            lastMessage = nil
            lastError = String(localized: "Uninstall failed: \(error.localizedDescription)")
            ClaudeIslandModel.logger.error("WorkBuddy hooks uninstall failed: \(error.localizedDescription, privacy: .public)")
        } else if !installed.isEmpty {
            lastMessage = nil
            lastError = String(localized: "WorkBuddy hooks are still in settings.json. Try to uninstall them again.")
            ClaudeIslandModel.logger.error("WorkBuddy hooks still present after uninstall")
        } else {
            lastMessage = String(localized: "WorkBuddy hooks removed. Changed files were backed up next to them.")
            ClaudeIslandModel.logger.notice("WorkBuddy hooks uninstalled")
        }
    }
}

/// Two apps, installed apart from each other.
enum WorkBuddyApp: String, CaseIterable {
    case china = "WorkBuddy"
    case global = "WorkBuddy AI"

    var bundleID: String { self == .china ? "com.tencent.workbuddy.mac" : "com.workbuddy.workbuddy-ai" }
    private var folder: String { self == .china ? ".workbuddy" : ".workbuddy-ai" }
    private var linkScheme: String { self == .china ? "workbuddy" : "workbuddy-ai" }

    var directory: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(folder, isDirectory: true) }

    private var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }

    /// Installed and opened before. The folder alone does not tell: WorkBuddy AI
    /// keeps logs in the other one's.
    static var used: [WorkBuddyApp] {
        allCases.filter { $0.appURL != nil && FileManager.default.fileExists(atPath: $0.directory.path) }
    }

    /// Brings the session's app forward on its conversation, with the link the
    /// app's own notifications use.
    @MainActor
    static func open(_ session: AgentSession) {
        let transcript = session.claudeMetadata?.transcriptPath ?? ""
        let app = allCases.first { transcript.contains("/\($0.folder)/") } ?? used.first
        guard let app, let appURL = app.appURL,
              let id = session.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(["-", "_"])),
              let link = URL(string: "\(app.linkScheme)://chat/\(id)") else { return }
        NSWorkspace.shared.open([link], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
    }
}
