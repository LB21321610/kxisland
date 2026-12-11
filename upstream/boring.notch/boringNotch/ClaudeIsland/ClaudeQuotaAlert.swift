//
//  ClaudeQuotaAlert.swift
//  boringNotch
//
//  kxisland: usage alerts for every Claude and Codex window that is read.
//
//  - Low (20% or less left, on by default, no sound): the matching gauge in the closed
//    notch flashes once; when that gauge is not on screen, a short line
//    appears under the camera instead (the device banner row).
//  - Used up (on by default): plays the bundled sound once, with the same
//    flash / line.
//  - Each alert fires once per window: a mark keyed by tool, window and level
//    stores the window's reset time (UserDefaults, so a relaunch does not
//    repeat it). A new reset time, or usage dropping 5 points below the
//    threshold, lets it fire again.
//  - An alert that cannot show yet (notch open, full-screen app, HUD) waits
//    until it can, so the mark never covers an alert nobody saw. It is
//    dropped only when its window resets or usage falls back below the
//    threshold.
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
    /// [String: Double]: "<tool>.<window>.<level>" -> reset time (seconds
    /// since 1970), or -1 when the window has no reset time.
    static let marksKey = "kxisland.quotaAlertMarks"

    /// Used percentage at which the low alert fires (20% or less left).
    static let lowThreshold = 80.0
    static let exhaustedThreshold = 100.0
    /// Usage this far below a threshold lets that alert fire again.
    static let rearmMargin = 5.0
    /// Reset times closer than this are the same window (sources round differently).
    static let sameWindowTolerance: TimeInterval = 60 * 60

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

    /// Either alert is on: usage of both tools is read even when nothing shows it.
    static var isAnyEnabled: Bool { isLowEnabled || isExhaustedSoundEnabled }
}

struct ClaudeQuotaAlert: Identifiable, Equatable {
    enum Level: String { case low, exhausted }

    let id = UUID()
    let level: Level
    let provider: ClaudeQuotaReading.Provider
    let kind: ClaudeQuotaReading.Kind
    let label: String
    let usedPercentage: Double
    let resetsAt: Date?
    let createdAt: Date

    init(level: Level, reading: ClaudeQuotaReading, createdAt: Date = Date()) {
        self.level = level
        provider = reading.provider
        kind = reading.kind
        label = reading.label
        usedPercentage = reading.usedPercentage
        resetsAt = reading.resetsAt
        self.createdAt = createdAt
    }

    var providerName: String { provider == .codex ? "Codex" : "Claude" }
    var isUsedUp: Bool { usedPercentage >= ClaudeQuotaAlertSettings.exhaustedThreshold }

