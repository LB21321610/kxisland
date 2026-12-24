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

/// Whose usage a place shows: the closed-notch gauges and the Usage tab each
/// have their own choice.
enum QuotaProviderChoice: String, CaseIterable, Identifiable {
    case claude
    case codex
    case both
    /// The Usage tab: the sources added in Settings (QuotaSourceModel). The
    /// closed notch: one chosen tool or source on each side of the camera.
    case sources

    var id: String { rawValue }

    var title: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .both: return String(localized: "Both")
        case .sources: return String(localized: "Other AI")
        }
    }

    var showsClaude: Bool { self == .claude || self == .both }
    var showsCodex: Bool { self == .codex || self == .both }
}

/// What one side of the closed notch shows when `QuotaProviderChoice.sources` is chosen.
enum QuotaSlotChoice: RawRepresentable, Hashable {
    case none
    case claude
    case codex
    /// QuotaSource.id, and one currency (ISO code) of a service with several;
    /// nil: the first one that holds money.
    case source(String, currency: String? = nil)

    init?(rawValue: String) {
        switch rawValue {
        case "": self = .none
        case "claude": self = .claude
        case "codex": self = .codex
        default:
            guard rawValue.hasPrefix("source:") else { return nil }
            // An id is a UUID: it has no colon.
            let parts = rawValue.dropFirst("source:".count).split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            self = .source(parts[0], currency: parts.count > 1 ? parts[1] : nil)
        }
    }

    var rawValue: String {
        switch self {
        case .none: return ""
        case .claude: return "claude"
        case .codex: return "codex"
        case let .source(id, currency): return "source:" + id + (currency.map { ":" + $0 } ?? "")
        }
    }

    var sourceID: String? {
        if case let .source(id, _) = self { return id } else { return nil }
    }
}

/// kxisland: how each window is drawn in the closed notch. The ring is as
/// wide as the album art, so the notch grows far less than with the bar.
enum ClaudeQuotaGaugeStyle: String, CaseIterable, Identifiable {
    case ring
    case bar

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ring: return String(localized: "Rings")
        case .bar: return String(localized: "Bars")
        }
    }
}

