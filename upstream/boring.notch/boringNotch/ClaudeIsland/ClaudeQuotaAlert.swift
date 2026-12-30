//
//  ClaudeQuotaAlert.swift
//  boringNotch
//
//  kxisland: usage alerts for every Claude and Codex window that is read.
//
//  - Low (80% used, on by default, no sound) and critical (95% used, on by
//    default, no sound): a short line slides out under the camera (the device
//    banner row); the matching gauge in the closed notch, if shown, also flashes.
//  - Used up (on by default): plays the bundled sound once, with the same
//    line and flash.
//  - Reset (on by default): when a 5-hour window that was used reaches its
//    reset time, the line says "5-hour quota has reset" (Claude and Codex).
//    The watched reset times are kept in UserDefaults; one passed more than
//    10 minutes ago (the Mac was asleep, or kxisland was not running) is
//    dropped without a line. Seeing the next window before the stored time
//    (sources round reset times) also counts as the reset.
//  - Each alert fires once per window: a mark keyed by tool, window and level
//    stores the window's reset time (UserDefaults, so a relaunch does not
//    repeat it). A new reset time, or usage dropping 5 points below the
//    threshold, lets it fire again.
//  - An alert that cannot show yet (notch open, full-screen app, HUD, the
//    first-launch animation) waits until it can. Its marks are written only
//    when it shows, so a relaunch while it waits (quit, update) asks again;
//    until then the queued alert itself stops it from being queued twice.
//    The used-up mark is the exception: its sound plays at once. An alert
//    is dropped only when its window resets or usage falls back below the
//    threshold.
//  - Plan suggestion (off by default): when the regular plan suggestion turns
//    into an upgrade or a downgrade not shown before, at most once in 7 days
//    (ClaudePlanNotice), the same row says so, e.g. "Ran out 2 days early last
//    week: consider Max". It waits while the notch is open, and counts as
//    shown (ClaudeQuotaAlertSettings.lastPlanNotice) only once it shows.
//  - Readings whose reset time has passed or that are older than the stale
//    limit (30 min) never fire. An HTTP 429 from the usage endpoint is not
//    "used up": only a reading at 100% is.
//

import AppKit
import Combine
import Foundation
import os
import SwiftUI

enum ClaudeQuotaAlertSettings {
    static let lowEnabledKey = "kxisland.quotaLowAlert"
    static let exhaustedSoundKey = "kxisland.quotaExhaustedSound"
    static let criticalEnabledKey = "kxisland.quotaCriticalAlert"
    static let resetNoticeKey = "kxisland.quotaResetNotice"
    /// The weekly plan suggestion line (off by default).
    static let planNoticeKey = "kxisland.quotaPlanNotice"
    /// [String: Any]: "key" -> "upgrade.max" etc., "at" -> seconds since 1970
    /// of the last plan suggestion line.
    static let planNoticeLastKey = "kxisland.quotaPlanNoticeLast"
    /// [String: Double]: "<tool>.<window>" -> reset time (seconds since 1970)
    /// of a used 5-hour window, for the reset line.
    static let resetWatchKey = "kxisland.quotaResetWatch"
    /// [String: Double]: "<tool>.<window>.<level>" -> reset time (seconds
    /// since 1970), or -1 when the window has no reset time.
    static let marksKey = "kxisland.quotaAlertMarks"

    /// Used percentage at which the low alert fires (20% or less left).
    static let lowThreshold = 80.0
    /// Used percentage of the second warning (5% or less left).
    static let criticalThreshold = 95.0
    static let exhaustedThreshold = 100.0
    /// Usage this far below a threshold lets that alert fire again.
    static let rearmMargin = 5.0
    /// Reset times closer than this are the same window (sources round differently).
    static let sameWindowTolerance: TimeInterval = 60 * 60

    /// A reset time passed longer ago than this (asleep, not running): no line.
    static let resetGrace: TimeInterval = 10 * 60
    /// A reset line still waiting (notch open) after this long is dropped.
    static let resetLineExpiry: TimeInterval = 30 * 60
    /// A plan suggestion line still waiting after this long is dropped.
    static let planLineExpiry: TimeInterval = 24 * 3600