    /// The gauge showing this window.
    func matches(_ reading: ClaudeQuotaReading) -> Bool {
        !reading.isMissing && reading.provider == provider && reading.kind == kind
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
        let coordinator = BoringViewCoordinator.shared
        coordinator.$sneakPeek
            .combineLatest(coordinator.$expandingView, DeviceBatteryModel.shared.$banner)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _ in self?.pump() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                let enabled = ClaudeQuotaAlertSettings.isLowEnabled
                if self?.isLowEnabled != enabled { self?.isLowEnabled = enabled }
            }
            .store(in: &cancellables)
    }

    // MARK: - Evaluation

    /// Checks every window that was read (both tools, all windows).
    func evaluate(_ readings: [ClaudeQuotaReading], now: Date = Date()) {
        let lowEnabled = ClaudeQuotaAlertSettings.isLowEnabled
        let soundEnabled = ClaudeQuotaAlertSettings.isExhaustedSoundEnabled
        let defaults = UserDefaults.standard
        let stored = defaults.dictionary(forKey: ClaudeQuotaAlertSettings.marksKey) as? [String: Double] ?? [:]
        var marks = stored
        var fired: [ClaudeQuotaAlert] = []
        var playsSound = false

        for reading in readings where !reading.isMissing {
            if reading.isPastReset(now: now) { continue }
            if let cachedAt = reading.cachedAt, now.timeIntervalSince(cachedAt) > ClaudeQuotaSettings.staleAfter { continue }
            let used = reading.usedPercentage
            let lowKey = Self.markKey(reading, .low)
            let exhaustedKey = Self.markKey(reading, .exhausted)
            if used < ClaudeQuotaAlertSettings.lowThreshold - ClaudeQuotaAlertSettings.rearmMargin {
                marks[lowKey] = nil
                queue.removeAll { $0.matches(reading) }
            }
            if used < ClaudeQuotaAlertSettings.exhaustedThreshold - ClaudeQuotaAlertSettings.rearmMargin {
                marks[exhaustedKey] = nil
                queue.removeAll { $0.matches(reading) && $0.level == .exhausted }
            }
            let stamp = reading.resetsAt.map(\.timeIntervalSince1970) ?? -1

            var level: ClaudeQuotaAlert.Level?
            if soundEnabled, used >= ClaudeQuotaAlertSettings.exhaustedThreshold,
               Self.isNew(mark: marks[exhaustedKey], resetsAt: reading.resetsAt) {
                marks[exhaustedKey] = stamp
                playsSound = true
                level = .exhausted
            }
            if lowEnabled, used >= ClaudeQuotaAlertSettings.lowThreshold,
               Self.isNew(mark: marks[lowKey], resetsAt: reading.resetsAt) {
                marks[lowKey] = stamp
                if level == nil { level = .low }
            } else if level == .exhausted, lowEnabled {
                // Used up already covers "low" for this window.
                marks[lowKey] = stamp
            }
            if let level {
                fired.append(ClaudeQuotaAlert(level: level, reading: reading, createdAt: now))
                Self.logger.notice("quota alert: \(level.rawValue, privacy: .public) \(reading.providerName, privacy: .public) \(reading.label, privacy: .public) used=\(Int(used.rounded()), privacy: .public)")
            }
        }

        if marks != stored { defaults.set(marks, forKey: ClaudeQuotaAlertSettings.marksKey) }
        if playsSound { playSound() }
        guard !fired.isEmpty else { return }
        // Used up first; one line per window.
        for alert in fired.sorted(by: { $0.level == .exhausted && $1.level != .exhausted }) {
            queue.removeAll { $0.provider == alert.provider && $0.kind == alert.kind }
            queue.append(alert)
        }
        pump()
    }

    private static func markKey(_ reading: ClaudeQuotaReading, _ level: ClaudeQuotaAlert.Level) -> String {
        "\(reading.provider == .codex ? "codex" : "claude").\(reading.label).\(level.rawValue)"
    }

    /// No mark, or a mark from another window (reset time further apart than the tolerance).
    private static func isNew(mark: Double?, resetsAt: Date?) -> Bool {
        guard let mark else { return true }
        guard let resetsAt, mark >= 0 else { return false }
        return abs(resetsAt.timeIntervalSince1970 - mark) > ClaudeQuotaAlertSettings.sameWindowTolerance
    }

    // MARK: - Showing

    /// Something else is using the row under the camera (HUD, song title,
    /// device line) or the whole first row (the Mac's charging notice), or
    /// the notch is open / hidden.
    private var isBlocked: Bool {
        let coordinator = BoringViewCoordinator.shared
        if coordinator.sneakPeek.show || (coordinator.expandingView.show && coordinator.expandingView.type == .battery) {
            return true
        }
        if DeviceBatteryModel.shared.banner != nil { return true }
        if let vm = ClaudeNotchRegistry.shared.selectedViewModel, vm.hideOnClosed || vm.notchState == .open {
            return true
        }
        return false
    }

    private func pump() {
        guard current == nil, !queue.isEmpty else { return }
        let now = Date()
        // Its window reset while it waited: the numbers no longer hold.
        queue.removeAll { alert in alert.resetsAt.map { $0 <= now } ?? false }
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
        queue.append(ClaudeQuotaAlert(level: level, reading: reading))
        pump()
    }

    func debugClearMarks() {
        UserDefaults.standard.removeObject(forKey: ClaudeQuotaAlertSettings.marksKey)
    }

    var debugState: String {
        let marks = UserDefaults.standard.dictionary(forKey: ClaudeQuotaAlertSettings.marksKey) as? [String: Double] ?? [:]
        let text = marks.sorted { $0.key < $1.key }.map { "\($0.key)=\(Int($0.value))" }.joined(separator: " ")
        return "low=\(ClaudeQuotaAlertSettings.isLowEnabled) sound=\(ClaudeQuotaAlertSettings.isExhaustedSoundEnabled) current=\(current.map { "\($0.level.rawValue) \($0.providerName) \($0.label)" } ?? "-") queue=\(queue.count) marks=[\(text)]"
    }
    #endif
}

// MARK: - Views

enum ClaudeQuotaAlertStyle {
    static let low = Color(.sRGB, red: 1, green: 0.62, blue: 0.04, opacity: 1)
    static let usedUp = Color(.sRGB, red: 1, green: 0.27, blue: 0.23, opacity: 1)
}

/// The line under the camera when the alerting window's gauge is not on screen.
struct ClaudeQuotaAlertBanner: View {
    let alert: ClaudeQuotaAlert
    @State private var bounce = 0
    @State private var glow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tint: Color { alert.isUsedUp ? ClaudeQuotaAlertStyle.usedUp : ClaudeQuotaAlertStyle.low }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: alert.isUsedUp ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .semibold))
                .symbolEffect(.bounce, value: bounce)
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

    private func valueText(now: Date) -> String {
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
