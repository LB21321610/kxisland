//
//  QuotaSourceModel.swift
//  boringNotch
//
//  kxisland: the AI services the user added in Settings > AI > Usage, their
//  keys and what each last answered.
//
//  - The list (type, name, address, alert amount) is in UserDefaults; the keys
//    are in one Keychain item and nowhere else.
//  - The Keychain is read silently. Only something the user clicked (Refresh
//    now, Save) may make macOS ask.
//  - Every source is read every 5 minutes: new-api allows about 20 of these
//    requests in 20 minutes per address. A refusal waits longer.
//

import AppKit
import Combine
import Foundation
import Security

struct QuotaSource: Codable, Identifiable, Equatable, Sendable {
    var id = UUID().uuidString
    var kind: QuotaSourceKind
    var name: String
    /// A relay's address, already normalized; nil for an official service.
    var address: String?
    /// Alert when the balance falls below this, in the source's own unit.
    var lowBalance: Double?
    /// The same per currency (ISO code), for a service with several. Nil in a
    /// source saved before there was one amount each: `lowBalance` is for all.
    var lowBalances: [String: Double]?
    /// What the relay was found to run.
    var backend: QuotaRelayBackend?
    /// The currencies that have held money, for a service with several.
    var fundedCurrencies: [String]?

    var base: URL? { kind.officialBase ?? address.flatMap(QuotaSourceAddress.normalize) }

    func lowBalance(in unit: QuotaUnit) -> Double? {
        guard let lowBalances, let code = unit.currencyCode else { return lowBalance }
        return lowBalances[code]
    }
}

enum QuotaSourceSettings {
    static let sourcesKey = "kxisland.quotaSources"

    static func load() -> [QuotaSource] {
        guard let data = UserDefaults.standard.data(forKey: sourcesKey) else { return [] }
        return (try? JSONDecoder().decode([QuotaSource].self, from: data)) ?? []
    }

    static func save(_ sources: [QuotaSource]) {
        if sources.isEmpty {
            UserDefaults.standard.removeObject(forKey: sourcesKey)
        } else if let data = try? JSONEncoder().encode(sources) {
            UserDefaults.standard.set(data, forKey: sourcesKey)
        }
    }
}

/// The API keys: one generic-password item holding `{source ID: key}`, so
/// macOS asks at most once however many sources there are.
enum QuotaSourceKeychain {
    /// A build that never shows Keychain dialogs has its own item, so that
    /// replacing it (see `update`) cannot cost a signed build its keys.
    static let service = KeychainPrompts.areAllowed ? "kxisland.quotaSources" : "kxisland.quotaSources.adhoc"
    static let account = "apiKeys"

    /// Every call runs here, in order: macOS may ask the user, and the call
    /// does not return until they answer.
    private static let queue = DispatchQueue(label: "kxisland.quota-keychain", qos: .userInitiated)

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    /// Nil: the item is there but could not be read.
    static func load(allowPrompt: Bool) async -> [String: String]? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: read(allowPrompt: allowPrompt)) }
        }
    }

    /// Changes the stored keys; false (and nothing written) when the item
    /// cannot be read first, since writing would drop the other keys. Without
    /// dialogs an item an earlier build made stays unreadable for good: then it
    /// is replaced, and the other keys have to be entered again.
    static func update(_ change: @escaping @Sendable (inout [String: String]) -> Void) async -> [String: String]? {
        await withCheckedContinuation { continuation in
            queue.async {
                let stored = read(allowPrompt: true)
                guard stored != nil || !KeychainPrompts.areAllowed else { return continuation.resume(returning: nil) }
                var keys = stored ?? [:]
                change(&keys)
                continuation.resume(returning: write(keys, replacing: stored == nil) ? keys : nil)
            }
        }
    }

    private static func read(allowPrompt: Bool) -> [String: String]? {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = ClaudeQuotaAccountFetcher.withKeychainInteraction(allowed: allowPrompt) {
            SecItemCopyMatching(search as CFDictionary, &result)
        }
        if status == errSecItemNotFound { return [:] }
        guard status == errSecSuccess, let data = result as? Data,
              let keys = try? JSONDecoder().decode([String: String].self, from: data) else {
            ClaudeIslandModel.logger.notice("quota sources: keychain read status \(status, privacy: .public)")
            return nil
        }
        return keys
    }

    private static func write(_ keys: [String: String], replacing: Bool) -> Bool {
        let status: OSStatus = ClaudeQuotaAccountFetcher.withKeychainInteraction(allowed: true) {
            if keys.isEmpty || replacing {
                let status = SecItemDelete(query as CFDictionary)
                guard status == errSecSuccess || status == errSecItemNotFound else { return status }
                if keys.isEmpty { return errSecSuccess }
            }
            guard let data = try? JSONEncoder().encode(keys) else { return errSecParam }
            let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            guard status == errSecItemNotFound else { return status }
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = "kxisland AI usage keys"
            return SecItemAdd(item as CFDictionary, nil)
        }
        if status != errSecSuccess {
            ClaudeIslandModel.logger.error("quota sources: keychain write status \(status, privacy: .public)")
        }
        return status == errSecSuccess
    }
}