/// Which Claude plan the plan advice is for (Settings > AI > Usage bar).
enum ClaudePlanChoice: String, CaseIterable, Identifiable {
    /// From Claude Code's login in the Keychain.
    case auto
    case pro
    case max
    case ultra

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return String(localized: "Automatic")
        case .pro: return "Pro"
        case .max: return "Max"
        case .ultra: return "Ultra"
        }
    }

    var plan: ClaudePlan? { ClaudePlan(rawValue: rawValue) }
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
    /// Whose usage the closed-notch gauges show (Claude, Codex or both).
    static let closedProviderKey = "kxisland.quotaClosedProvider"
    /// Whose usage the Usage tab shows.
    static let tabProviderKey = "kxisland.quotaTabProvider"
    /// Read Codex usage from the Codex account through `codex app-server`.
    static let useCodexAccountKey = "kxisland.quotaUseCodexAccount"
    /// The Claude plan for the plan advice (ClaudePlanChoice).
    static let planKey = "kxisland.claudePlan"
    /// The plan fields last read from Claude Code's login (not secret).
    static let detectedPlanTypeKey = "kxisland.claudeDetectedPlanType"
    static let detectedPlanTierKey = "kxisland.claudeDetectedPlanTier"

    static var planChoice: ClaudePlanChoice {
        UserDefaults.standard.string(forKey: planKey).flatMap(ClaudePlanChoice.init(rawValue:)) ?? .auto
    }

    static var detectedPlan: ClaudePlanDetection {
        let defaults = UserDefaults.standard
        return ClaudePlanCatalog.detect(subscriptionType: defaults.string(forKey: detectedPlanTypeKey),
                                        rateLimitTier: defaults.string(forKey: detectedPlanTierKey))
    }

    /// `codex app-server` is started at most this often in the background
    /// ("Refresh now" and a passed reset time read sooner).
    static let codexAccountInterval: TimeInterval = 5 * 60
    static let minManualCodexInterval: TimeInterval = 5
    /// A shown Codex window's reset time passed: ask the account again after this long.
    static let codexResetInterval: TimeInterval = 60

    /// Closed-notch gauge style (ClaudeQuotaGaugeStyle), rings by default.
    static let styleKey = "kxisland.quotaBarStyle"

    static var style: ClaudeQuotaGaugeStyle {
        UserDefaults.standard.string(forKey: styleKey).flatMap(ClaudeQuotaGaugeStyle.init(rawValue:)) ?? .ring
    }

    /// The two sides of the closed notch (QuotaSlotChoice), used with `.sources`.
    static let leftSlotKey = "kxisland.quotaLeftSlot"
    static let rightSlotKey = "kxisland.quotaRightSlot"

    static var leftSlot: QuotaSlotChoice {
        UserDefaults.standard.string(forKey: leftSlotKey).flatMap(QuotaSlotChoice.init(rawValue:)) ?? .claude
    }

    static var rightSlot: QuotaSlotChoice {
        UserDefaults.standard.string(forKey: rightSlotKey).flatMap(QuotaSlotChoice.init(rawValue:)) ?? .none
    }

    /// A source was deleted: nothing keeps pointing at it.
    static func sourceRemoved(_ id: String, isLast: Bool) {
        let defaults = UserDefaults.standard
        if leftSlot.sourceID == id { defaults.set(QuotaSlotChoice.none.rawValue, forKey: leftSlotKey) }
        if rightSlot.sourceID == id { defaults.set(QuotaSlotChoice.none.rawValue, forKey: rightSlotKey) }
        // Its alert marks and watched reset times.
        let prefix = ClaudeQuotaReading.Provider.source(id: id, name: "").storageKey + "."
        for key in [ClaudeQuotaAlertSettings.marksKey, ClaudeQuotaAlertSettings.resetWatchKey] {
            guard let stored = defaults.dictionary(forKey: key), stored.keys.contains(where: { $0.hasPrefix(prefix) }) else { continue }
            defaults.set(stored.filter { !$0.key.hasPrefix(prefix) }, forKey: key)
        }
        guard isLast else { return }
        if tabProvider == .sources { defaults.removeObject(forKey: tabProviderKey) }
        if closedProvider == .sources, leftSlot == .none, rightSlot == .none { defaults.removeObject(forKey: closedProviderKey) }
    }

    static var closedProvider: QuotaProviderChoice {
        UserDefaults.standard.string(forKey: closedProviderKey).flatMap(QuotaProviderChoice.init(rawValue:)) ?? .claude
    }

    static var tabProvider: QuotaProviderChoice {
        UserDefaults.standard.string(forKey: tabProviderKey).flatMap(QuotaProviderChoice.init(rawValue:)) ?? .claude
    }

    static var useCodexAccount: Bool {
        UserDefaults.standard.object(forKey: useCodexAccountKey) as? Bool ?? true
    }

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
    /// An account answer this much newer than another source's numbers wins
    /// even when it shows less usage for the same window.
    static let accountLead: TimeInterval = 10 * 60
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
        /// A Codex window of any other length.
        case minutes(Int)
        /// An amount left instead of a window (`ClaudeQuotaReading.balance`), with
        /// its currency (ISO code) when the service holds money in several.
        case balance(currency: String?)

        init(windowMinutes: Int) {
            switch windowMinutes {
            case 300: self = .fiveHour
            case 10_080: self = .sevenDay
            default: self = .minutes(windowMinutes)
            }
        }
    }

    enum Provider: Equatable {
        case claude
        case codex
        /// A source added in Settings (QuotaSource).
        case source(id: String, name: String)

        var name: String {
            switch self {
            case .claude: return "Claude"
            case .codex: return "Codex"
            case let .source(_, name): return name
            }
        }

        /// Names the tool in stored alert marks; a renamed source keeps its own.
        var storageKey: String {
            switch self {
            case .claude: return "claude"
            case .codex: return "codex"
            case let .source(id, _): return "source-" + id
            }
        }
    }

    /// What a balance shows in place of a percentage.
    struct Balance: Equatable {
        /// "$12.34"
        let text: String
        /// "12", for the closed notch.
        let shortText: String
        /// "$", drawn apart from the number.
        let symbol: String
        /// 0...1 of the total left; 1 when there is no total.
        let fraction: Double
        /// The user set an amount to be told below.
        let hasLowAmount: Bool
    }

    let kind: Kind
    let usedPercentage: Double
    let resetsAt: Date?
    /// No data for this window (only used in "both" mode): shown as an empty track.
    var isMissing = false
    var provider: Provider = .claude
    /// When the numbers were current; nil uses the Claude snapshot's time.
    var cachedAt: Date?
    /// Draw the provider's glyph before the label (gauges of both tools, or Codex).
    var showsProvider = false
    var balance: Balance?

    static func missing(_ kind: Kind) -> Self {
        Self(kind: kind, usedPercentage: 0, resetsAt: nil, isMissing: true)
    }

    var label: String {
        switch kind {
        case .fiveHour: return "5H"
        case .sevenDay: return "7D"
        case let .minutes(minutes):
            if minutes % 1440 == 0 { return "\(minutes / 1440)D" }
            if minutes % 60 == 0 { return "\(minutes / 60)H" }
            return "\(minutes)M"
        case .balance: return String(localized: "Balance")
        }
    }

    /// The window in stored alert marks: like `label`, but the same in every language.
    var storageLabel: String {
        guard case let .balance(currency) = kind else { return label }
        return currency.map { "balance-" + $0 } ?? "balance"
    }

    var spokenWindow: String {
        switch kind {
        case .fiveHour: return String(localized: "5-hour")
        case .sevenDay: return String(localized: "7-day")
        case let .minutes(minutes):
            if minutes % 1440 == 0 { return String(localized: "\(minutes / 1440)-day") }
            return String(localized: "\(max(1, minutes / 60))-hour")
        case .balance: return String(localized: "Balance")
        }
    }

    /// "Claude" / "Codex" / a source's name.
    var providerName: String { provider.name }

    func isPastReset(now: Date) -> Bool {
        guard let resetsAt else { return false }
        return resetsAt <= now
    }
}

