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
//  - A source is read every 5 minutes: new-api allows about 20 of these
//    requests in 20 minutes per address. A refusal waits longer, and so does a
//    command-line tool that has to be started (QuotaSourceKind.interval).
//

import AppKit
import Combine
import Foundation
import Security

struct QuotaSource: Codable, Identifiable, Equatable, Sendable {
    var id = UUID().uuidString
    var kind: QuotaSourceKind
    var name: String
    /// The address the user typed, already normalized: a relay's, a custom
    /// source's whole one, or another one for an official service. Nil: its own.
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
    /// The key those were read with, when it is not kept here (QuotaSourceSnapshot.keyMark).
    var keyMark: String?
    /// Nil when the service needs nothing else.
    var options: QuotaSourceOptions?

    var base: URL? { Self.base(kind, address: address) }

    /// Nil when the address is missing or no key may go there.
    static func base(_ kind: QuotaSourceKind, address: String?) -> URL? {
        guard let address, !address.isEmpty, kind.allowsOtherAddress || kind.officialBase == nil else { return kind.officialBase }
        return kind == .custom ? QuotaSourceAddress.endpoint(address) : QuotaSourceAddress.normalize(address)
    }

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
                QuotaSourceModel.shared.refresh()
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
        if due.contains(where: \.kind.usesKey) { await loadKeys(allowPrompt: false) }
        due.forEach(read)
    }

    /// The Usage tab opened, or the Mac woke up.
    func refresh() {
        let now = Date()
        let old = sources.filter { source in
            lastRead[source.id].map { now.timeIntervalSince($0) > source.kind.freshFor } ?? true && errors[source.id] != .unauthorized
        }
        guard !old.isEmpty else { return }
        Task {
            if old.contains(where: \.kind.usesKey) { await loadKeys(allowPrompt: false) }
            old.forEach(read)
        }
    }

    /// "Refresh now": may make macOS ask for the Keychain item.
    func refreshNow() {
        Task {
            if sources.contains(where: \.kind.usesKey) { await loadKeys(allowPrompt: true) }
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
        var key = ""
        if source.kind.usesKey {
            guard let keys else { return finish(source, .failure(.needsKeychainAccess)) }
            guard let saved = keys[id], !saved.isEmpty else { return finish(source, .failure(.missingKey)) }
            key = saved
        }
        guard let base = source.base else { return finish(source, .failure(.unsupported)) }
        reading.insert(id)
        let started = generation[id, default: 0]
        Task {
            let result = await QuotaSourceClient.shared.read(kind: source.kind, base: base, key: key, backend: source.backend, options: source.options ?? .init())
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
            nextRead[id] = now.addingTimeInterval(source.kind.interval)
            snapshots[id] = snapshot
            if errors[id] != nil { errors[id] = nil }
            var found = sources[index]
            found.backend = snapshot.backend
            let known = found.fundedCurrencies ?? []
            let funded = snapshot.fundedCurrencies(known: known, keyMark: found.keyMark)
            if funded != known { found.fundedCurrencies = funded }
            found.keyMark = snapshot.keyMark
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
            case .unauthorized, .unsupported, .noPlan, .redirected, .missingKey, .noField, .geminiRetired:
                nextRead[id] = now.addingTimeInterval(Self.refusedInterval)
            // A login or a tool can come back at any time, and looking costs little.
            case .http, .network, .needsKeychainAccess, .needsTool, .needsLogin, .needsHarnessKey:
                nextRead[id] = now.addingTimeInterval(source.kind.interval)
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
    func test(id: String, kind: QuotaSourceKind, base: URL, key: String?, options: QuotaSourceOptions = .init()) async -> Result<QuotaSourceSnapshot, QuotaSourceError> {
        guard kind.usesKey else { return await QuotaSourceClient.shared.read(kind: kind, base: base, key: "", options: options) }
        var key = key
        if key == nil {
            await loadKeys(allowPrompt: true)
            guard let keys else { return .failure(.needsKeychainAccess) }
            key = keys[id]
        }
        guard let key, !key.isEmpty else { return .failure(.missingKey) }
        return await QuotaSourceClient.shared.read(kind: kind, base: base, key: key, options: options)
    }

    /// Adds or changes a source. `key` nil keeps the saved one. False when the
    /// Keychain refused: then nothing is changed.
    func save(_ source: QuotaSource, key: String?) async -> Bool {
        #if DEBUG
        guard !isDemo else { return false }
        #endif
        let old = sources.first { $0.id == source.id }
        // A service that needs no key does not leave the old one behind.
        if key != nil || (!source.kind.usesKey && old?.kind.usesKey == true) {
            let id = source.id
            guard let updated = await QuotaSourceKeychain.update({ $0[id] = key }) else { return false }
            keys = updated
        }
        // Another key can be another account.
        var source = source
        source.fundedCurrencies = key == nil && old?.kind == source.kind ? old?.fundedCurrencies : nil
        source.keyMark = old?.kind == source.kind ? old?.keyMark : nil
        if let index = sources.firstIndex(where: { $0.id == source.id }) {
            sources[index] = source
        } else {
            sources.append(source)
        }
        persist()
        if key != nil || old?.kind != source.kind || old?.address != source.address || old?.options != source.options {
            forget(source.id)
            if keys == nil, source.kind.usesKey { await loadKeys(allowPrompt: true) }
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
        if source.kind.usesKey {
            guard let updated = await QuotaSourceKeychain.update({ $0[id] = nil }) else { return false }
            keys = updated
        }
        sources.removeAll { $0.id == id }
        forget(id)
        // Before saving: an earlier choice still lists it by the saved sources.
        ClaudeQuotaSettings.sourceRemoved(id)
        persist()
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

    /// `pool`: models counted apart have a provider of their own.
    static func provider(of source: QuotaSource, pool: String? = nil) -> ClaudeQuotaReading.Provider {
        guard let pool else { return .source(id: source.id, name: source.name) }
        return .source(id: source.id + "." + pool, name: "\(source.name) \(pool)")
    }

    private func readings(of source: QuotaSource, _ snapshot: QuotaSourceSnapshot, balances: [QuotaBalance]) -> [ClaudeQuotaReading] {
        let provider = Self.provider(of: source)
        let windows = snapshot.windows.map {
            ClaudeQuotaReading(kind: .init(windowMinutes: $0.minutes), usedPercentage: $0.usedPercentage, resetsAt: $0.resetsAt,
                               provider: Self.provider(of: source, pool: $0.pool), cachedAt: snapshot.fetchedAt, showsProvider: true)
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
    static func group(_ group: QuotaSourceKind.Group) -> String {
        switch group {
        case .ownAddress: return String(localized: "Your own address")
        case .plan: return String(localized: "Plans")
        case .balance: return String(localized: "Prepaid balance")
        case .spending: return String(localized: "No balance to read")
        }
    }

    static func kind(_ kind: QuotaSourceKind) -> String {
        switch kind {
        case .relay: return String(localized: "Relay site (new-api, one-api, sub2api)")
        case .liteLLM: return "LiteLLM"
        case .custom: return String(localized: "Custom (any address)")
        case .antigravity: return String(localized: "Gemini (Antigravity CLI login)")
        case .geminiCLI: return String(localized: "Gemini CLI (work or school account)")
        case .grokCLI: return String(localized: "Grok (Grok CLI login)")
        case .miMoPlanCN: return String(localized: "Xiaomi MiMo Token Plan (China)")
        case .miMoPlanSGP: return String(localized: "Xiaomi MiMo Token Plan (Singapore)")
        case .kimiCodeCN: return String(localized: "Kimi Code (China, kimi.com)")
        case .kimiCodeGlobal: return String(localized: "Kimi Code (international, kimi.ai)")
        case .miniMaxCN: return String(localized: "MiniMax plan (China, minimax.cn)")
        case .miniMaxGlobal: return String(localized: "MiniMax plan (international, minimax.io)")
        case .zhipuCN: return String(localized: "GLM Coding Plan (China, bigmodel.cn)")
        case .zaiGlobal: return String(localized: "GLM Coding Plan (international, z.ai)")
        case .stepPlan: return String(localized: "StepFun Step Plan")
        case .copilot: return "GitHub Copilot"
        case .openCodeGo: return "OpenCode Go"
        case .mistral: return "Mistral"
        case .synthetic: return "Synthetic"
        case .elevenLabs: return "ElevenLabs"
        case .deepSeek: return "DeepSeek"
        case .deepSeekHarness: return String(localized: "DeepSeek (key from DeepSeek Harness)")
        case .moonshotCN: return String(localized: "Kimi Open Platform (China)")
        case .moonshotGlobal: return String(localized: "Kimi Open Platform (international)")
        case .miMoAPI: return String(localized: "Xiaomi MiMo API")
        case .xAI: return String(localized: "Grok API (xAI)")
        case .stepFun: return String(localized: "StepFun API")
        case .openRouter: return "OpenRouter"
        case .vercel: return "Vercel AI Gateway"
        case .zenMux: return "ZenMux"
        case .novita: return "Novita AI"
        case .ppio: return "PPIO"
        case .deepInfra: return "DeepInfra"
        case .venice: return "Venice"
        case .poe: return "Poe"
        case .aimlAPI: return "AI/ML API"
        case .openAI: return String(localized: "OpenAI API (spending)")
        case .anthropic: return String(localized: "Claude API (spending)")
        case .geminiAPI: return String(localized: "Gemini API (checks the key only)")
        }
    }

    /// The name a new source starts with.
    static func defaultName(_ kind: QuotaSourceKind, base: URL?) -> String {
        switch kind {
        case .relay: return base?.host ?? String(localized: "Relay")
        case .custom: return base?.host ?? String(localized: "Custom")
        case .antigravity, .geminiCLI: return "Gemini"
        case .geminiAPI: return "Gemini API"
        case .grokCLI: return "Grok"
        case .deepSeekHarness: return "DeepSeek"
        case .xAI: return "Grok API"
        case .miMoPlanCN, .miMoPlanSGP: return "MiMo"
        case .miMoAPI: return "MiMo API"
        case .kimiCodeCN, .kimiCodeGlobal: return "Kimi Code"
        case .moonshotCN, .moonshotGlobal: return "Kimi"
        case .miniMaxCN, .miniMaxGlobal: return "MiniMax"
        case .zhipuCN: return "GLM"
        case .zaiGlobal: return "z.ai"
        case .stepPlan: return "Step Plan"
        case .stepFun: return "StepFun"
        case .copilot: return "Copilot"
        case .openAI: return "OpenAI API"
        case .anthropic: return "Claude API"
        case .vercel: return "Vercel"
        case .novita: return "Novita"
        case .liteLLM, .openCodeGo, .mistral, .synthetic, .elevenLabs, .deepSeek, .openRouter, .zenMux, .ppio, .deepInfra, .venice, .poe, .aimlAPI:
            return self.kind(kind)
        }
    }

    /// Which key to paste, where that is not obvious; or whose login is used.
    static func hint(_ kind: QuotaSourceKind) -> String? {
        switch kind {
        case .antigravity: return String(localized: "Uses Antigravity CLI 1.5.22 or later on this Mac, every 15 minutes. Install it and run “agy login” once.")
        case .geminiCLI: return String(localized: "Uses the login of Gemini CLI on this Mac. Google only serves work and school accounts here; for a personal account choose Antigravity CLI. The login lasts an hour after Gemini CLI was last used.")
        case .grokCLI: return String(localized: "Uses the login of Grok CLI on this Mac: run “grok login” once. Grok Build 2’s login is read with “grok usage”. If it runs out, open Grok CLI to renew it.")
        case .deepSeekHarness: return String(localized: "Uses the API key saved in DeepSeek Harness on this Mac, so there is nothing to paste. The key is never copied and only sent to DeepSeek. Being signed in to the Harness with an account is not enough: it needs an API key too.")
        case .miMoPlanCN, .miMoPlanSGP: return String(localized: "The key of your Token Plan starts with tp-. China or Singapore is in the address shown with it.")
        case .miMoAPI: return String(localized: "The normal API key, which starts with sk-.")
        case .xAI: return String(localized: "Needs a management key (xAI Console > Settings > Management Keys) and the team ID. A normal API key cannot read the balance.")
        case .kimiCodeCN, .kimiCodeGlobal: return String(localized: "The key from the Kimi Code console, not the one of the Open Platform.")
        case .miniMaxCN, .miniMaxGlobal: return String(localized: "The key of your plan, not the pay-as-you-go one.")
        case .copilot: return String(localized: "Paste a GitHub login token: the output of “gh auth token” in Terminal. This GitHub address is not documented and may stop working.")
        case .zenMux: return String(localized: "Needs a management key; a normal API key cannot read the balance.")
        case .openAI: return String(localized: "Needs an admin key (sk-admin-…). OpenAI only tells what was spent: enter a monthly budget to see what is left of it.")
        case .anthropic: return String(localized: "Needs an admin key (sk-ant-admin…), which only organizations have. Anthropic only tells what was spent: enter a monthly budget to see what is left of it.")
        case .geminiAPI: return String(localized: "Google has no way to read the balance of an API key; it is shown in AI Studio only. kxisland can check that the key works.")
        case .custom: return String(localized: "The whole address that answers with JSON. Name the fields with dots, for example data.balance or list.0.amount.")
        default: return nil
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
        case .noField: return String(localized: "The answer has no number in that field")
        case let .needsTool(name): return String(localized: "\(name) is missing or too old")
        case let .needsLogin(command): return String(localized: "Not logged in: run “\(command)” in Terminal")
        case .needsHarnessKey(refused: false): return String(localized: "No API key in DeepSeek Harness: add one in its Settings > Models")
        case .needsHarnessKey(refused: true): return String(localized: "DeepSeek refused the API key saved in DeepSeek Harness: replace it in its Settings > Models")
        case .geminiRetired: return String(localized: "Google no longer serves this account through Gemini CLI: use Antigravity CLI")
        case let .http(code): return String(localized: "The service answered with error \(code)")
        case let .network(reason): return String(localized: "Failed: \(reason)")
        }
    }

    static func amount(_ balance: QuotaBalance) -> String {
        if let remaining = balance.remaining { return QuotaAmountText.full(remaining, unit: balance.unit) }
        if balance.isUnlimited { return String(localized: "Unlimited") }
        if balance.isMonthSpend, let used = balance.used { return QuotaAmountText.full(used, unit: balance.unit) }
        return "—"
    }

    /// "this key · used $2.00", what the amount stands for.
    static func detail(_ balance: QuotaBalance) -> String {
        if balance.isMonthSpend {
            guard let total = balance.total, let used = balance.used else { return String(localized: "spent this month") }
            return String(localized: "of \(QuotaAmountText.full(total, unit: balance.unit)) this month · used \(QuotaAmountText.full(used, unit: balance.unit))")
        }
        var parts: [String] = []
        switch balance.scope {
        case .key: parts.append(String(localized: "this key"))
        case .account: parts.append(String(localized: "account"))
        case .unknown: break
        }
        if balance.unit == .tokens { parts.append(String(localized: "tokens")) }
        if balance.unit == .credits { parts.append(String(localized: "credits")) }
        if let used = balance.used { parts.append(String(localized: "used \(QuotaAmountText.full(used, unit: balance.unit))")) }
        return parts.joined(separator: " · ")
    }

    /// "US Dollar", in the app's language.
    static func currency(_ code: String) -> String {
        Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en").localizedString(forCurrencyCode: code) ?? code
    }

    /// "$8.00 left", "$5.00 · ¥20.00 left", "5h 12% · 7d 44%", for the settings list.
    static func summary(_ snapshot: QuotaSourceSnapshot) -> String {
        if snapshot.isKeyOnly { return String(localized: "The key works; no balance to read") }
        var pool: String?
        var parts = snapshot.windows.map { window in
            // The models' name once, before the first of their windows.
            let name = window.pool == pool ? "" : window.pool.map { $0 + " " } ?? ""
            pool = window.pool
            return "\(name)\(ClaudeQuotaReading(kind: .init(windowMinutes: window.minutes), usedPercentage: 0, resetsAt: nil).label.lowercased()) \(Int(window.usedPercentage.rounded()))%"
        }
        if let balance = snapshot.mainBalance {
            if balance.remaining != nil {
                let amounts = snapshot.mainBalances.map(amount).joined(separator: " · ")
                parts.append(String(localized: "\(amounts) left"))
            } else if balance.isUnlimited {
                parts.append(amount(balance))
            } else if balance.isMonthSpend {
                parts.append(String(localized: "\(amount(balance)) spent this month"))
            } else {
                parts.append(detail(balance))
            }
        }
        return parts.joined(separator: " · ")
    }
}