@MainActor
final class QuotaSourceModel: ObservableObject {
    static let shared = QuotaSourceModel()

    @Published private(set) var sources: [QuotaSource] = []
    @Published private(set) var snapshots: [String: QuotaSourceSnapshot] = [:]
    /// Why the last read failed; the older snapshot stays (and greys out).
    @Published private(set) var errors: [String: QuotaSourceError] = [:]
    @Published private(set) var reading: Set<String> = []

    static let interval: TimeInterval = 5 * 60
    /// A read this recent is not repeated because the tab opened.
    static let freshFor: TimeInterval = 60
    static let minManualInterval: TimeInterval = 5
    /// A wrong key or address does not fix itself.
    static let refusedInterval: TimeInterval = 60 * 60
    static let rateLimitInterval: TimeInterval = 15 * 60

    /// Nil until the Keychain has been read.
    private var keys: [String: String]?
    private var nextRead: [String: Date] = [:]
    private var lastRead: [String: Date] = [:]
    /// No request before this, not even by hand (HTTP 429).
    private var blockedUntil: [String: Date] = [:]
    /// Goes up when a source is changed: an answer to the old settings is dropped.
    private var generation: [String: Int] = [:]
    private var timer: Task<Void, Never>?
    private var isStarted = false
    #if DEBUG
    /// Debug only: made-up sources, never written to the settings or the Keychain.
    private(set) var isDemo = false
    #endif

    private init() {}

