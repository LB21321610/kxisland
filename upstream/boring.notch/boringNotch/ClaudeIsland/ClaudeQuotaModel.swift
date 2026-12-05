//
//  ClaudeQuotaModel.swift
//  boringNotch
//
//  kxisland: Claude usage (rate limit) reading for the quota gauge shown next
//  to music in the closed notch. The data comes from the cache file written by
//  the Claude Code statusLine script (`/tmp/open-island-rl.json`); this model
//  only reads it on a timer.
//

import AppKit
import Combine
import Foundation
import OpenIslandCore

enum ClaudeQuotaWindowChoice: String, CaseIterable, Identifiable {
    /// 5-hour gauge left of the camera, 7-day gauge right of it.
    case both
    case fiveHour
    case sevenDay
    case higher

    var id: String { rawValue }

    var title: String {
        switch self {
        case .both: return "Both (5 hours left, 7 days right)"
        case .fiveHour: return "5 hours"
        case .sevenDay: return "7 days"
        case .higher: return "Whichever is higher"
        }
    }
}

enum ClaudeQuotaPaletteChoice: String, CaseIterable, Identifiable {
    case neon
    case signal
    case aurora

    var id: String { rawValue }

    var title: String {
        switch self {
        case .neon: return "Neon"
        case .signal: return "Signal"
        case .aurora: return "Aurora"
        }
    }
}

enum ClaudeQuotaValueChoice: String, CaseIterable, Identifiable {
    case used
    case remaining

    var id: String { rawValue }

    var title: String {
        switch self {
        case .used: return "Used"
        case .remaining: return "Remaining"
        }
    }
}

enum ClaudeQuotaSettings {
    static let enabledKey = "kxisland.quotaBarEnabled"
    static let windowKey = "kxisland.quotaBarWindow"
    static let paletteKey = "kxisland.quotaBarPalette"
    static let valueKey = "kxisland.quotaBarValue"
    static let refreshSecondsKey = "kxisland.quotaRefreshSeconds"

    static let refreshChoices = [15, 30, 60, 120, 300, 600]
    static let defaultRefreshSeconds = 60

    /// Data older than this is shown greyed out.
    static let staleAfter: TimeInterval = 30 * 60

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static var window: ClaudeQuotaWindowChoice {
        UserDefaults.standard.string(forKey: windowKey).flatMap(ClaudeQuotaWindowChoice.init(rawValue:)) ?? .both
    }

    static var palette: ClaudeQuotaPaletteChoice {
        UserDefaults.standard.string(forKey: paletteKey).flatMap(ClaudeQuotaPaletteChoice.init(rawValue:)) ?? .neon
    }

    static var value: ClaudeQuotaValueChoice {
        UserDefaults.standard.string(forKey: valueKey).flatMap(ClaudeQuotaValueChoice.init(rawValue:)) ?? .used
    }

    static var refreshSeconds: Int {
        let value = UserDefaults.standard.integer(forKey: refreshSecondsKey)
        return refreshChoices.contains(value) ? value : defaultRefreshSeconds
    }
}

/// The window the gauge shows, resolved from the settings.
struct ClaudeQuotaReading: Equatable {
    enum Kind: Equatable {
        case fiveHour
        case sevenDay
    }

    let kind: Kind
    let usedPercentage: Double
    let resetsAt: Date?
    /// No data for this window (only used in "both" mode): shown as an empty track.
    var isMissing = false

    static func missing(_ kind: Kind) -> Self {
        Self(kind: kind, usedPercentage: 0, resetsAt: nil, isMissing: true)
    }

    var label: String { kind == .fiveHour ? "5H" : "7D" }
    var spokenWindow: String { kind == .fiveHour ? "5-hour" : "7-day" }

    func isPastReset(now: Date) -> Bool {
        guard let resetsAt else { return false }
        return resetsAt <= now
    }
}

@MainActor
final class ClaudeQuotaModel: ObservableObject {
    static let shared = ClaudeQuotaModel()

    @Published private(set) var snapshot: ClaudeUsageSnapshot?
    @Published private(set) var isEnabled = ClaudeQuotaSettings.isEnabled
    @Published private(set) var window = ClaudeQuotaSettings.window
    @Published private(set) var palette = ClaudeQuotaSettings.palette
    @Published private(set) var value = ClaudeQuotaSettings.value
    @Published private(set) var refreshSeconds = ClaudeQuotaSettings.refreshSeconds
    private(set) var lastReadAt: Date?

    private var timerTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var isStarted = false

    private init() {}

    // MARK: - Lifecycle

