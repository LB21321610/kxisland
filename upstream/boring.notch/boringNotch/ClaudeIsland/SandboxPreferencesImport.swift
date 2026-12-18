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
//  If the file is there but cannot be read, the next launch tries once more.
//

import Foundation
import os

enum SandboxPreferencesImport {
    static let markerKey = "kxisland.importedSandboxPreferences"
    /// Set while a failed import waits for its second try.
    static let retryKey = "kxisland.retrySandboxPreferences"

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "kxisland",
        category: "ClaudeIsland"
    )

    static func runIfNeeded() {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        run(UserDefaults.standard, from: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/\(bundleID)/Data/Library/Preferences/\(bundleID).plist"))
    }

    static func run(_ defaults: UserDefaults, from url: URL) {
        guard !defaults.bool(forKey: markerKey) else { return }
        let isRetry = defaults.bool(forKey: retryKey)

        // This build already went through onboarding: keep its own settings.
        // (On a retry it did so only because the import had failed.)
        guard isRetry || defaults.object(forKey: "firstLaunch") == nil else { return finish(defaults) }

        let stored: [String: Any]
        do {
            let file = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
            stored = file as? [String: Any] ?? [:]
        } catch CocoaError.fileReadNoSuchFile {
            logger.notice("No sandboxed preferences to import at \(url.path, privacy: .public)")
            return finish(defaults)
        } catch {
            // Reading another app's container can make macOS ask the user, so
            // one more try, not one at every launch.
            logger.error("Could not read the sandboxed preferences (\((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)), \(isRetry ? "giving up" : "trying again at the next launch", privacy: .public)")
            if isRetry { finish(defaults) } else { defaults.set(true, forKey: retryKey) }
            return
        }

        var imported = 0
        for (key, value) in stored where !key.hasPrefix("SU") && defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
            imported += 1
        }
        logger.notice("Imported \(imported, privacy: .public) settings from the sandboxed Boring Notch")
        finish(defaults)
    }

    private static func finish(_ defaults: UserDefaults) {
        defaults.set(true, forKey: markerKey)
        defaults.removeObject(forKey: retryKey)
    }
}
