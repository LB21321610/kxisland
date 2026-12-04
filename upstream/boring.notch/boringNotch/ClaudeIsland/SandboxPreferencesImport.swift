//
//  SandboxPreferencesImport.swift
//  boringNotch
//
//  kxisland: this build runs without App Sandbox, so its settings live in
//  ~/Library/Preferences instead of the sandbox container used by the official
//  Boring Notch. Without this, the app treats itself as a first launch
//  (firstLaunch = true hides the open-notch home view until onboarding is done).
//  On the first run, copy the container's settings over once, without
//  overwriting anything this build already has and skipping Sparkle keys.
//

import Foundation
import os

enum SandboxPreferencesImport {
    static let markerKey = "kxisland.importedSandboxPreferences"

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "kxisland",
        category: "ClaudeIsland"
    )

    static func runIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: markerKey) else { return }
        defer { defaults.set(true, forKey: markerKey) }

        // This build already went through onboarding: keep its own settings.
        guard defaults.object(forKey: "firstLaunch") == nil,
              let bundleID = Bundle.main.bundleIdentifier else { return }

        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/\(bundleID)/Data/Library/Preferences/\(bundleID).plist")
        guard let stored = NSDictionary(contentsOf: url) as? [String: Any] else {
            logger.notice("No sandboxed preferences to import at \(url.path, privacy: .public)")
            return
        }

        var imported = 0
        for (key, value) in stored where !key.hasPrefix("SU") && defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
            imported += 1
        }
        logger.notice("Imported \(imported, privacy: .public) settings from the sandboxed Boring Notch")
    }
}
