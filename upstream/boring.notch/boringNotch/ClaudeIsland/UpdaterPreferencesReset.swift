//
//  UpdaterPreferencesReset.swift
//  boringNotch
//
//  kxisland: the official Boring Notch left Sparkle settings in this bundle id's
//  preferences (automatic checks off, its own last-check time and skipped version).
//  Sparkle reads user defaults before Info.plist, so those values would hide the
//  defaults this build ships with. Clear them once, before the updater starts;
//  later changes the user makes in Settings are kept.
//

import Foundation
import os

enum UpdaterPreferencesReset {
    static let markerKey = "kxisland.updaterPrefsReset"

    static let staleKeys = [
        "SUEnableAutomaticChecks",
        "SUAutomaticallyUpdate",
        "SULastCheckTime",
        "SUUpdateGroupIdentifier",
        "SUSkippedVersion",
        "SUSkippedMinorVersion",
        "SUSkippedMajorVersion",
    ]

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "kxisland",
        category: "ClaudeIsland"
    )

    static func runIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: markerKey) else { return }
        let present = staleKeys.filter { defaults.object(forKey: $0) != nil }
        present.forEach { defaults.removeObject(forKey: $0) }
        defaults.set(true, forKey: markerKey)
        logger.notice("updater: cleared \(present.count, privacy: .public) old Sparkle settings")
    }
}