    func start() {
        guard !isStarted else { return }
        isStarted = true
        sources = QuotaSourceSettings.load()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(5)) // the network comes back first
                QuotaSourceModel.shared.refresh(olderThan: QuotaSourceModel.freshFor)
            }
        }
        restartTimer()
    }

    private func restartTimer() {
        timer?.cancel()
        timer = nil
        guard !sources.isEmpty else { return }
        timer = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                await self?.readDue()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    // MARK: - Reading

    private func readDue() async {
        let now = Date()
        let due = sources.filter { (nextRead[$0.id] ?? .distantPast) <= now }
        guard !due.isEmpty else { return }
        await loadKeys(allowPrompt: false)
        due.forEach(read)
    }

    /// The Usage tab opened, or the Mac woke up.
    func refresh(olderThan age: TimeInterval) {
        let now = Date()
        let old = sources.filter { source in
            lastRead[source.id].map { now.timeIntervalSince($0) > age } ?? true && errors[source.id] != .unauthorized
        }
        guard !old.isEmpty else { return }
        Task {
            await loadKeys(allowPrompt: false)
            old.forEach(read)
        }
    }

    /// "Refresh now": may make macOS ask for the Keychain item.
    func refreshNow() {
        Task {
            await loadKeys(allowPrompt: true)
            let now = Date()
            sources.filter { now.timeIntervalSince(lastRead[$0.id] ?? .distantPast) > Self.minManualInterval }.forEach(read)
        }
    }

    private func loadKeys(allowPrompt: Bool) async {
        guard keys == nil else { return }
        let loaded = await QuotaSourceKeychain.load(allowPrompt: allowPrompt)
        if keys == nil { keys = loaded }
    }

    private func read(_ source: QuotaSource) {
        let id = source.id
        let now = Date()
        guard !reading.contains(id), (blockedUntil[id] ?? .distantPast) <= now else { return }
        guard let keys else { return finish(source, .failure(.needsKeychainAccess)) }
        guard let key = keys[id], !key.isEmpty else { return finish(source, .failure(.missingKey)) }
        guard let base = source.base else { return finish(source, .failure(.unsupported)) }
        reading.insert(id)
        let started = generation[id, default: 0]
        Task {
            let result = await QuotaSourceClient.shared.read(kind: source.kind, base: base, key: key, backend: source.backend)
            guard generation[id, default: 0] == started else { return }
            reading.remove(id)
            finish(source, result)
        }
    }

    private func finish(_ source: QuotaSource, _ result: Result<QuotaSourceSnapshot, QuotaSourceError>) {
        let id = source.id
        guard let index = sources.firstIndex(where: { $0.id == id }) else { return }
        let now = Date()
        lastRead[id] = now
        switch result {
        case let .success(snapshot):
            nextRead[id] = now.addingTimeInterval(Self.interval)
            snapshots[id] = snapshot
            if errors[id] != nil { errors[id] = nil }
            var found = sources[index]
            found.backend = snapshot.backend
            let funded = found.fundedCurrencies ?? []
            let new = snapshot.fundedCurrencies.filter { !funded.contains($0) }
            if !new.isEmpty { found.fundedCurrencies = funded + new }
            if found != sources[index] {
                sources[index] = found
                persist()
            }
            ClaudeQuotaAlertModel.shared.evaluate(watchedReadings(of: found), now: now)
        case let .failure(error):
            switch error {
            case let .rateLimited(retryAfter):
                let wait = min(max(retryAfter ?? 0, Self.rateLimitInterval), Self.refusedInterval)
                nextRead[id] = now.addingTimeInterval(wait)
                blockedUntil[id] = nextRead[id]
            case .unauthorized, .unsupported, .noPlan, .redirected, .missingKey:
                nextRead[id] = now.addingTimeInterval(Self.refusedInterval)
            case .http, .network, .needsKeychainAccess:
                nextRead[id] = now.addingTimeInterval(Self.interval)
            }
            if errors[id] != error { errors[id] = error }
        }
        ClaudeIslandModel.logger.info("quota sources: \(source.kind.rawValue, privacy: .public) \(Self.logText(result), privacy: .public)")
    }

    /// The outcome without amounts, names or addresses.
    private static func logText(_ result: Result<QuotaSourceSnapshot, QuotaSourceError>) -> String {
        switch result {
        case let .success(snapshot): return "ok backend=\(snapshot.backend?.rawValue ?? "-") windows=\(snapshot.windows.count) balances=\(snapshot.balances.count)"
        case .failure(.network): return "failed network"
        case let .failure(error): return "failed \(error)"
        }
    }

    // MARK: - Changing the list

    /// One read with these values, saving nothing (the editor's Test button).
    /// `key` nil: the saved key of `id`.
    func test(id: String, kind: QuotaSourceKind, base: URL, key: String?) async -> Result<QuotaSourceSnapshot, QuotaSourceError> {
        var key = key
        if key == nil {
            await loadKeys(allowPrompt: true)
            guard let keys else { return .failure(.needsKeychainAccess) }
            key = keys[id]
        }
        guard let key, !key.isEmpty else { return .failure(.missingKey) }
        return await QuotaSourceClient.shared.read(kind: kind, base: base, key: key)
    }

    /// Adds or changes a source. `key` nil keeps the saved one. False when the
    /// Keychain refused: then nothing is changed.
    func save(_ source: QuotaSource, key: String?) async -> Bool {
        #if DEBUG
        guard !isDemo else { return false }
        #endif
        if let key {
            let id = source.id
            guard let updated = await QuotaSourceKeychain.update({ $0[id] = key }) else { return false }
            keys = updated
        }
        let old = sources.first { $0.id == source.id }
        // Another key can be another account.
        var source = source
        source.fundedCurrencies = key == nil && old?.kind == source.kind ? old?.fundedCurrencies : nil
        if let index = sources.firstIndex(where: { $0.id == source.id }) {
            sources[index] = source
        } else {
            sources.append(source)
        }
        persist()
        if key != nil || old?.kind != source.kind || old?.address != source.address {
            forget(source.id)
            if keys == nil { await loadKeys(allowPrompt: true) }
            read(source)
            restartTimer()
        } else {
            // Only the name or the alert amount: nothing to ask again.
            objectWillChange.send()
            if snapshots[source.id] != nil { ClaudeQuotaAlertModel.shared.evaluate(watchedReadings(of: source)) }
        }
        return true
    }

    /// False when the key could not be removed: the source then stays.
    func remove(_ source: QuotaSource) async -> Bool {
        #if DEBUG
        guard !isDemo else { return false }
        #endif
        let id = source.id
        guard let updated = await QuotaSourceKeychain.update({ $0[id] = nil }) else { return false }
        keys = updated
        sources.removeAll { $0.id == id }
        forget(id)
        persist()
        ClaudeQuotaSettings.sourceRemoved(id, isLast: sources.isEmpty)
        restartTimer()
        return true
    }

    private func forget(_ id: String) {
        generation[id, default: 0] += 1
        snapshots[id] = nil
        errors[id] = nil
        reading.remove(id)
        nextRead[id] = nil
        lastRead[id] = nil
        blockedUntil[id] = nil
    }

    private func persist() {
        #if DEBUG
        guard !isDemo else { return }
        #endif
        QuotaSourceSettings.save(sources)
    }

    // MARK: - Shown values

    func name(of id: String) -> String? { sources.first { $0.id == id }?.name }

    func isStale(_ id: String, now: Date) -> Bool {
        guard let at = snapshots[id]?.fetchedAt else { return false }
        return now.timeIntervalSince(at) > ClaudeQuotaSettings.staleAfter
    }

    /// Everything a source limits: its windows, shortest first, then its
    /// balance (one for each currency).
    func readings(of source: QuotaSource) -> [ClaudeQuotaReading] {
        guard let snapshot = snapshots[source.id] else { return [] }
        return readings(of: source, snapshot, balances: snapshot.mainBalances)
    }

    /// The same for the alerts: without currencies that never held money.
    private func watchedReadings(of source: QuotaSource) -> [ClaudeQuotaReading] {
        guard let snapshot = snapshots[source.id] else { return [] }
        return readings(of: source, snapshot, balances: snapshot.watchedBalances(funded: source.fundedCurrencies ?? []))
    }

    private func readings(of source: QuotaSource, _ snapshot: QuotaSourceSnapshot, balances: [QuotaBalance]) -> [ClaudeQuotaReading] {
        let provider = ClaudeQuotaReading.Provider.source(id: source.id, name: source.name)
        let windows = snapshot.windows.map {
            ClaudeQuotaReading(kind: .init(windowMinutes: $0.minutes), usedPercentage: $0.usedPercentage, resetsAt: $0.resetsAt,
                               provider: provider, cachedAt: snapshot.fetchedAt, showsProvider: true)
        }
        return windows + balances.filter { $0.remaining != nil || $0.isUnlimited }.map {
            ClaudeQuotaReading(balance: $0, currency: source.kind.currencies.isEmpty ? nil : $0.unit.currencyCode,
                               lowBalance: source.lowBalance(in: $0.unit), provider: provider, cachedAt: snapshot.fetchedAt)
        }
    }

    #if DEBUG
    /// Debug only: sources that ask a pretend site (tools/dev/quota-tests/server.py),
    /// or fixed answers when `port` is nil. Memory only; nil list goes back to the real one.
    func debugDemo(_ demo: [(source: QuotaSource, snapshot: QuotaSourceSnapshot?, error: QuotaSourceError?)]?) {
        timer?.cancel()
        sources.map(\.id).forEach(forget)
        guard let demo else {
            isDemo = false
            keys = nil
            sources = QuotaSourceSettings.load()
            restartTimer()
            return
        }
        isDemo = true
        sources = demo.map(\.source)
        keys = Dictionary(uniqueKeysWithValues: demo.map { ($0.source.id, "sk-test") })
        for item in demo {
            snapshots[item.source.id] = item.snapshot
            errors[item.source.id] = item.error
            if item.snapshot != nil || item.error != nil { nextRead[item.source.id] = .distantFuture; lastRead[item.source.id] = .distantFuture }
        }
        restartTimer()
        for source in sources where snapshots[source.id] != nil { ClaudeQuotaAlertModel.shared.evaluate(watchedReadings(of: source)) }
    }
    #endif
}

