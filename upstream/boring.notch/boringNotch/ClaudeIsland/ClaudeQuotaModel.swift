//
//  ClaudeQuotaModel.swift
//  boringNotch
//
//  kxisland: Claude usage (rate limit) reading for the quota gauge shown next
//  to music in the closed notch. Three sources, the newest wins: the cache file
//  written by the Claude Code statusLine script (`/tmp/open-island-rl.json`),
//  the Claude account (Claude Code's login in the Keychain), and, when the
//  Keychain cannot be used, Claude Code's own /usage panel
//  (ClaudeCodeUsageProbe, at most every 15 minutes in the background).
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
    /// When the Keychain cannot be used (no access, or the login expired),
    /// read the usage through Claude Code (see ClaudeCodeUsageProbe).
    static let useClaudeCodeKey = "kxisland.quotaUseClaudeCode"
    /// The earlier "Renew the Claude login automatically" switch; its value is
    /// kept until the new switch is set.
    static let legacyAutoRenewKey = "kxisland.quotaAutoRenew"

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
    /// Debug only: the account read reports an expired login (tests reading through Claude Code).
    static let debugTokenExpiredKey = "kxisland.debugTokenExpired"
    /// Debug only: the account read reports HTTP 429 (tests the rate-limit fallback).
    static let debugRateLimitedKey = "kxisland.debugRateLimited"
    /// Debug only: reading the token through /usr/bin/security fails (tests the
    /// Keychain API fallback).
    static let debugSecurityToolFailsKey = "kxisland.debugSecurityToolFails"
    #endif

    static var useClaudeCode: Bool {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: useClaudeCodeKey) as? Bool
            ?? defaults.object(forKey: legacyAutoRenewKey) as? Bool
            ?? true
    }

    /// Background reads through Claude Code start it (~280 MB) for a few
    /// seconds: at most this often (CodexBar's floor), unless a window has
    /// reset since. "Refresh now" always reads.
    static let claudeCodeInterval: TimeInterval = 15 * 60
    /// After a reset time, an early read waits at least this long after the last one.
    static let claudeCodeResetInterval: TimeInterval = 2 * 60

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
    @Published private(set) var useClaudeCode = ClaudeQuotaSettings.useClaudeCode
    @Published private(set) var accountStatus: ClaudeQuotaAccountStatus = .idle
    @Published private(set) var accountCheckedAt: Date?
    /// Where `snapshot` came from: "account", "status line" or "Claude Code".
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
    /// Last usage read through Claude Code, and when.
    private var claudeCodeSnapshot: ClaudeUsageSnapshot?
    private var lastClaudeCodeRead: Date?
    private var accountToken: ClaudeQuotaAccountToken?
    private var lastAccountAttempt: Date?
    private var accountBackoffUntil: Date?
    private var accountBackoff: TimeInterval = 0
    /// Last "Refresh now" that read through Claude Code during the account backoff.
    private var lastBackoffRefresh: Date?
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
    /// 60 s account limit and the Claude Code throttle and lets macOS ask for
    /// Keychain access. It does not skip the backoff after a 429: then the
    /// account is not asked, and the usage is read through Claude Code if that
    /// is on (otherwise only the status line file is read).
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
        let useAccount = ClaudeQuotaSettings.useAccount
        let useClaudeCode = ClaudeQuotaSettings.useClaudeCode
        if useAccount != self.useAccount || useClaudeCode != self.useClaudeCode {
            if !useAccount {
                accountSnapshot = nil
                accountToken = nil
                accountStatus = .idle
                extraUsage = nil
            }
            if !useAccount || !useClaudeCode {
                claudeCodeSnapshot = nil
                lastClaudeCodeRead = nil
            }
            let accountTurnedOn = useAccount && !self.useAccount
            self.useAccount = useAccount
            self.useClaudeCode = useClaudeCode
            // Rate limited: the load below does not ask the account before the
            // backoff ends, so it would not replace a status that no longer
            // fits ("idle" after turning the account on, or "read through
            // Claude Code" after turning that off).
            if isAccountBackedOff, accountTurnedOn || !useClaudeCode, accountStatus != .rateLimited {
                accountStatus = .rateLimited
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
            } else if self.isAccountBackedOff {
                await self.readDuringBackoff(userInitiated: userInitiated)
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
        // Rate limited: nothing asks the endpoint before the backoff ends, not
        // even "Refresh now" (readDuringBackoff reads through Claude Code
        // instead when that is on).
        if isAccountBackedOff { return false }
        if userInitiated {
            // Repeated clicks re-read the file but do not hammer the endpoint.
            guard let last = lastAccountAttempt else { return true }
            return now.timeIntervalSince(last) >= ClaudeQuotaSettings.minManualAccountInterval
        }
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
        let result = await fetchAccount(userInitiated: userInitiated)
        // Account reading may have been turned off while waiting (a Keychain
        // dialog can take long): its cleanup must not be undone.
        guard useAccount else { return logDroppedAccountResult() }
        // Only the switch decides: with it off, kxisland never starts Claude Code,
        // not even for "Refresh now" (user's choice, 2026-12-06).
        if case let .failure(failure) = result, useClaudeCode,
           failure == .needsKeychainAccess || failure == .tokenExpired || failure == .rateLimited {
            ClaudeIslandModel.logger.info("quota: account failed \(String(describing: failure), privacy: .public)")
            if failure == .rateLimited {
                // The login still works: keep the token, just stop asking for a while.
                applyRateLimitBackoff()
            } else {
                accountToken = nil
            }
            await readThroughClaudeCode(after: failure, userInitiated: userInitiated)
            return
        }
        finishAccount(result)
    }

    /// Account reading is on and the endpoint is backed off after a 429.
    private var isAccountBackedOff: Bool {
        guard useAccount, let until = accountBackoffUntil else { return false }
        return Date() < until
    }

    /// 429 from the account endpoint: wait 5 minutes, doubling up to 30.
    private func applyRateLimitBackoff() {
        // Two requests that overlapped (a background read and "Refresh now")
        // can both get the 429: one burst doubles the backoff only once.
        if let until = accountBackoffUntil, Date() < until {
            ClaudeIslandModel.logger.info("quota: account already backed off")
            return
        }
        accountBackoff = min(max(accountBackoff * 2, 5 * 60), 30 * 60)
        accountBackoffUntil = Date().addingTimeInterval(accountBackoff)
        ClaudeIslandModel.logger.info("quota: account backoff \(Int(self.accountBackoff), privacy: .public)s")
    }

    /// A read while the account endpoint is backed off: the endpoint is not
    /// asked, not even by "Refresh now". The usage is read through Claude Code
    /// if that is on; in the background with readThroughClaudeCode's own
    /// throttle, so a window that resets during the backoff is still read early.
    private func readDuringBackoff(userInitiated: Bool) async {
        if userInitiated {
            let left = Int((accountBackoffUntil ?? Date()).timeIntervalSinceNow.rounded())
            ClaudeIslandModel.logger.info("quota: account skipped backoff \(left, privacy: .public)s left")
        }
        guard useAccount, useClaudeCode else { return }
        if userInitiated {
            // Repeated clicks do not start Claude Code again and again.
            let now = Date()
            if let last = lastBackoffRefresh,
               now.timeIntervalSince(last) < ClaudeQuotaSettings.minManualAccountInterval { return }
            lastBackoffRefresh = now
        }
        await readThroughClaudeCode(after: .rateLimited, userInitiated: userInitiated)
    }

    private func logDroppedAccountResult() {
        ClaudeIslandModel.logger.info("quota: account result dropped, account reading is off")
    }

    private func fetchAccount(userInitiated: Bool) async -> AccountResult {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: ClaudeQuotaSettings.debugTokenExpiredKey) {
            return .failure(.tokenExpired)
        }
        if UserDefaults.standard.bool(forKey: ClaudeQuotaSettings.debugRateLimitedKey) {
            return .failure(.rateLimited)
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

    /// The account could not be read (Keychain not usable, login expired, or
    /// rate limited): read the usage from Claude Code's /usage panel instead
    /// (in the background at most every `claudeCodeInterval`).
    private func readThroughClaudeCode(after failure: ClaudeQuotaAccountFetcher.Failure,
                                       userInitiated: Bool) async {
        let probe = ClaudeCodeUsageProbe.shared
        var skip = userInitiated ? nil : claudeCodeSkipReason(now: Date())
        if skip == nil, await probe.isCoolingDown(userInitiated: userInitiated) { skip = "cooldown" }
        if let skip {
            ClaudeIslandModel.logger.info("quota: claude code skipped \(skip, privacy: .public)")
            // Keep showing the last result of reading through Claude Code.
            if case .claudeCodeFailed = accountStatus { return }
            let status: ClaudeQuotaAccountStatus = claudeCodeSnapshot != nil ? Self.viaClaudeCodeStatus(after: failure) : failure.status
            if accountStatus != status { accountStatus = status }
            accountCheckedAt = checkedAt(for: status)
            return
        }

        let previous = accountStatus
        accountStatus = .readingViaClaudeCode
        let outcome = await probe.read(userInitiated: userInitiated)
        // Turned off meanwhile: settingsDidChange already cleaned up.
        guard useAccount, useClaudeCode else {
            if accountStatus == .readingViaClaudeCode { accountStatus = useAccount ? failure.status : .idle }
            return logDroppedAccountResult()
        }
        switch outcome {
        case let .usage(reading, _):
            let now = Date()
            let snapshot = ClaudeUsageSnapshot(
                fiveHour: reading.session.map { ClaudeUsageWindow(usedPercentage: $0.usedPercentage, resetsAt: $0.resetsAt) },
                sevenDay: reading.week.map { ClaudeUsageWindow(usedPercentage: $0.usedPercentage, resetsAt: $0.resetsAt) },
                cachedAt: now
            )
            claudeCodeSnapshot = snapshot
            lastClaudeCodeRead = now
            accountStatus = Self.viaClaudeCodeStatus(after: failure)
        case .skippedCooldown:
            accountStatus = previous
        case .claudeNotFound:
            accountStatus = .claudeCodeFailed(String(localized: "Claude Code was not found"))
        case let .failed(reason):
            accountStatus = .claudeCodeFailed(reason.summary)
        }
        accountCheckedAt = checkedAt(for: accountStatus)
    }

    /// When the shown status was decided. A "read through Claude Code" status
    /// gives the time Claude Code was last read, not the time a later read was
    /// skipped (throttle, fresh status line, cooldown).
    private func checkedAt(for status: ClaudeQuotaAccountStatus) -> Date {
        switch status {
        case .viaClaudeCode, .viaClaudeCodeRateLimited: return lastClaudeCodeRead ?? Date()
        default: return Date()
        }
    }

    /// Status after reading through Claude Code: says why the account was not used.
    private static func viaClaudeCodeStatus(after failure: ClaudeQuotaAccountFetcher.Failure) -> ClaudeQuotaAccountStatus {
        failure == .rateLimited ? .viaClaudeCodeRateLimited : .viaClaudeCode
    }

    /// Why a background read through Claude Code is not needed now, or nil.
    private func claudeCodeSkipReason(now: Date) -> String? {
        // Claude Code is running: its status line keeps the gauge current.
        if let cachedAt = fileSnapshot?.cachedAt,
           now.timeIntervalSince(cachedAt) < ClaudeQuotaSettings.claudeCodeInterval {
            return "fresh status line"
        }
        guard let last = lastClaudeCodeRead else { return nil }
        let elapsed = now.timeIntervalSince(last)
        if elapsed >= ClaudeQuotaSettings.claudeCodeInterval { return nil }
        // A window shown from Claude Code has reset since: read early.
        let resets = [claudeCodeSnapshot?.fiveHour?.resetsAt, claudeCodeSnapshot?.sevenDay?.resetsAt].compactMap { $0 }
        if resets.contains(where: { $0 <= now }), elapsed >= ClaudeQuotaSettings.claudeCodeResetInterval {
            return nil
        }
        return "throttle"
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
            if failure == .rateLimited { applyRateLimitBackoff() }
            if accountStatus != failure.status { accountStatus = failure.status }
            ClaudeIslandModel.logger.info("quota: account failed \(String(describing: failure), privacy: .public)")
        }
    }

    /// Shows whichever source is newer: the account or the status line file.
    private func publishNewest() {
        let candidates: [(String, ClaudeUsageSnapshot)] = [
            accountSnapshot.map { ("account", $0) },
            fileSnapshot.map { ("status line", $0) },
            claudeCodeSnapshot.map { ("Claude Code", $0) },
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

#if DEBUG
extension ClaudeQuotaModel {
    /// Debug only: the account state in one log line (`quota:state`).
    func logDebugState() {
        let now = Date()
        let backoffLeft = accountBackoffUntil.map { Int($0.timeIntervalSince(now).rounded()) } ?? 0
        let checkedAgo = accountCheckedAt.map { Int(now.timeIntervalSince($0).rounded()) } ?? -1
        let claudeCodeAgo = lastClaudeCodeRead.map { Int(now.timeIntervalSince($0).rounded()) } ?? -1
        ClaudeIslandModel.logger.notice("quotastate status=\(String(describing: self.accountStatus), privacy: .public) checkedAgo=\(checkedAgo, privacy: .public)s backoff=\(Int(self.accountBackoff), privacy: .public)s left=\(backoffLeft, privacy: .public)s claudeCodeAgo=\(claudeCodeAgo, privacy: .public)s source=\(self.snapshotSource ?? "none", privacy: .public) useAccount=\(self.useAccount, privacy: .public) useClaudeCode=\(self.useClaudeCode, privacy: .public)")
    }
}
#endif