    func start() {
        guard !isStarted else { return }
        isStarted = true

        observers.append(NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { ClaudeQuotaModel.shared.settingsDidChange() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                ClaudeQuotaModel.shared.reloadNow(reason: "wake")
            }
        })

        restartTimer()
    }

    /// Reads the cache file now (settings "Refresh now" button, debug command).
    func reloadNow(reason: String) {
        guard isEnabled else { return }
        ClaudeIslandModel.logger.info("quota: reload requested (\(reason, privacy: .public))")
        load()
    }

    private func settingsDidChange() {
        let enabled = ClaudeQuotaSettings.isEnabled
        let window = ClaudeQuotaSettings.window
        let palette = ClaudeQuotaSettings.palette
        let refresh = ClaudeQuotaSettings.refreshSeconds

        if window != self.window { self.window = window }
        if palette != self.palette { self.palette = palette }
        let value = ClaudeQuotaSettings.value
        if value != self.value { self.value = value }

        if enabled != isEnabled || refresh != refreshSeconds {
            isEnabled = enabled
            refreshSeconds = refresh
            restartTimer()
        }
    }

    private func restartTimer() {
        timerTask?.cancel()
        timerTask = nil
        guard isEnabled else {
            ClaudeIslandModel.logger.info("quota: disabled, timer stopped")
            return
        }
        let interval = refreshSeconds
        ClaudeIslandModel.logger.info("quota: timer every \(interval, privacy: .public)s")
        timerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.load()
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func load() {
        loadTask?.cancel()
        loadTask = Task { @MainActor [weak self] in
            let result: Result<ClaudeUsageSnapshot?, Error> = await Task.detached(priority: .utility) {
                Result { try ClaudeUsageLoader.load() }
            }.value
            guard let self, !Task.isCancelled else { return }
            self.lastReadAt = Date()
            switch result {
            case let .success(snapshot):
                let changed = snapshot != self.snapshot
                if changed { self.snapshot = snapshot }
                ClaudeIslandModel.logger.info("quota: read 5h=\(snapshot?.fiveHour?.usedPercentage ?? -1, privacy: .public) 7d=\(snapshot?.sevenDay?.usedPercentage ?? -1, privacy: .public) changed=\(changed, privacy: .public)")
            case let .failure(error):
                // Keep the last good value (the file may be mid-write).
                ClaudeIslandModel.logger.info("quota: read failed \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: - Derived state

    /// Gauge left of the camera ("both" mode only) and right of it.
    /// Both nil when the selected window(s) have no data.
    var readings: (left: ClaudeQuotaReading?, right: ClaudeQuotaReading?) {
        guard isEnabled, let snapshot else { return (nil, nil) }
        guard window == .both else { return (nil, reading) }
        if snapshot.fiveHour == nil && snapshot.sevenDay == nil { return (nil, nil) }
        let five = snapshot.fiveHour.map {
            ClaudeQuotaReading(kind: .fiveHour, usedPercentage: $0.usedPercentage, resetsAt: $0.resetsAt)
        } ?? .missing(.fiveHour)
        let seven = snapshot.sevenDay.map {
            ClaudeQuotaReading(kind: .sevenDay, usedPercentage: $0.usedPercentage, resetsAt: $0.resetsAt)
        } ?? .missing(.sevenDay)
        return (five, seven)
    }

    /// The single window shown in the one-gauge modes, or nil when it has no data.
    private var reading: ClaudeQuotaReading? {
        guard let snapshot else { return nil }
        let five = snapshot.fiveHour.map {
            ClaudeQuotaReading(kind: .fiveHour, usedPercentage: $0.usedPercentage, resetsAt: $0.resetsAt)
        }
        let seven = snapshot.sevenDay.map {
            ClaudeQuotaReading(kind: .sevenDay, usedPercentage: $0.usedPercentage, resetsAt: $0.resetsAt)
        }
        switch window {
        case .both:
            return nil
        case .fiveHour:
            return five
        case .sevenDay:
            return seven
        case .higher:
            let now = Date()
            let candidates = [five, seven].compactMap { $0 }
            // Prefer windows whose reset time has not passed yet.
            let current = candidates.filter { !$0.isPastReset(now: now) }
            let pool = current.isEmpty ? candidates : current
            return pool.max { $0.usedPercentage < $1.usedPercentage }
        }
    }

    var isGaugeVisible: Bool {
        readings.right != nil
    }

    func isStale(now: Date) -> Bool {
        guard let cachedAt = snapshot?.cachedAt else { return false }
        return now.timeIntervalSince(cachedAt) > ClaudeQuotaSettings.staleAfter
    }
}