extension ClaudeQuotaReading {
    /// A balance as a reading. It has no percentage, so `usedPercentage` only
    /// carries its state for the colours and the alerts: fine (0), below the
    /// user's amount (the low alert's threshold), nothing left (100).
    init(balance: QuotaBalance, currency: String?, lowBalance: Double?, provider: Provider, cachedAt: Date) {
        let left = balance.remaining
        let state: Double
        if let left, left <= 0 {
            state = ClaudeQuotaAlertSettings.exhaustedThreshold
        } else if let left, let lowBalance, left < lowBalance {
            state = ClaudeQuotaAlertSettings.lowThreshold
        } else {
            state = 0
        }
        self.init(kind: .balance(currency: currency), usedPercentage: state, resetsAt: nil, provider: provider, cachedAt: cachedAt, showsProvider: true)
        self.balance = Balance(
            text: QuotaSourceText.amount(balance),
            shortText: left.map(QuotaAmountText.short) ?? "∞",
            symbol: left == nil ? "" : balance.unit.symbol,
            fraction: left.map { $0 <= 0 ? 0 : balance.remainingFraction ?? 1 } ?? 1,
            hasLowAmount: lowBalance != nil
        )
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
    /// Reads of each tool's 5-hour window, for the run-out forecast (ClaudeQuotaForecast).
    @Published private(set) var claudeFiveHourSamples: [ClaudeQuotaSample] = []
    @Published private(set) var codexFiveHourSamples: [ClaudeQuotaSample] = []
    /// Claude's 5-hour and weekly windows over the last weeks, for the plan
    /// advice (ClaudeQuotaHistory). Loaded from disk on start.
    @Published private(set) var quotaHistory = ClaudeQuotaHistory()
    @Published private(set) var planChoice = ClaudeQuotaSettings.planChoice
    /// The plan Claude Code's login names, as last read.
    @Published private(set) var detectedPlan = ClaudeQuotaSettings.detectedPlan
    private var historyLoaded = false
    private var historySave: Task<Void, Never>?
    #if DEBUG
    /// Debug only (`quota:history:demo:<scenario>`): made-up history shown
    /// instead of the real one, in memory only.
    @Published private(set) var debugHistoryDemo: (history: ClaudeQuotaHistory, plan: ClaudePlanDetection)?
    #endif

    // Codex (see CodexQuota.swift)
    @Published private(set) var closedProvider = ClaudeQuotaSettings.closedProvider
    @Published private(set) var leftSlot = ClaudeQuotaSettings.leftSlot
    @Published private(set) var rightSlot = ClaudeQuotaSettings.rightSlot
    @Published private(set) var style = ClaudeQuotaSettings.style
    @Published private(set) var tabProvider = ClaudeQuotaSettings.tabProvider
    @Published private(set) var useCodexAccount = ClaudeQuotaSettings.useCodexAccount
    @Published private(set) var codexSnapshot: CodexQuotaSnapshot?
    /// Where `codexSnapshot` came from: "account" or "session log".
    @Published private(set) var codexSource: String?
    /// Last account read failed (shown in Settings); nil when it worked or never ran.
    @Published private(set) var codexAccountFailure: CodexQuotaProbe.Failure?
    private var codexLogSnapshot: CodexQuotaSnapshot?
    private var codexAccountSnapshot: CodexQuotaSnapshot?
    private var lastCodexAccountAttempt: Date?
    private var codexLoadInFlight = false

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
    /// Last time Claude Code was started for /usage, whatever came of it: the
    /// background throttle counts from here, so a probe that keeps failing
    /// does not start a new Claude Code every 10 minutes.
    private var lastClaudeCodeAttempt: Date?
    private var accountToken: ClaudeQuotaAccountToken?
    private var lastAccountAttempt: Date?
    private var accountBackoffUntil: Date?
    private var accountBackoff: TimeInterval = 0
    /// Last "Refresh now" that read through Claude Code during the account backoff.
    private var lastBackoffRefresh: Date?
    private var observers: [NSObjectProtocol] = []
    private var sourcesObserver: AnyCancellable?
    private var isStarted = false
    /// The Usage tab is on screen: it needs the quota even when the
    /// closed-notch gauges are turned off.
    private var isUsageTabVisible = false
    /// A usage alert is on (ClaudeQuotaAlert): both tools are read, whatever is
    /// shown (Codex from its session logs only, unless Codex is shown).
    private var alertsEnabled = ClaudeQuotaAlertSettings.isAnyEnabled

    /// Usage is read on a timer when the closed-notch gauges are on, the
    /// Usage tab is shown or a usage alert is on. `isEnabled` alone only
    /// decides what the closed notch shows.
    private var isReading: Bool { isEnabled || isUsageTabVisible || alertsEnabled }

    /// Something on screen (or in the closed notch) shows Claude's usage, or an alert needs it.
    private var needsClaude: Bool {
        (isEnabled && closedShows(.claude)) || (isUsageTabVisible && tabProvider.showsClaude) || alertsEnabled
    }

    /// Same for Codex.
    private var needsCodex: Bool {
        isCodexShown || alertsEnabled
    }

    /// The closed notch or the Usage tab shows Codex's usage. Only then is the
    /// Codex account asked (`codex app-server`); for the alerts alone the
    /// session logs are enough, since Codex writes its limits on every turn.
    private var isCodexShown: Bool {
        (isEnabled && closedShows(.codex)) || (isUsageTabVisible && tabProvider.showsCodex)
    }

    /// The closed notch shows this tool, by the simple choice or in one of its two slots.
    func closedShows(_ tool: QuotaSlotChoice) -> Bool {
        if closedProvider == .sources { return leftSlot == tool || rightSlot == tool }
        return tool == .claude ? closedProvider.showsClaude : tool == .codex && closedProvider.showsCodex
    }

    private init() {}

    // MARK: - Lifecycle

    func start() {
        guard !isStarted else { return }
        isStarted = true
        loadHistoryIfNeeded()
        // First the sources: the alerts look up whose reset times were stored.
        QuotaSourceModel.shared.start()
        ClaudeQuotaAlertModel.shared.start()
        // The closed notch follows this model; pass on changes of a shown source.
        sourcesObserver = QuotaSourceModel.shared.objectWillChange.sink { [weak self] _ in
            guard let self, self.closedProvider == .sources else { return }
            self.objectWillChange.send()
        }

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
        loadCodex(userInitiated: userInitiated)
    }

    /// The Usage tab appeared or went away. With the closed-notch gauges off,
    /// this starts (and stops) the reads the tab needs.
    func setUsageTabVisible(_ visible: Bool) {
        guard visible != isUsageTabVisible else { return }
        let wasReading = isReading
        isUsageTabVisible = visible
        if isReading != wasReading {
            restartTimer()
        } else if visible {
            // The tab may show a tool the closed notch does not: read it now.
            load(userInitiated: false)
            loadCodex(userInitiated: false)
        }
    }

    private func settingsDidChange() {
        let enabled = ClaudeQuotaSettings.isEnabled
        let window = ClaudeQuotaSettings.window
        let palette = ClaudeQuotaSettings.palette
        let refresh = ClaudeQuotaSettings.refreshSeconds

        if window != self.window { self.window = window }
        if palette != self.palette { self.palette = palette }
        let planChoice = ClaudeQuotaSettings.planChoice
        if planChoice != self.planChoice { self.planChoice = planChoice }
        let detectedPlan = ClaudeQuotaSettings.detectedPlan
        if detectedPlan != self.detectedPlan { self.detectedPlan = detectedPlan }
        let value = ClaudeQuotaSettings.value
        if value != self.value { self.value = value }
        let style = ClaudeQuotaSettings.style
        if style != self.style { self.style = style }
        let showWhenIdle = ClaudeQuotaSettings.showWhenIdle
        if showWhenIdle != self.showWhenIdle { self.showWhenIdle = showWhenIdle }
        let closedProvider = ClaudeQuotaSettings.closedProvider
        let tabProvider = ClaudeQuotaSettings.tabProvider
        let useCodexAccount = ClaudeQuotaSettings.useCodexAccount
        let leftSlot = ClaudeQuotaSettings.leftSlot
        let rightSlot = ClaudeQuotaSettings.rightSlot
        if closedProvider != self.closedProvider || tabProvider != self.tabProvider
            || leftSlot != self.leftSlot || rightSlot != self.rightSlot
            || useCodexAccount != self.useCodexAccount {
            let needed = (needsClaude, needsCodex)
            self.closedProvider = closedProvider
            self.leftSlot = leftSlot
            self.rightSlot = rightSlot
            self.tabProvider = tabProvider
            if useCodexAccount != self.useCodexAccount {
                self.useCodexAccount = useCodexAccount
                if !useCodexAccount {
                    codexAccountSnapshot = nil
                    codexAccountFailure = nil
                    publishCodex()
                }
            }
            if needsClaude && !needed.0 { load(userInitiated: false) }
            if needsCodex && (!needed.1 || useCodexAccount) { loadCodex(userInitiated: false) }
        }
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
                lastClaudeCodeAttempt = nil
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

        let alertsEnabled = ClaudeQuotaAlertSettings.isAnyEnabled
        if alertsEnabled != self.alertsEnabled {
            let wasReading = isReading
            let needed = (needsClaude, needsCodex)
            self.alertsEnabled = alertsEnabled
            if isReading != wasReading {
                restartTimer()
            } else {
                if needsClaude && !needed.0 { load(userInitiated: false) }
                if needsCodex && !needed.1 { loadCodex(userInitiated: false) }
            }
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
                self?.loadCodex(userInitiated: false)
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
        // Nothing shows Claude's usage (only Codex is chosen) and the alerts
        // are off: do not read it, except for "Refresh now" (it also grants
        // Keychain access).
        guard needsClaude || userInitiated else { return }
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
            fileSnapshot = Self.keepingContentTime(snapshot, previous: fileSnapshot)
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
        // Claude Code wrote its login again (renewed, or /login with another
        // account): the old token may still work, but for the old account.
        if let cached = accountToken, await Self.keychainModificationDate() != cached.keychainModifiedAt {
            ClaudeIslandModel.logger.info("quota: login changed in the Keychain, token read again")
            accountToken = nil
        }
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
        if case .success = result {
            accountToken = token
            rememberPlan(of: token)
        }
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
        lastClaudeCodeAttempt = Date()
        let outcome = await probe.read(userInitiated: userInitiated)
        // With a stuck Keychain Claude Code cannot read its login and says it is
        // logged out: logging in again would not help.
        var keychainSlow = false
        if outcome == .failed(.needsLogin) { keychainSlow = await Self.isKeychainSlow() }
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
            if keychainSlow {
                accountStatus = .claudeCodeFailed(String(localized: "the Keychain is responding too slowly, restart your Mac"))
            } else {
                accountStatus = .claudeCodeFailed(reason.summary)
            }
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
        // Claude Code is running: its status line keeps the gauge current
        // (its numbers changed lately, and no other source is ahead of them).
        if let file = fileSnapshot, let cachedAt = file.cachedAt,
           now.timeIntervalSince(cachedAt) < ClaudeQuotaSettings.claudeCodeInterval,
           ![accountSnapshot, claudeCodeSnapshot].compactMap({ $0 }).contains(where: { Self.isBehind(file, $0) }) {
            return "fresh status line"
        }
        // Counted from the last attempt, successful or not: at most one
        // background start of Claude Code every `claudeCodeInterval`.
        guard let last = lastClaudeCodeAttempt else { return nil }
        let elapsed = now.timeIntervalSince(last)
        if elapsed >= ClaudeQuotaSettings.claudeCodeInterval { return nil }
        // A window shown from Claude Code has reset since: read early, but only
        // when the last attempt worked (a failing one waits the full interval).
        let lastWorked = lastClaudeCodeRead.map { $0 >= last } ?? false
        let resets = [claudeCodeSnapshot?.fiveHour?.resetsAt, claudeCodeSnapshot?.sevenDay?.resetsAt].compactMap { $0 }
        if lastWorked, resets.contains(where: { $0 <= now }), elapsed >= ClaudeQuotaSettings.claudeCodeResetInterval {
            return nil
        }
        return "throttle"
    }

    private static func readToken(allowPrompt: Bool) async -> Result<ClaudeQuotaAccountToken, ClaudeQuotaAccountFetcher.Failure> {
        await Task.detached(priority: .utility) {
            // The date first: a write in between makes the next read look again.
            let modified = ClaudeQuotaAccountFetcher.credentialsModificationDate()
            return ClaudeQuotaAccountFetcher.readToken(allowPrompt: allowPrompt).map { token in
                var token = token
                token.keychainModifiedAt = modified
                return token
            }
        }.value
    }

    private static func isKeychainSlow() async -> Bool {
        await Task.detached(priority: .utility) { ClaudeQuotaAccountFetcher.isKeychainSlow() }.value
    }

    private static func keychainModificationDate() async -> Date? {
        await Task.detached(priority: .utility) {
            ClaudeQuotaAccountFetcher.credentialsModificationDate()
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

    /// The status line script writes Claude Code's last known numbers on
    /// every redraw, an idle session's old ones too, so the file's time says
    /// nothing about how new they are. Its time is kept from when the numbers
    /// last changed (the first read after launch has only the file's time;
    /// `isBehind` covers that one).
    nonisolated static func keepingContentTime(_ new: ClaudeUsageSnapshot?, previous: ClaudeUsageSnapshot?) -> ClaudeUsageSnapshot? {
        guard var new, let previous, new.fiveHour == previous.fiveHour, new.sevenDay == previous.sevenDay else { return new }
        new.cachedAt = previous.cachedAt
        return new
    }

    /// Usage only grows inside a window: `a` shows less than `b` for the same
    /// window (same reset time, give or take the tolerance), so it is older,
    /// whatever its time says.
    nonisolated static func isBehind(_ a: ClaudeUsageSnapshot, _ b: ClaudeUsageSnapshot) -> Bool {
        func behind(_ x: ClaudeUsageWindow?, _ y: ClaudeUsageWindow?) -> Bool {
            guard let x, let y, let xr = x.resetsAt, let yr = y.resetsAt,
                  abs(xr.timeIntervalSince(yr)) <= ClaudeQuotaForecast.sameWindowTolerance else { return false }
            return x.usedPercentage < y.usedPercentage - 1
        }
        return behind(a.fiveHour, b.fiveHour) || behind(a.sevenDay, b.sevenDay)
    }

    /// Usage can also really drop inside a window (a bigger plan, a reset by
    /// Anthropic). The account's answer is the truth when it was read, so
    /// numbers more than `accountLead` older than it are out of date even when
    /// they are higher.
    nonisolated static func overrules(_ account: ClaudeUsageSnapshot, _ other: ClaudeUsageSnapshot) -> Bool {
        guard isBehind(account, other), let read = account.cachedAt else { return false }
        return read.timeIntervalSince(other.cachedAt ?? .distantPast) > ClaudeQuotaSettings.accountLead
    }

    /// Shows whichever source is newer: the account, the status line file or
    /// Claude Code; one that is behind another in the same window never wins,
    /// unless it is the account and the other is much older.
    private func publishNewest() {
        if let accountSnapshot, let old = claudeCodeSnapshot, Self.overrules(accountSnapshot, old) {
            claudeCodeSnapshot = nil
        }
        // Not dropped: the next read of the same file would look new again.
        let fileSnapshot = fileSnapshot.flatMap { file in
            accountSnapshot.map { Self.overrules($0, file) } == true ? nil : file
        }
        let all: [(String, ClaudeUsageSnapshot)] = [
            accountSnapshot.map { ("account", $0) },
            fileSnapshot.map { ("status line", $0) },
            claudeCodeSnapshot.map { ("Claude Code", $0) },
        ].compactMap { $0 }
        let current = all.filter { candidate in !all.contains { Self.isBehind(candidate.1, $0.1) } }
        let candidates = current.isEmpty ? all : current
        let newest = candidates.max {
            ($0.1.cachedAt ?? .distantPast) < ($1.1.cachedAt ?? .distantPast)
        }
        let changed = newest?.1 != snapshot
        if changed { snapshot = newest?.1 }
        if newest?.0 != snapshotSource { snapshotSource = newest?.0 }
        if let snapshot, let five = snapshot.fiveHour {
            let samples = Self.adding(five.usedPercentage, resetsAt: five.resetsAt, at: snapshot.cachedAt, to: claudeFiveHourSamples)
            if samples != claudeFiveHourSamples { claudeFiveHourSamples = samples }
        }
        if let snapshot { recordHistory(snapshot) }
        evaluateAlerts()
        ClaudeIslandModel.logger.info("quota: read source=\(newest?.0 ?? "none", privacy: .public) 5h=\(newest?.1.fiveHour?.usedPercentage ?? -1, privacy: .public) 7d=\(newest?.1.sevenDay?.usedPercentage ?? -1, privacy: .public) changed=\(changed, privacy: .public)")
    }

    // MARK: - Codex

    /// Reads the Codex session logs (every tick) and, when that is on and
    /// Codex's usage is shown, the Codex account: at most every 5 minutes,
    /// sooner after a shown reset time or for "Refresh now". One read at a time.
    private func loadCodex(userInitiated: Bool) {
        guard needsCodex, !codexLoadInFlight else { return }
        codexLoadInFlight = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.codexLoadInFlight = false }
            let logSnapshot = await Task.detached(priority: .utility) { CodexQuotaLogReader.load() }.value
            if let logSnapshot { self.codexLogSnapshot = logSnapshot }
            if self.useCodexAccount, self.isCodexShown, self.shouldAskCodexAccount(userInitiated: userInitiated) {
                self.lastCodexAccountAttempt = Date()
                let result = await CodexQuotaProbe.read()
                if self.useCodexAccount {
                    switch result {
                    case let .success(snapshot):
                        self.codexAccountSnapshot = snapshot
                        if self.codexAccountFailure != nil { self.codexAccountFailure = nil }
                        ClaudeIslandModel.logger.info("quota: codex account \(Self.describe(snapshot), privacy: .public)")
                    case let .failure(failure):
                        self.codexAccountFailure = failure
                        ClaudeIslandModel.logger.info("quota: codex account failed \(String(describing: failure), privacy: .public)")
                    }
                }
            }
            self.publishCodex()
        }
    }

    private func shouldAskCodexAccount(userInitiated: Bool) -> Bool {
        guard let last = lastCodexAccountAttempt else { return true }
        let elapsed = Date().timeIntervalSince(last)
        if userInitiated { return elapsed >= ClaudeQuotaSettings.minManualCodexInterval }
        if elapsed >= ClaudeQuotaSettings.codexAccountInterval { return true }
        // After a failed read (not signed in, no answer) only the 5-minute
        // interval applies: an old log window past its reset would otherwise
        // start `codex app-server` every minute.
        guard codexAccountFailure == nil else { return false }
        let now = Date()
        let passedReset = codexSnapshot?.windows.contains { ($0.resetsAt ?? .distantFuture) <= now } ?? false
        return passedReset && elapsed >= ClaudeQuotaSettings.codexResetInterval
    }

    /// Shows the newer of the account read and the session logs.
    private func publishCodex() {
        let candidates: [(String, CodexQuotaSnapshot)] = [
            codexAccountSnapshot.map { ("account", $0) },
            codexLogSnapshot.map { ("session log", $0) },
        ].compactMap { $0 }
        let newest = candidates.max { ($0.1.cachedAt ?? .distantPast) < ($1.1.cachedAt ?? .distantPast) }
        if newest?.1 != codexSnapshot { codexSnapshot = newest?.1 }
        if newest?.0 != codexSource { codexSource = newest?.0 }
        if let codexSnapshot, let five = codexSnapshot.windows.first(where: { $0.windowMinutes == 300 }) {
            let samples = Self.adding(five.usedPercentage, resetsAt: five.resetsAt, at: codexSnapshot.cachedAt, to: codexFiveHourSamples)
            if samples != codexFiveHourSamples { codexFiveHourSamples = samples }
        }
        evaluateAlerts()
        ClaudeIslandModel.logger.info("quota: codex source=\(newest?.0 ?? "none", privacy: .public) \(newest.map { Self.describe($0.1) } ?? "", privacy: .public)")
    }

    nonisolated static func describe(_ snapshot: CodexQuotaSnapshot) -> String {
        let windows = snapshot.windows.map { "\($0.windowMinutes)m=\(Int($0.usedPercentage.rounded()))" }
        return "plan=\(snapshot.planType ?? "?") \(windows.joined(separator: " "))"
    }

    // MARK: - History and plan advice

    /// The plan the advice is for: the one picked in Settings, or the login's.
    var effectivePlan: ClaudePlanDetection {
        planChoice.plan.map { .plan($0) } ?? detectedPlan
    }

    /// Advice from the recorded windows (the debug demo's when one is shown).
    func planAdvice(now: Date) -> ClaudePlanAdvice {
        var history = quotaHistory
        var plan = effectivePlan
        #if DEBUG
        if let demo = debugHistoryDemo {
            history = demo.history
            plan = demo.plan
        }
        #endif
        let spent = extraUsage?.isEnabled == true ? extraUsage?.usedDollars : nil
        return ClaudePlanAdvisor.advise(.init(history: history, plan: plan, extraSpent: spent, now: now))
    }

    /// Keeps the login's plan fields (not the token) so reads through the
    /// status line or Claude Code still know the plan.
    private func rememberPlan(of token: ClaudeQuotaAccountToken) {
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: ClaudeQuotaSettings.detectedPlanTypeKey) != token.subscriptionType
                || defaults.string(forKey: ClaudeQuotaSettings.detectedPlanTierKey) != token.rateLimitTier else { return }
        defaults.set(token.subscriptionType, forKey: ClaudeQuotaSettings.detectedPlanTypeKey)
        defaults.set(token.rateLimitTier, forKey: ClaudeQuotaSettings.detectedPlanTierKey)
        detectedPlan = token.plan
        ClaudeIslandModel.logger.info("quota: plan from login \(token.subscriptionType ?? "none", privacy: .public) tier=\(token.rateLimitTier ?? "none", privacy: .public)")
    }

    private func loadHistoryIfNeeded() {
        guard !historyLoaded else { return }
        historyLoaded = true
        guard let url = ClaudeQuotaHistoryStore.defaultURL else { return }
        switch ClaudeQuotaHistoryStore.load(from: url) {
        case let .loaded(history):
            quotaHistory = history
            ClaudeIslandModel.logger.info("quota: history loaded weeks=\(history.weeks.count, privacy: .public) fiveHours=\(history.fiveHours.count, privacy: .public)")
        case .missing:
            break
        case let .damaged(renamedTo, reason):
            ClaudeIslandModel.logger.error("quota: history unreadable (\(reason, privacy: .public)), kept as \(renamedTo?.lastPathComponent ?? "(rename failed)", privacy: .public)")
        }
    }

    /// Adds the newest reading to the history and saves it when something
    /// worth keeping changed. A failed write is only logged.
    private func recordHistory(_ snapshot: ClaudeUsageSnapshot) {
        loadHistoryIfNeeded()
        var history = quotaHistory
        let reading: (ClaudeUsageWindow?) -> ClaudeQuotaHistory.Reading? = { window in
            window.map { .init(usedPercentage: $0.usedPercentage, resetsAt: $0.resetsAt) }
        }
        let shouldSave = history.record(fiveHour: reading(snapshot.fiveHour), sevenDay: reading(snapshot.sevenDay),
                                        at: snapshot.cachedAt ?? Date(), plan: effectivePlan.recordValue)
        if history != quotaHistory { quotaHistory = history }
        evaluatePlanNotice()
        guard shouldSave, let url = ClaudeQuotaHistoryStore.defaultURL else { return }
        let previous = historySave
        historySave = Task.detached(priority: .utility) {
            await previous?.value
            do {
                try ClaudeQuotaHistoryStore.save(history, to: url)
            } catch {
                ClaudeIslandModel.logger.error("quota: history save failed \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// The weekly plan suggestion line (off by default): from the real
    /// history only, never a debug demo.
    private func evaluatePlanNotice(now: Date = Date()) {
        guard ClaudeQuotaAlertSettings.isPlanNoticeEnabled else { return }
        let spent = extraUsage?.isEnabled == true ? extraUsage?.usedDollars : nil
        let advice = ClaudePlanAdvisor.advise(.init(history: quotaHistory, plan: effectivePlan, extraSpent: spent, now: now))
        guard let notice = ClaudePlanNotice.notice(for: advice, last: ClaudeQuotaAlertSettings.lastPlanNotice, now: now) else { return }
        // Stored as shown when the line actually shows (ClaudeQuotaAlertModel).
        ClaudeQuotaAlertModel.shared.showPlanNotice(notice.message, key: notice.key, now: now)
    }

    // MARK: - Forecast

    private static func adding(_ used: Double, resetsAt: Date?, at time: Date?, to samples: [ClaudeQuotaSample]) -> [ClaudeQuotaSample] {
        var samples = samples
        ClaudeQuotaForecast.record(ClaudeQuotaSample(time: time ?? Date(), used: used, resetsAt: resetsAt), into: &samples)
        return samples
    }

    /// When Claude's 5-hour window runs out at the current pace.
    func claudeForecast(now: Date) -> ClaudeQuotaForecast? {
        ClaudeQuotaForecast.forecast(samples: claudeFiveHourSamples, now: now)
    }

    /// Same for Codex's 5-hour window.
    func codexForecast(now: Date) -> ClaudeQuotaForecast? {
        ClaudeQuotaForecast.forecast(samples: codexFiveHourSamples, now: now)
    }

    // MARK: - Alerts

    /// Every window that was read, Claude and Codex, for the usage alerts.
    private func evaluateAlerts() {
        var windows: [ClaudeQuotaReading] = []
        if let snapshot {
            if let five = snapshot.fiveHour {
                windows.append(ClaudeQuotaReading(kind: .fiveHour, usedPercentage: five.usedPercentage, resetsAt: five.resetsAt, cachedAt: snapshot.cachedAt))
            }
            if let seven = snapshot.sevenDay {
                windows.append(ClaudeQuotaReading(kind: .sevenDay, usedPercentage: seven.usedPercentage, resetsAt: seven.resetsAt, cachedAt: snapshot.cachedAt))
            }
        }
        windows += codexWindowReadings
        ClaudeQuotaAlertModel.shared.evaluate(windows)
    }

    // MARK: - Derived state

    /// Gauge left of the camera and right of it. Both nil when nothing chosen
    /// has data. With both tools: Claude left, Codex right, one window each.
    var readings: (left: ClaudeQuotaReading?, right: ClaudeQuotaReading?) {
        guard isEnabled else { return (nil, nil) }
        switch closedProvider {
        case .claude:
            return claudeReadings
        case .codex:
            return codexReadings
        case .both:
            let claude = singleClaudeReading.map { marked($0) }
            let codex = singleCodexReading
            if let claude, let codex { return (claude, codex) }
            return (nil, claude ?? codex)
        case .sources:
            let left = slotReading(leftSlot)
            let right = slotReading(rightSlot)
            if let left, let right { return (left, right) }
            return (nil, left ?? right)
        }
    }

    /// One tool's or source's gauge; nil when it has no data.
    private func slotReading(_ slot: QuotaSlotChoice) -> ClaudeQuotaReading? {
        switch slot {
        case .none: return nil
        case .claude: return singleClaudeReading.map { marked($0) }
        case .codex: return singleCodexReading
        case let .source(id, currency):
            let model = QuotaSourceModel.shared
            guard let source = model.sources.first(where: { $0.id == id }) else { return nil }
            let readings = model.readings(of: source)
            if let currency { return readings.first { $0.kind == .balance(currency: currency) } }
            // Models counted apart are not compared: the first group is shown.
            let first = readings.first { $0.balance == nil }?.provider
            let windows = readings.filter { $0.balance == nil && $0.provider == first }
            guard !windows.isEmpty else { return readings.first }
            switch window {
            case .fiveHour: return windows.first
            case .sevenDay: return windows.last
            case .both, .higher: return Self.higher(windows)
            }
        }
    }

    private func marked(_ reading: ClaudeQuotaReading) -> ClaudeQuotaReading {
        var reading = reading
        reading.showsProvider = true
        return reading
    }

    /// Claude alone: the window setting decides (both windows, one, or the higher).
    private var claudeReadings: (left: ClaudeQuotaReading?, right: ClaudeQuotaReading?) {
        guard let snapshot else { return (nil, nil) }
        guard window == .both else { return (nil, claudeReading(for: window)) }
        if snapshot.fiveHour == nil && snapshot.sevenDay == nil { return (nil, nil) }
        let five = snapshot.fiveHour.map {
            ClaudeQuotaReading(kind: .fiveHour, usedPercentage: $0.usedPercentage, resetsAt: $0.resetsAt)
        } ?? .missing(.fiveHour)
        let seven = snapshot.sevenDay.map {
            ClaudeQuotaReading(kind: .sevenDay, usedPercentage: $0.usedPercentage, resetsAt: $0.resetsAt)
        } ?? .missing(.sevenDay)
        return (five, seven)
    }

    /// One Claude gauge (next to Codex): "both windows" shows the higher one.
    private var singleClaudeReading: ClaudeQuotaReading? {
        claudeReading(for: window == .both ? .higher : window)
    }

    /// The single window for a one-gauge choice, or nil when it has no data.
    private func claudeReading(for choice: ClaudeQuotaWindowChoice) -> ClaudeQuotaReading? {
        guard let snapshot else { return nil }
        let five = snapshot.fiveHour.map {
            ClaudeQuotaReading(kind: .fiveHour, usedPercentage: $0.usedPercentage, resetsAt: $0.resetsAt)
        }
        let seven = snapshot.sevenDay.map {
            ClaudeQuotaReading(kind: .sevenDay, usedPercentage: $0.usedPercentage, resetsAt: $0.resetsAt)
        }
        switch choice {
        case .both:
            return nil
        case .fiveHour:
            return five
        case .sevenDay:
            return seven
        case .higher:
            return Self.higher([five, seven].compactMap { $0 })
        }
    }

    /// Prefers windows whose reset time has not passed, then the most used.
    private static func higher(_ candidates: [ClaudeQuotaReading]) -> ClaudeQuotaReading? {
        let now = Date()
        let current = candidates.filter { !$0.isPastReset(now: now) }
        let pool = current.isEmpty ? candidates : current
        return pool.max { $0.usedPercentage < $1.usedPercentage }
    }

    /// Codex's windows as gauges, shortest first.
    private var codexWindowReadings: [ClaudeQuotaReading] {
        guard let codexSnapshot else { return [] }
        return codexSnapshot.windows.map {
            ClaudeQuotaReading(
                kind: .init(windowMinutes: $0.windowMinutes),
                usedPercentage: $0.usedPercentage,
                resetsAt: $0.resetsAt,
                provider: .codex,
                cachedAt: codexSnapshot.cachedAt,
                showsProvider: true
            )
        }
    }

    /// Codex alone: "both windows" puts the shorter left and the longer right
    /// (a plan with one window shows one gauge); "5 hours" / "7 days" pick
    /// the shorter / longer window.
    private var codexReadings: (left: ClaudeQuotaReading?, right: ClaudeQuotaReading?) {
        let windows = codexWindowReadings
        guard !windows.isEmpty else { return (nil, nil) }
        if window == .both, windows.count >= 2 { return (windows.first, windows.last) }
        return (nil, singleCodexReading)
    }

    private var singleCodexReading: ClaudeQuotaReading? {
        let windows = codexWindowReadings
        switch window {
        case .fiveHour: return windows.first
        case .sevenDay: return windows.last
        case .both, .higher: return Self.higher(windows)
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

    func isCodexStale(now: Date) -> Bool {
        guard let cachedAt = codexSnapshot?.cachedAt else { return false }
        return now.timeIntervalSince(cachedAt) > ClaudeQuotaSettings.staleAfter
    }
}

#if DEBUG
extension ClaudeQuotaModel {
    /// Debug only: replace one tool's 5-hour samples (forecast tests).
    func debugSetSamples(codex: Bool, _ samples: [ClaudeQuotaSample]) {
        if codex { codexFiveHourSamples = samples } else { claudeFiveHourSamples = samples }
    }

    /// Debug only: show a made-up history (nil goes back to the real one).
    /// Memory only: the history file is not touched.
    func debugSetHistoryDemo(_ demo: (history: ClaudeQuotaHistory, plan: ClaudePlanDetection)?) {
        debugHistoryDemo = demo
    }

    /// Debug only: the history (real or demo) and the advice, in the log (`quota:history`).
    func logHistory() {
        let now = Date()
        let history = debugHistoryDemo?.history ?? quotaHistory
        let iso = ISO8601DateFormatter()
        let log = ClaudeIslandModel.logger
        log.notice("quotahistory demo=\(self.debugHistoryDemo != nil, privacy: .public) plan=\(String(describing: self.debugHistoryDemo?.plan ?? self.effectivePlan), privacy: .public) choice=\(self.planChoice.rawValue, privacy: .public) detected=\(String(describing: self.detectedPlan), privacy: .public) weeks=\(history.weeks.count, privacy: .public) fiveHours=\(history.fiveHours.count, privacy: .public) file=\(ClaudeQuotaHistoryStore.defaultURL?.path ?? "-", privacy: .public)")
        for record in history.weeks {
            log.notice("quotahistory week resetsAt=\(iso.string(from: record.resetsAt), privacy: .public) peak=\(record.peakUsed, privacy: .public) hitAt=\(record.hitAt.map { iso.string(from: $0) } ?? "-", privacy: .public) firstSeen=\(iso.string(from: record.firstSeen), privacy: .public) lastSeen=\(iso.string(from: record.lastSeen), privacy: .public) plan=\(record.plan ?? "-", privacy: .public)")
        }
        for record in history.fiveHours.suffix(12) {
            log.notice("quotahistory 5h resetsAt=\(iso.string(from: record.resetsAt), privacy: .public) peak=\(record.peakUsed, privacy: .public) hitAt=\(record.hitAt.map { iso.string(from: $0) } ?? "-", privacy: .public) lastSeen=\(iso.string(from: record.lastSeen), privacy: .public) plan=\(record.plan ?? "-", privacy: .public)")
        }
        let advice = planAdvice(now: now)
        log.notice("quotahistory advice verdict=\(String(describing: advice.verdict), privacy: .public) hitsThisWeek=\(advice.fiveHourHitsThisWeek, privacy: .public) peakHour=\(advice.fiveHourPeakStartHour ?? -1, privacy: .public) weeksShown=\(advice.weeks.count, privacy: .public)")
    }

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