    static let bannerSeconds: TimeInterval = 3
    /// How often a waiting alert checks whether the row is free again.
    static let blockedRetry: TimeInterval = 1

    static let soundName = "quota-exhausted"
    static let soundExtension = "wav"

    static var isLowEnabled: Bool {
        UserDefaults.standard.object(forKey: lowEnabledKey) as? Bool ?? true
    }

    static var isExhaustedSoundEnabled: Bool {
        UserDefaults.standard.object(forKey: exhaustedSoundKey) as? Bool ?? true
    }

    static var isCriticalEnabled: Bool {
        UserDefaults.standard.object(forKey: criticalEnabledKey) as? Bool ?? true
    }

    static var isResetNoticeEnabled: Bool {
        UserDefaults.standard.object(forKey: resetNoticeKey) as? Bool ?? true
    }

    static var isPlanNoticeEnabled: Bool {
        UserDefaults.standard.object(forKey: planNoticeKey) as? Bool ?? false
    }

    static var lastPlanNotice: ClaudePlanNotice.Mark? {
        get {
            guard let stored = UserDefaults.standard.dictionary(forKey: planNoticeLastKey),
                  let key = stored["key"] as? String, let at = stored["at"] as? Double else { return nil }
            return ClaudePlanNotice.Mark(key: key, shownAt: Date(timeIntervalSince1970: at))
        }
        set {
            if let newValue {
                UserDefaults.standard.set(["key": newValue.key, "at": newValue.shownAt.timeIntervalSince1970], forKey: planNoticeLastKey)
            } else {
                UserDefaults.standard.removeObject(forKey: planNoticeLastKey)
            }
        }
    }

    /// Any alert is on: usage of both tools is read even when nothing shows it.
    static var isAnyEnabled: Bool { isLowEnabled || isCriticalEnabled || isExhaustedSoundEnabled || isResetNoticeEnabled || isPlanNoticeEnabled }
}

struct ClaudeQuotaAlert: Identifiable, Equatable {
    enum Level: String { case low, critical, exhausted, reset, plan }

    let id = UUID()
    let level: Level
    let provider: ClaudeQuotaReading.Provider
    let kind: ClaudeQuotaReading.Kind
    let label: String
    let usedPercentage: Double
    let resetsAt: Date?
    let createdAt: Date
    /// "$1.20" when the alert is about a balance.
    var balanceText: String?
    /// The plan suggestion line's content (level `.plan` only).
    var planMessage: ClaudePlanNotice.Message?
    /// Its ClaudePlanNotice key, stored as shown when the line shows.
    var planKey: String?
    /// Alert marks (ClaudeQuotaAlertSettings.marksKey) written when it shows.
    var marks: [String: Double] = [:]

    init(level: Level, reading: ClaudeQuotaReading, createdAt: Date = Date()) {
        self.level = level
        provider = reading.provider
        kind = reading.kind
        label = reading.label
        usedPercentage = reading.usedPercentage
        resetsAt = reading.resetsAt
        self.createdAt = createdAt
        balanceText = reading.balance?.text
    }

    /// "5-hour quota has reset" for one tool.
    init(resetOf provider: ClaudeQuotaReading.Provider, at resetsAt: Date, createdAt: Date = Date()) {
        level = .reset
        self.provider = provider
        kind = .fiveHour
        label = ClaudeQuotaReading(kind: .fiveHour, usedPercentage: 0, resetsAt: nil).label
        usedPercentage = 0
        self.resetsAt = resetsAt
        self.createdAt = createdAt
    }

    /// The plan suggestion line.
    init(plan message: ClaudePlanNotice.Message, key: String? = nil, createdAt: Date = Date()) {
        level = .plan
        provider = .claude
        kind = .sevenDay
        label = ""
        usedPercentage = 0
        resetsAt = nil
        self.createdAt = createdAt
        planMessage = message
        planKey = key
    }

