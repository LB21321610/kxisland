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
        case .both: return String(localized: "Both (5 hours left, 7 days right)")
        case .fiveHour: return String(localized: "5 hours")
        case .sevenDay: return String(localized: "7 days")
        case .higher: return String(localized: "Whichever is higher")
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
        case .neon: return String(localized: "Neon")
        case .signal: return String(localized: "Signal")
        case .aurora: return String(localized: "Aurora")
        }
    }
}

enum ClaudeQuotaValueChoice: String, CaseIterable, Identifiable {
    case used
    case remaining

    var id: String { rawValue }

    var title: String {
        switch self {
        case .used: return String(localized: "Used")
        case .remaining: return String(localized: "Remaining")
        }
    }
}

enum ClaudeQuotaSettings {
    static let enabledKey = "kxisland.quotaBarEnabled"
    static let windowKey = "kxisland.quotaBarWindow"
    static let paletteKey = "kxisland.quotaBarPalette"
    static let valueKey = "kxisland.quotaBarValue"
    static let refreshSecondsKey = "kxisland.quotaRefreshSeconds"
    /// Read usage from the Claude account (Claude Code login in the Keychain).
    static let useAccountKey = "kxisland.quotaUseAccount"
    /// Show the gauges in the closed notch when no music or Claude indicator is shown.
    static let showWhenIdleKey = "kxisland.quotaShowWhenIdle"
    /// When the login has expired, start Claude Code in the background so it
    /// renews it (see ClaudeLoginRenewer).
    static let autoRenewKey = "kxisland.quotaAutoRenew"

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

    static var useAccount: Bool {
        UserDefaults.standard.object(forKey: useAccountKey) as? Bool ?? true
    }

    static var showWhenIdle: Bool {
        UserDefaults.standard.object(forKey: showWhenIdleKey) as? Bool ?? true
    }

    #if DEBUG
    /// Debug only: the account read reports an expired login (tests renewal).
    static let debugTokenExpiredKey = "kxisland.debugTokenExpired"
    #endif

    static var autoRenew: Bool {
        UserDefaults.standard.object(forKey: autoRenewKey) as? Bool ?? true
    }

    /// The account endpoint is asked at most this often, whatever the interval.
    static let minAccountInterval: TimeInterval = 60
    /// Same for "Refresh now" clicks and the read at a reset time.
    static let minManualAccountInterval: TimeInterval = 5

    /// A window's reset time passed: read again this long after it, so the
    /// gauge does not wait for the next timer tick.
    static let resetReadDelay: TimeInterval = 3
    /// If the account still answers with the old window, try again this often,
    /// at most `resetReadRetries` times.
    static let resetRetryDelay: TimeInterval = 20
    static let resetReadRetries = 3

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
    var spokenWindow: String { kind == .fiveHour ? String(localized: "5-hour") : String(localized: "7-day") }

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
    @Published private(set) var useAccount = ClaudeQuotaSettings.useAccount
    @Published private(set) var showWhenIdle = ClaudeQuotaSettings.showWhenIdle
    @Published private(set) var autoRenew = ClaudeQuotaSettings.autoRenew
    @Published private(set) var accountStatus: ClaudeQuotaAccountStatus = .idle
    @Published private(set) var accountCheckedAt: Date?
    /// Where `snapshot` came from: "account" or "status line".
    @Published private(set) var snapshotSource: String?
    /// Extra usage from the account (the status line file has none, so a file
    /// read never clears it). Nil until the account has been read.
    @Published private(set) var extraUsage: ClaudeExtraUsage?
    private(set) var lastReadAt: Date?

    private var timerTask: Task<Void, Never>?
    /// Read scheduled just after the next reset time (see scheduleResetRead).
    private var resetTask: Task<Void, Never>?
    private var resetRetries = 0
    private var loadsInFlight = 0
    private var fileSnapshot: ClaudeUsageSnapshot?
    private var accountSnapshot: ClaudeUsageSnapshot?
    private var accountToken: ClaudeQuotaAccountToken?
    private var lastAccountAttempt: Date?
    private var accountBackoffUntil: Date?
    private var accountBackoff: TimeInterval = 0
    private var observers: [NSObjectProtocol] = []
    private var isStarted = false
    /// The Usage tab is on screen: it needs the quota even when the
    /// closed-notch gauges are turned off.
    private var isUsageTabVisible = false