enum QuotaSourceText {
    static func kind(_ kind: QuotaSourceKind) -> String {
        switch kind {
        case .relay: return String(localized: "Relay site (new-api, one-api, sub2api)")
        case .deepSeek: return "DeepSeek"
        case .moonshotCN: return String(localized: "Kimi Open Platform (China)")
        case .moonshotGlobal: return String(localized: "Kimi Open Platform (international)")
        case .openRouter: return "OpenRouter"
        case .zhipuCN: return String(localized: "GLM Coding Plan (China, bigmodel.cn)")
        case .zaiGlobal: return String(localized: "GLM Coding Plan (international, z.ai)")
        }
    }

    /// The name a new source starts with.
    static func defaultName(_ kind: QuotaSourceKind, base: URL?) -> String {
        switch kind {
        case .relay: return base?.host ?? String(localized: "Relay")
        case .deepSeek: return "DeepSeek"
        case .moonshotCN, .moonshotGlobal: return "Kimi"
        case .openRouter: return "OpenRouter"
        case .zhipuCN: return "GLM"
        case .zaiGlobal: return "z.ai"
        }
    }

    static func error(_ error: QuotaSourceError) -> String {
        switch error {
        case .missingKey: return String(localized: "No API key saved")
        case .needsKeychainAccess:
            return KeychainPrompts.areAllowed
                ? String(localized: "Needs Keychain access: click Refresh now and allow")
                : String(localized: "This build cannot read the saved key: edit the service and enter it again")
        case .unauthorized: return String(localized: "The key was refused")
        case .rateLimited: return String(localized: "Rate limited, will retry later")
        case .noPlan: return String(localized: "This account has no Coding Plan")
        case .unsupported: return String(localized: "The answer has no balance kxisland can read")
        case .redirected: return String(localized: "The address leads to another site; the key was not sent there")
        case let .http(code): return String(localized: "The service answered with error \(code)")
        case let .network(reason): return String(localized: "Failed: \(reason)")
        }
    }