    var providerName: String { provider.name }
    var isUsedUp: Bool { isWarning && usedPercentage >= ClaudeQuotaAlertSettings.exhaustedThreshold }
    /// A warning about usage (not the reset line or the plan suggestion).
    var isWarning: Bool { level != .reset && level != .plan }

    var tint: Color {
        switch level {
        case .reset: return ClaudeQuotaAlertStyle.reset
        case .plan: return ClaudeQuotaAlertStyle.plan
        case .low: return isUsedUp ? ClaudeQuotaAlertStyle.usedUp : ClaudeQuotaAlertStyle.low
        case .critical, .exhausted: return ClaudeQuotaAlertStyle.usedUp
        }
    }

    /// The gauge showing this window.
    func matches(_ reading: ClaudeQuotaReading) -> Bool {
        level != .plan && !reading.isMissing && reading.provider == provider && reading.kind == kind
    }
}

@MainActor
final class ClaudeQuotaAlertModel: ObservableObject {
    static let shared = ClaudeQuotaAlertModel()
    nonisolated static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "kxisland", category: "ClaudeIsland")

    /// The alert being shown (flash or line), for `bannerSeconds`.
    @Published private(set) var current: ClaudeQuotaAlert?
    @Published private(set) var isLowEnabled = ClaudeQuotaAlertSettings.isLowEnabled

    private var queue: [ClaudeQuotaAlert] = []
    private var hideTask: Task<Void, Never>?
    private var retryScheduled = false
    private var sound: NSSound?
    private var cancellables: Set<AnyCancellable> = []
    private var isStarted = false

    private init() {}

    func start() {
        guard !isStarted else { return }
        isStarted = true
        // Reset times watched before a relaunch.
        fireDueResets()
        let coordinator = BoringViewCoordinator.shared
        coordinator.$sneakPeek
            .combineLatest(coordinator.$expandingView, DeviceBatteryModel.shared.$banner, WeatherAlertModel.shared.$current)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _, _ in self?.pump() }
            .store(in: &cancellables)
        // The banner row is not drawn during the first-launch animation.
        coordinator.$helloAnimationRunning
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.pump() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                let enabled = ClaudeQuotaAlertSettings.isLowEnabled
                if self?.isLowEnabled != enabled { self?.isLowEnabled = enabled }
                if !ClaudeQuotaAlertSettings.isResetNoticeEnabled, self?.resetTimer != nil {
                    self?.resetTimer?.cancel()
                    self?.resetTimer = nil
                    UserDefaults.standard.removeObject(forKey: ClaudeQuotaAlertSettings.resetWatchKey)
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Evaluation

    /// Checks every window that was read (both tools, all windows).
    func evaluate(_ readings: [ClaudeQuotaReading], now: Date = Date()) {
        let lowEnabled = ClaudeQuotaAlertSettings.isLowEnabled
        let criticalEnabled = ClaudeQuotaAlertSettings.isCriticalEnabled
        let soundEnabled = ClaudeQuotaAlertSettings.isExhaustedSoundEnabled
        let defaults = UserDefaults.standard
        let stored = defaults.dictionary(forKey: ClaudeQuotaAlertSettings.marksKey) as? [String: Double] ?? [:]
        var marks = stored
        var fired: [ClaudeQuotaAlert] = []
        // A level is new unless it was shown (stored mark) or waits in the queue.
        func mark(_ key: String) -> Double? {
            marks[key] ?? queue.lazy.compactMap { $0.marks[key] }.first
        }
        var playsSound = false

        trackResets(readings, now: now)

        for reading in readings where !reading.isMissing {
            if reading.isPastReset(now: now) { continue }
            if let cachedAt = reading.cachedAt, now.timeIntervalSince(cachedAt) > ClaudeQuotaSettings.staleAfter { continue }
            let used = reading.usedPercentage
            let lowKey = Self.markKey(reading, .low)
            let criticalKey = Self.markKey(reading, .critical)
            let exhaustedKey = Self.markKey(reading, .exhausted)
            let margin = ClaudeQuotaAlertSettings.rearmMargin
            if used < ClaudeQuotaAlertSettings.lowThreshold - margin {
                marks[lowKey] = nil
                queue.removeAll { $0.matches(reading) && $0.isWarning }
            }
            if used < ClaudeQuotaAlertSettings.criticalThreshold - margin {
                marks[criticalKey] = nil
                queue.removeAll { $0.matches(reading) && ($0.level == .critical || $0.level == .exhausted) }
            }
            if used < ClaudeQuotaAlertSettings.exhaustedThreshold - margin {
                marks[exhaustedKey] = nil
                queue.removeAll { $0.matches(reading) && $0.level == .exhausted }
            }
            let stamp = reading.resetsAt.map(\.timeIntervalSince1970) ?? -1

            // Every level crossed is marked (when the line shows); the line
            // shows the highest one.
            var level: ClaudeQuotaAlert.Level?
            var newMarks: [String: Double] = [:]
            if soundEnabled, used >= ClaudeQuotaAlertSettings.exhaustedThreshold,
               Self.isNew(mark: mark(exhaustedKey), resetsAt: reading.resetsAt) {
                // Stored now: the sound plays now, whether or not the line can show.
                marks[exhaustedKey] = stamp
                newMarks[exhaustedKey] = stamp
                playsSound = true
                level = .exhausted
            }
            if criticalEnabled, reading.balance == nil, used >= ClaudeQuotaAlertSettings.criticalThreshold,
               Self.isNew(mark: mark(criticalKey), resetsAt: reading.resetsAt) {
                newMarks[criticalKey] = stamp
                if level == nil { level = .critical }
            }
            // A balance has its own switch: the amount set for its source, if any.
            if lowEnabled || reading.balance?.hasLowAmount == true, used >= ClaudeQuotaAlertSettings.lowThreshold,
               Self.isNew(mark: mark(lowKey), resetsAt: reading.resetsAt) {
                newMarks[lowKey] = stamp
                if level == nil { level = .low }
            }
            if let level {
                var alert = ClaudeQuotaAlert(level: level, reading: reading, createdAt: now)
                alert.marks = newMarks
                fired.append(alert)
                Self.logger.notice("quota alert: \(level.rawValue, privacy: .public) \(reading.providerName, privacy: .public) \(reading.label, privacy: .public) used=\(Int(used.rounded()), privacy: .public)")
            }
        }

        if marks != stored { defaults.set(marks, forKey: ClaudeQuotaAlertSettings.marksKey) }
        if playsSound { playSound() }
        guard !fired.isEmpty else { return }
        // Highest level first; one warning line per window. A line it replaces
        // hands over its marks: showing this one covers both.
        for var alert in fired.sorted(by: { Self.rank($0.level) > Self.rank($1.level) }) {
            for old in queue where old.provider == alert.provider && old.kind == alert.kind && old.isWarning {
                alert.marks.merge(old.marks) { new, _ in new }
            }
            queue.removeAll { $0.provider == alert.provider && $0.kind == alert.kind && $0.isWarning }
            queue.append(alert)
        }
        pump()
    }

    /// The alert is on screen now: what it covers counts as shown.
    private func recordShown(_ alert: ClaudeQuotaAlert, now: Date) {
        if !alert.marks.isEmpty {
            let defaults = UserDefaults.standard
            var marks = defaults.dictionary(forKey: ClaudeQuotaAlertSettings.marksKey) as? [String: Double] ?? [:]
            marks.merge(alert.marks) { _, new in new }
            defaults.set(marks, forKey: ClaudeQuotaAlertSettings.marksKey)
        }
        if let key = alert.planKey {
            ClaudeQuotaAlertSettings.lastPlanNotice = .init(key: key, shownAt: now)
        }
    }

    private static func rank(_ level: ClaudeQuotaAlert.Level) -> Int {
        switch level {
        case .reset, .plan: return 0
        case .low: return 1
        case .critical: return 2
        case .exhausted: return 3
        }
    }

    private static func markKey(_ reading: ClaudeQuotaReading, _ level: ClaudeQuotaAlert.Level) -> String {
        "\(reading.provider.storageKey).\(reading.storageLabel).\(level.rawValue)"
    }

    /// No mark, or a mark from another window (reset time further apart than the
    /// tolerance). A mark made without a reset time (-1) does not hold back a
    /// window that has one.
    private static func isNew(mark: Double?, resetsAt: Date?) -> Bool {
        guard let mark else { return true }
        guard let resetsAt else { return false }
        guard mark >= 0 else { return true }
        return abs(resetsAt.timeIntervalSince1970 - mark) > ClaudeQuotaAlertSettings.sameWindowTolerance
    }

    // MARK: - Reset line

    private var resetTimer: Task<Void, Never>?

    private static func watchKey(_ provider: ClaudeQuotaReading.Provider) -> String {
        "\(provider.storageKey).5H"
    }

    /// The tool of a stored watch; nil for a source that was deleted.
    private static func provider(ofWatch key: String) -> ClaudeQuotaReading.Provider? {
        switch key {
        case watchKey(.claude): return .claude
        case watchKey(.codex): return .codex
        default:
            // The same providers the readings have. After a relaunch there are no
            // readings yet, so a group of models is read from the key itself.
            for source in QuotaSourceModel.shared.sources {
                let provider = QuotaSourceModel.provider(of: source)
                if watchKey(provider) == key { return provider }
                let prefix = provider.storageKey + ".", suffix = ".5H"
                guard key.hasPrefix(prefix), key.hasSuffix(suffix), key.count > prefix.count + suffix.count else { continue }
                return QuotaSourceModel.provider(of: source, pool: String(key.dropFirst(prefix.count).dropLast(suffix.count)))
            }
            return nil
        }
    }

    private static var storedWatches: [String: Double] {
        UserDefaults.standard.dictionary(forKey: ClaudeQuotaAlertSettings.resetWatchKey) as? [String: Double] ?? [:]
    }

    private static func store(_ watches: [String: Double]) {
        if watches != storedWatches {
            UserDefaults.standard.set(watches, forKey: ClaudeQuotaAlertSettings.resetWatchKey)
        }
    }

    /// Watches the reset time of each used 5-hour window, and shows the line
    /// when the next window shows up before the stored time.
    private func trackResets(_ readings: [ClaudeQuotaReading], now: Date) {
        guard ClaudeQuotaAlertSettings.isResetNoticeEnabled else {
            Self.store([:])
            resetTimer?.cancel()
            resetTimer = nil
            return
        }
        // A watched time that has passed (the timer has not run yet, e.g. just
        // after wake) is shown or dropped first, before a reading of the next
        // window replaces it.
        fireDueResets(now: now)
        var watches = Self.storedWatches
        for reading in readings where !reading.isMissing && reading.kind == .fiveHour {
            let key = Self.watchKey(reading.provider)
            guard let resetsAt = reading.resetsAt else { continue }
            let next = resetsAt.timeIntervalSince1970
            if let watched = watches[key], watched > now.timeIntervalSince1970,
               next - watched > ClaudeQuotaForecast.sameWindowTolerance {
                // The next window already: the watched one has reset.
                watches[key] = nil
                announceReset(reading.provider, at: Date(timeIntervalSince1970: watched), now: now)
            }
            if resetsAt > now, reading.usedPercentage > 0 {
                watches[key] = next
            }
        }
        Self.store(watches)
        fireDueResets(now: now)
    }

    /// Shows the line for every watched reset time that has passed (at most
    /// `resetGrace` ago) and waits for the next one.
    private func fireDueResets(now: Date = Date()) {
        resetTimer?.cancel()
        resetTimer = nil
        guard ClaudeQuotaAlertSettings.isResetNoticeEnabled else { return }
        var watches = Self.storedWatches
        for (key, watched) in watches where watched <= now.timeIntervalSince1970 {
            watches[key] = nil
            let resetsAt = Date(timeIntervalSince1970: watched)
            guard let provider = Self.provider(ofWatch: key) else { continue }
            if now.timeIntervalSince(resetsAt) <= ClaudeQuotaAlertSettings.resetGrace {
                announceReset(provider, at: resetsAt, now: now)
            } else {
                Self.logger.notice("quota alert: reset \(key, privacy: .public) missed by \(Int(now.timeIntervalSince(resetsAt)), privacy: .public)s, dropped")
            }
        }
        Self.store(watches)
        guard let next = watches.values.min() else { return }
        let delay = max(1, next - now.timeIntervalSince1970 + 1)
        resetTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.fireDueResets()
        }
    }

    private func announceReset(_ provider: ClaudeQuotaReading.Provider, at resetsAt: Date, now: Date) {
        let alert = ClaudeQuotaAlert(resetOf: provider, at: resetsAt, createdAt: now)
        Self.logger.notice("quota alert: reset \(alert.providerName, privacy: .public) 5H")
        // The old window's warnings no longer hold.
        queue.removeAll { $0.provider == provider && $0.kind == .fiveHour }
        queue.append(alert)
        pump()
    }

    // MARK: - Plan suggestion

    /// Queues the plan suggestion line (ClaudePlanNotice decided it is due).
    /// `key` is stored as shown when the line shows (nil: debug, not stored).
    /// The same suggestion asked again while it waits keeps its place.
    func showPlanNotice(_ message: ClaudePlanNotice.Message, key: String? = nil, now: Date = Date()) {
        if let key, let waiting = queue.first(where: { $0.level == .plan }), waiting.planKey == key, waiting.planMessage == message {
            return
        }
        queue.removeAll { $0.level == .plan }
        queue.append(ClaudeQuotaAlert(plan: message, key: key, createdAt: now))
        Self.logger.notice("quota alert: plan \(String(describing: message), privacy: .public)")
        pump()
    }

    // MARK: - Showing

    /// kxisland: a line is waiting (weather and score lines let it go first).
    var hasWaitingLine: Bool { !queue.isEmpty }

    /// Something else is using the row under the camera (HUD, song title,
    /// device line) or the whole first row (the Mac's charging notice), or
    /// the notch is open / hidden, or the first-launch animation runs (the
    /// conditions ContentView draws the line under).
    private var isBlocked: Bool {
        let coordinator = BoringViewCoordinator.shared
        if coordinator.sneakPeek.show || (coordinator.expandingView.show && coordinator.expandingView.type == .battery) {
            return true
        }
        if coordinator.helloAnimationRunning { return true }
        if DeviceBatteryModel.shared.banner != nil || DeviceBatteryModel.shared.hasWaitingBanner { return true } // devices go first
        if WeatherAlertModel.shared.current != nil { return true } // weather alert line showing
        if SportsAlertModel.shared.current != nil { return true } // score line showing
        if ClaudeCompletionLineModel.shared.current != nil { return true } // "finished" line showing: not covered
        if let vm = ClaudeNotchRegistry.shared.selectedViewModel, vm.hideOnClosed || vm.notchState == .open {
            return true
        }
        return false
    }

    private func pump() {
        guard current == nil, !queue.isEmpty else { return }
        let now = Date()
        // Its window reset while it waited: the numbers no longer hold.
        queue.removeAll { alert in
            if alert.level == .reset {
                return now.timeIntervalSince(alert.createdAt) > ClaudeQuotaAlertSettings.resetLineExpiry
            }
            if alert.level == .plan {
                return now.timeIntervalSince(alert.createdAt) > ClaudeQuotaAlertSettings.planLineExpiry
            }
            return alert.resetsAt.map { $0 <= now } ?? false
        }
        guard !queue.isEmpty else { return }
        if isBlocked {
            // Waits however long the notch stays open. Retried on coordinator /
            // device changes; a timer covers the notch closing.
            guard !retryScheduled else { return }
            retryScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + ClaudeQuotaAlertSettings.blockedRetry) { [weak self] in
                self?.retryScheduled = false
                self?.pump()
            }
            return
        }
        let next = queue.removeFirst()
        current = next
        recordShown(next, now: now)
        if next.level == .reset { ClaudeQuotaModel.shared.holdFiveHour(of: next.provider) }
        Self.logger.notice("quota alert: show \(next.level.rawValue, privacy: .public) \(next.providerName, privacy: .public) \(next.label, privacy: .public)")
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(ClaudeQuotaAlertSettings.bannerSeconds))
            guard !Task.isCancelled, let self else { return }
            self.current = nil
            try? await Task.sleep(for: .milliseconds(400))
            self.pump()
        }
    }

    // MARK: - Sound

    /// Plays the bundled sound once (also the Settings "Play sound" button).
    @discardableResult
    func playSound() -> Bool {
        guard let url = Bundle.main.url(
            forResource: ClaudeQuotaAlertSettings.soundName,
            withExtension: ClaudeQuotaAlertSettings.soundExtension
        ), let sound = NSSound(contentsOf: url, byReference: true) else {
            Self.logger.error("quota alert: sound file missing")
            return false
        }
        self.sound?.stop()
        self.sound = sound
        let started = sound.play()
        Self.logger.notice("quota alert: sound started=\(started, privacy: .public) duration=\(sound.duration, privacy: .public)s")
        return started
    }

    #if DEBUG
    /// Debug only: show an alert now without touching the marks.
    func debugShow(_ level: ClaudeQuotaAlert.Level, reading: ClaudeQuotaReading) {
        if level == .reset {
            queue.append(ClaudeQuotaAlert(resetOf: reading.provider, at: Date()))
        } else {
            queue.append(ClaudeQuotaAlert(level: level, reading: reading))
        }
        pump()
    }

    func debugClearMarks() {
        UserDefaults.standard.removeObject(forKey: ClaudeQuotaAlertSettings.marksKey)
        UserDefaults.standard.removeObject(forKey: ClaudeQuotaAlertSettings.resetWatchKey)
    }

    var debugState: String {
        let marks = UserDefaults.standard.dictionary(forKey: ClaudeQuotaAlertSettings.marksKey) as? [String: Double] ?? [:]
        let text = marks.sorted { $0.key < $1.key }.map { "\($0.key)=\(Int($0.value))" }.joined(separator: " ")
        let now = Date().timeIntervalSince1970
        let watches = Self.storedWatches.sorted { $0.key < $1.key }.map { "\($0.key)=in\(Int(($0.value - now).rounded()))s" }.joined(separator: " ")
        return "low=\(ClaudeQuotaAlertSettings.isLowEnabled) critical=\(ClaudeQuotaAlertSettings.isCriticalEnabled) sound=\(ClaudeQuotaAlertSettings.isExhaustedSoundEnabled) reset=\(ClaudeQuotaAlertSettings.isResetNoticeEnabled) plan=\(ClaudeQuotaAlertSettings.isPlanNoticeEnabled) planLast=\(ClaudeQuotaAlertSettings.lastPlanNotice.map { "\($0.key)@\(Int(Date().timeIntervalSince($0.shownAt)))s ago" } ?? "-") current=\(current.map { "\($0.level.rawValue) \($0.providerName) \($0.label)" } ?? "-") queue=\(queue.count) marks=[\(text)] watches=[\(watches)] timer=\(resetTimer != nil)"
    }
    #endif
}