    /// Usage is read on a timer when the closed-notch gauges are on or the
    /// Usage tab is shown. `isEnabled` alone only decides what the closed
    /// notch shows.
    private var isReading: Bool { isEnabled || isUsageTabVisible }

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
                ClaudeQuotaModel.shared.reloadNow(reason: "wake", userInitiated: false)
            }
        })

        restartTimer()
    }

    /// Reads usage now. `userInitiated` (the "Refresh now" button) skips the
    /// account rate limit and lets macOS ask for Keychain access.
    func reloadNow(reason: String, userInitiated: Bool) {
        guard isReading else { return }
        ClaudeIslandModel.logger.info("quota: reload requested (\(reason, privacy: .public))")
        load(userInitiated: userInitiated)
    }

    /// The Usage tab appeared or went away. With the closed-notch gauges off,
    /// this starts (and stops) the reads the tab needs.
    func setUsageTabVisible(_ visible: Bool) {
        guard visible != isUsageTabVisible else { return }
        let wasReading = isReading
        isUsageTabVisible = visible
        if isReading != wasReading { restartTimer() }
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
        let showWhenIdle = ClaudeQuotaSettings.showWhenIdle
        if showWhenIdle != self.showWhenIdle { self.showWhenIdle = showWhenIdle }
        let autoRenew = ClaudeQuotaSettings.autoRenew
        if autoRenew != self.autoRenew { self.autoRenew = autoRenew }
        let useAccount = ClaudeQuotaSettings.useAccount
        if useAccount != self.useAccount {
            self.useAccount = useAccount
            if !useAccount {
                accountSnapshot = nil
                accountToken = nil
                accountStatus = .idle
                extraUsage = nil
            }
            load(userInitiated: false)
        }

        if enabled != isEnabled || refresh != refreshSeconds {
            isEnabled = enabled
            refreshSeconds = refresh
            restartTimer()
        }
    }

    private func restartTimer() {
        timerTask?.cancel()
        timerTask = nil
        guard isReading else {
            resetTask?.cancel()
            resetTask = nil
            ClaudeIslandModel.logger.info("quota: disabled, timer stopped")
            return
        }
        let interval = refreshSeconds
        ClaudeIslandModel.logger.info("quota: timer every \(interval, privacy: .public)s")
        timerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.load(userInitiated: false)
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    /// `afterReset`: the read scheduled at a reset time. It skips the 60 s
    /// account limit (not the backoff) and never asks for Keychain access.
    private func load(userInitiated: Bool, afterReset: Bool = false) {
        // A background tick never overlaps a read that is still running (for
        // example one waiting on a Keychain dialog). That read reschedules the
        // reset read when it finishes.
        guard userInitiated || loadsInFlight == 0 else { return }
        loadsInFlight += 1
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.loadsInFlight -= 1 }
            await self.readFile()
            if self.shouldAskAccount(userInitiated: userInitiated, afterReset: afterReset) {
                await self.readAccount(userInitiated: userInitiated)
            }
            self.lastReadAt = Date()
            self.publishNewest()
            self.scheduleResetRead()
        }
    }

    /// Reads again just after the earliest reset time of the shown data, so the
    /// gauge goes from "waiting for new data" to the new window within seconds
    /// instead of at the next timer tick. If a reset time has already passed
    /// (the account still answered with the old window), tries a few more times.
    private func scheduleResetRead() {
        resetTask?.cancel()
        resetTask = nil
        guard isReading, let snapshot else { return }
        let now = Date()
        let resets = [snapshot.fiveHour?.resetsAt, snapshot.sevenDay?.resetsAt].compactMap { $0 }
        // A reset time already passed: retry soon (a few times at most).
        var retryDelay: TimeInterval?
        if resets.contains(where: { $0 <= now }) {
            if resetRetries < ClaudeQuotaSettings.resetReadRetries {
                retryDelay = ClaudeQuotaSettings.resetRetryDelay
            }
        } else {
            resetRetries = 0
        }
        let nextDelay = resets.filter { $0 > now }.min()
            .map { $0.timeIntervalSince(now) + ClaudeQuotaSettings.resetReadDelay }
        let isRetry: Bool
        let delay: TimeInterval
        switch (retryDelay, nextDelay) {
        case let (retry?, next?): isRetry = retry <= next; delay = min(retry, next)
        case let (retry?, nil): isRetry = true; delay = retry
        case let (nil, next?): isRetry = false; delay = next
        case (nil, nil): return
        }
        ClaudeIslandModel.logger.info("quota: reset read in \(Int(delay.rounded()), privacy: .public)s\(isRetry ? " (retry)" : "", privacy: .public)")
        resetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            if isRetry { self.resetRetries += 1 }
            ClaudeIslandModel.logger.info("quota: reload requested (reset time)")
            self.load(userInitiated: false, afterReset: true)
        }
    }

    private func readFile() async {
        let result: Result<ClaudeUsageSnapshot?, Error> = await Task.detached(priority: .utility) {
            Result { try ClaudeUsageLoader.load() }
        }.value
        switch result {
        case let .success(snapshot):
            fileSnapshot = snapshot
        case let .failure(error):
            // Keep the last good value (the file may be mid-write).
            ClaudeIslandModel.logger.info("quota: file read failed \(error.localizedDescription, privacy: .public)")
        }
    }

    private func shouldAskAccount(userInitiated: Bool, afterReset: Bool) -> Bool {
        guard useAccount else { return false }
        let now = Date()
        if userInitiated {
            // Repeated clicks re-read the file but do not hammer the endpoint.
            guard let last = lastAccountAttempt else { return true }
            return now.timeIntervalSince(last) >= ClaudeQuotaSettings.minManualAccountInterval
        }
        if let until = accountBackoffUntil, now < until { return false }
        if afterReset {
            guard let last = lastAccountAttempt else { return true }
            return now.timeIntervalSince(last) >= ClaudeQuotaSettings.minManualAccountInterval
        }
        if let last = lastAccountAttempt,
           now.timeIntervalSince(last) < ClaudeQuotaSettings.minAccountInterval { return false }
        return true
    }

    private typealias AccountResult = Result<ClaudeQuotaAccountUsage, ClaudeQuotaAccountFetcher.Failure>

    private func readAccount(userInitiated: Bool) async {
        lastAccountAttempt = Date()
        var result = await fetchAccount(userInitiated: userInitiated)
        // Account reading may have been turned off while waiting (a renewal
        // takes up to ~14 s): its cleanup must not be undone.
        guard useAccount else { return logDroppedAccountResult() }
        // Only the switch decides: with it off, kxisland never starts Claude Code,
        // not even for "Refresh now" (user's choice, 2026-12-06).
        if case .failure(.tokenExpired) = result, autoRenew {
            result = await renewLogin(userInitiated: userInitiated)
            guard useAccount else { return logDroppedAccountResult() }
        }
        finishAccount(result)
    }

    private func logDroppedAccountResult() {
        ClaudeIslandModel.logger.info("quota: account result dropped, account reading is off")
    }

    private func fetchAccount(userInitiated: Bool) async -> AccountResult {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: ClaudeQuotaSettings.debugTokenExpiredKey) {
            return .failure(.tokenExpired)
        }
        #endif
        var usedCachedToken = false
        var token: ClaudeQuotaAccountToken
        if let cached = accountToken, cached.isUsable(at: Date()) {
            token = cached
            usedCachedToken = true
        } else {
            switch await Self.readToken(allowPrompt: userInitiated) {
            case let .success(fresh): token = fresh
            case let .failure(failure): return .failure(failure)
            }
        }

        var result = await ClaudeQuotaAccountFetcher.fetchUsage(token: token)
        if case .failure(.tokenExpired) = result, usedCachedToken {
            // Claude Code may have renewed the login since we read it: read again once.
            accountToken = nil
            switch await Self.readToken(allowPrompt: userInitiated) {
            case let .success(fresh):
                token = fresh
                result = await ClaudeQuotaAccountFetcher.fetchUsage(token: token)
            case let .failure(failure):
                return .failure(failure)
            }
        }
        if case .success = result { accountToken = token }
        return result
    }

    /// The login has expired: let Claude Code renew it in the background, then
    /// read the Keychain and the usage once more.
    private func renewLogin(userInitiated: Bool) async -> AccountResult {
        let renewer = ClaudeLoginRenewer.shared
        if await renewer.isCoolingDown(userInitiated: userInitiated) {
            ClaudeIslandModel.logger.info("quota: renew skipped cooldown")
            // Keep showing why the last attempt failed.
            if case let .renewFailed(reason) = accountStatus { return .failure(.renewFailed(reason)) }
            return .failure(.tokenExpired)
        }
        let previous = accountStatus
        accountStatus = .renewing
        switch await renewer.renew(userInitiated: userInitiated) {
        case .renewed:
            accountToken = nil
            // Turned off meanwhile: do not read the Keychain again (readAccount drops the result).
            guard useAccount else { return .failure(.tokenExpired) }
            let result = await fetchAccount(userInitiated: userInitiated)
            if case .failure(.tokenExpired) = result {
                // The Keychain changed but the login still does not work: do not
                // start Claude Code again on every tick.
                await renewer.startCooldown()
                return .failure(.renewFailed(String(localized: "the renewed login was not accepted")))
            }
            return result
        case .skippedCooldown:
            if case let .renewFailed(reason) = previous { return .failure(.renewFailed(reason)) }
            return .failure(.tokenExpired)
        case .claudeNotFound:
            return .failure(.renewFailed(String(localized: "Claude Code was not found")))
        case let .failed(reason):
            return .failure(.renewFailed(reason.summary))
        }
    }

    private static func readToken(allowPrompt: Bool) async -> Result<ClaudeQuotaAccountToken, ClaudeQuotaAccountFetcher.Failure> {
        await Task.detached(priority: .utility) {
            ClaudeQuotaAccountFetcher.readToken(allowPrompt: allowPrompt)
        }.value
    }

    private func finishAccount(_ result: AccountResult) {
        accountCheckedAt = Date()
        switch result {
        case let .success(usage):
            let snapshot = usage.snapshot
            accountSnapshot = snapshot.isEmpty ? nil : snapshot
            if usage.extra != extraUsage { extraUsage = usage.extra }
            accountBackoff = 0
            accountBackoffUntil = nil
            if accountStatus != .ok { accountStatus = .ok }
            ClaudeIslandModel.logger.info("quota: account 5h=\(snapshot.fiveHour?.usedPercentage ?? -1, privacy: .public) 7d=\(snapshot.sevenDay?.usedPercentage ?? -1, privacy: .public)")
        case let .failure(failure):
            if failure == .tokenExpired { accountToken = nil }
            if failure == .rateLimited {
                accountBackoff = min(max(accountBackoff * 2, 5 * 60), 30 * 60)
                accountBackoffUntil = Date().addingTimeInterval(accountBackoff)
            }
            if accountStatus != failure.status { accountStatus = failure.status }
            ClaudeIslandModel.logger.info("quota: account failed \(String(describing: failure), privacy: .public)")
        }
    }

    /// Shows whichever source is newer: the account or the status line file.
    private func publishNewest() {
        let candidates: [(String, ClaudeUsageSnapshot)] = [
            accountSnapshot.map { ("account", $0) },
            fileSnapshot.map { ("status line", $0) },
        ].compactMap { $0 }
        let newest = candidates.max {
            ($0.1.cachedAt ?? .distantPast) < ($1.1.cachedAt ?? .distantPast)
        }
        let changed = newest?.1 != snapshot
        if changed { snapshot = newest?.1 }
        if newest?.0 != snapshotSource { snapshotSource = newest?.0 }
        ClaudeIslandModel.logger.info("quota: read source=\(newest?.0 ?? "none", privacy: .public) 5h=\(newest?.1.fiveHour?.usedPercentage ?? -1, privacy: .public) 7d=\(newest?.1.sevenDay?.usedPercentage ?? -1, privacy: .public) changed=\(changed, privacy: .public)")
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

    /// Gauges shown on their own in the idle closed notch.
    var isIdleGaugeVisible: Bool {
        showWhenIdle && isGaugeVisible
    }

    func isStale(now: Date) -> Bool {
        guard let cachedAt = snapshot?.cachedAt else { return false }
        return now.timeIntervalSince(cachedAt) > ClaudeQuotaSettings.staleAfter
    }
}