    static func amount(_ balance: QuotaBalance) -> String {
        if let remaining = balance.remaining { return QuotaAmountText.full(remaining, unit: balance.unit) }
        if balance.isUnlimited { return String(localized: "Unlimited") }
        return "—"
    }

    /// "this key · used $2.00", what the amount stands for.
    static func detail(_ balance: QuotaBalance) -> String {
        var parts: [String] = []
        switch balance.scope {
        case .key: parts.append(String(localized: "this key"))
        case .account: parts.append(String(localized: "account"))
        case .unknown: break
        }
        if balance.unit == .tokens { parts.append(String(localized: "tokens")) }
        if let used = balance.used { parts.append(String(localized: "used \(QuotaAmountText.full(used, unit: balance.unit))")) }
        return parts.joined(separator: " · ")
    }

    /// "US Dollar", in the app's language.
    static func currency(_ code: String) -> String {
        Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en").localizedString(forCurrencyCode: code) ?? code
    }

    /// "$8.00 left", "$5.00 · ¥20.00 left", "5h 12% · 7d 44%", for the settings list.
    static func summary(_ snapshot: QuotaSourceSnapshot) -> String {
        var parts = snapshot.windows.map {
            "\(ClaudeQuotaReading(kind: .init(windowMinutes: $0.minutes), usedPercentage: 0, resetsAt: nil).label.lowercased()) \(Int($0.usedPercentage.rounded()))%"
        }
        if let balance = snapshot.mainBalance {
            if balance.remaining != nil {
                let amounts = snapshot.mainBalances.map(amount).joined(separator: " · ")
                parts.append(String(localized: "\(amounts) left"))
            } else if balance.isUnlimited {
                parts.append(amount(balance))
            } else {
                parts.append(detail(balance))
            }
        }
        return parts.joined(separator: " · ")
    }
}