// MARK: - Views

enum ClaudeQuotaAlertStyle {
    static let low = Color(.sRGB, red: 1, green: 0.62, blue: 0.04, opacity: 1)
    static let usedUp = Color(.sRGB, red: 1, green: 0.27, blue: 0.23, opacity: 1)
    static let reset = Color(.sRGB, red: 0.2, green: 0.84, blue: 0.45, opacity: 1)
    static let plan = Color(.sRGB, red: 0.39, green: 0.82, blue: 1, opacity: 1)
}

/// The line under the camera for a usage alert or a reset.
struct ClaudeQuotaAlertBanner: View {
    let alert: ClaudeQuotaAlert
    @State private var bounce = 0
    @State private var glow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tint: Color { alert.tint }

    private var symbol: String {
        if alert.level == .reset { return "arrow.counterclockwise.circle.fill" }
        if alert.level == .plan { return "lightbulb.fill" }
        return alert.isUsedUp ? "xmark.octagon.fill" : "exclamationmark.triangle.fill"
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .symbolEffect(.bounce, value: bounce)
            if alert.level == .reset {
                Text(String(localized: "\(alert.providerName) 5-hour quota has reset"))
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            } else if let message = alert.planMessage {
                Text(Self.text(message))
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            } else {
                Text(verbatim: "\(alert.providerName) \(alert.label)")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .layoutPriority(0)
                Spacer(minLength: 4)
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(valueText(now: context.date))
                        .font(.system(size: 12, weight: .bold, design: .monospaced).monospacedDigit())
                        .lineLimit(1)
                }
                .layoutPriority(1)
            }
        }
        .foregroundStyle(tint)
        .shadow(color: tint.opacity(glow ? 0.9 : 0), radius: glow ? 5 : 0)
        .padding(.horizontal, 6)
        // Ideal width 0: the row takes the width of the first row instead of widening the notch.
        .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
        .frame(height: 18)
        .padding(.bottom, 10)
        .accessibilityElement(children: .combine)
        .onAppear {
            guard !reduceMotion else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                bounce += 1
                withAnimation(.easeInOut(duration: 0.35).repeatCount(5, autoreverses: true)) { glow = true }
            }
        }
    }

    /// "Ran out 2 days early last week: consider Max".
    static func text(_ message: ClaudePlanNotice.Message) -> String {
        switch message {
        case let .ranOutEarly(days, plan):
            return String(localized: "Ran out \(ClaudeQuotaRecordPane.oneDecimal(days)) days early last week: consider \(plan.displayName)")
        case let .fiveHourOften(plan):
            return String(localized: "5-hour quota often runs out: consider \(plan.displayName)")
        case let .oftenShort(plan):
            return String(localized: "Quota often runs short: consider \(plan.displayName)")
        case let .lighterWouldDo(plan):
            return String(localized: "Light use lately: \(plan.displayName) may do")
        }
    }

    private func valueText(now: Date) -> String {
        if let balance = alert.balanceText { return String(localized: "\(balance) left") }
        if alert.isUsedUp {
            guard let resetsAt = alert.resetsAt else { return String(localized: "Used up") }
            return String(localized: "Used up · \(ClaudeQuotaGauge.countdown(until: resetsAt, now: now))")
        }
        let used = min(Int(alert.usedPercentage.rounded()), 99)
        return String(localized: "\(100 - used)% left")
    }
}

/// Flash played on a gauge when its window alerts: a pop and three red pulses.
struct ClaudeQuotaAlertFlash: ViewModifier {
    let trigger: Int
    let tint: Color

    private struct Values {
        var scale: CGFloat = 1
        var glow: Double = 0
    }

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: Values(), trigger: trigger) { view, values in
            view
                .scaleEffect(values.scale)
                .shadow(color: tint.opacity(values.glow), radius: 2 + 5 * values.glow)
                .shadow(color: tint.opacity(values.glow * 0.6), radius: 1)
        } keyframes: { _ in
            KeyframeTrack(\.scale) {
                SpringKeyframe(1.18, duration: 0.25, spring: .bouncy)
                SpringKeyframe(1, duration: 0.45, spring: .smooth)
            }
            KeyframeTrack(\.glow) {
                CubicKeyframe(1, duration: 0.25)
                CubicKeyframe(0.15, duration: 0.3)
                CubicKeyframe(1, duration: 0.25)
                CubicKeyframe(0.15, duration: 0.3)
                CubicKeyframe(1, duration: 0.25)
                CubicKeyframe(0, duration: 0.4)
            }
        }
    }
}
