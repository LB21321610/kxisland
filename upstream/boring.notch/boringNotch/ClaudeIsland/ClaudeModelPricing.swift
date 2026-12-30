//
//  ClaudeModelPricing.swift
//  boringNotch
//
//  kxisland: API prices for Claude models, used to estimate what the local
//  Claude Code logs would cost. Prices come from models.dev (cached on disk),
//  then a built-in table copied from Anthropic's pricing page.
//
//  The rules (model ID normalising, the cost formula, the models.dev cache
//  and merge) follow CodexBar by Peter Steinberger (MIT), see CREDITS.md.
//

import Foundation

/// Prices in US dollars per million tokens.
struct ClaudeModelRates: Codable, Equatable, Sendable {
    /// Prices that replace the base ones when a request's prompt is over `size`
    /// tokens. A price the tier leaves out stays at the base price.
    struct Tier: Codable, Equatable, Sendable {
        var size: Int
        var input: Double?
        var output: Double?
        var cacheRead: Double?
        var cacheWrite: Double?
    }

    var input: Double
    var output: Double
    /// Cache hits and refreshes. Missing: the input price.
    var cacheRead: Double?
    /// 5-minute cache writes. Missing: the input price.
    var cacheWrite: Double?
    /// Sorted by size, smallest first.
    var tiers: [Tier] = []
}

/// Token counts of one request.
struct ClaudeCostTokens: Equatable, Sendable {
    var input: Int
    var output: Int
    var cacheRead: Int
    /// All cache writes, 5-minute and 1-hour.
    var cacheCreation: Int
    /// The 1-hour part of `cacheCreation`.
    var cacheCreation1h: Int

    var total: Int { input + output + cacheRead + cacheCreation }
}

enum ClaudePriceSource: Equatable, Sendable {
    case modelsDev
    case builtIn
}

enum ClaudeModelPricing {
    /// Estimated cost in US dollars.
    ///
    /// input × input price + cache reads × cache read price + 5-minute cache
    /// writes × cache write price + 1-hour cache writes × input price × 2 +
    /// output × output price. When the prompt (input + cache reads + cache
    /// writes) is over a tier's size, that tier's prices apply to the whole
    /// request (Anthropic's long-context rule; models.dev `tiers`).
    static func cost(tokens: ClaudeCostTokens, rates: ClaudeModelRates) -> Double {
        let input = max(0, tokens.input)
        let cacheRead = max(0, tokens.cacheRead)
        let cacheCreation = max(0, tokens.cacheCreation)
        let cacheCreation1h = min(max(0, tokens.cacheCreation1h), cacheCreation)
        let cacheCreation5m = cacheCreation - cacheCreation1h
        let prompt = input + cacheRead + cacheCreation
        let tier = rates.tiers.last { prompt > $0.size }

        let inputRate = tier?.input ?? rates.input
        let outputRate = tier?.output ?? rates.output
        let cacheReadRate = tier?.cacheRead ?? rates.cacheRead ?? inputRate
        let cacheWriteRate = tier?.cacheWrite ?? rates.cacheWrite ?? inputRate

        let dollarsPerMillion = Double(input) * inputRate
            + Double(cacheRead) * cacheReadRate
            + Double(cacheCreation5m) * cacheWriteRate
            + Double(cacheCreation1h) * inputRate * 2
            + Double(max(0, tokens.output)) * outputRate
        return dollarsPerMillion / 1_000_000
    }

    /// Prices for a model ID as written in the logs, or nil when unknown
    /// (including placeholders such as `<synthetic>`). models.dev first, then
    /// the built-in table.
    static func rates(for rawModel: String) -> (rates: ClaudeModelRates, source: ClaudePriceSource)? {
        let candidates = modelIDCandidates(rawModel)
        guard !candidates.isEmpty else { return nil }
        ModelsDevCatalogCache.shared.refreshIfNeeded()
        let catalog = ModelsDevCatalogCache.shared.models
        for candidate in candidates {
            if let rates = catalog[candidate] { return (rates, .modelsDev) }
        }
        for candidate in candidates {
            if let rates = ClaudeBuiltInPricing.table[candidate] { return (rates, .builtIn) }
        }
        return nil
    }

    /// IDs to try, most specific first: as written, without an `anthropic.`
    /// prefix, the `claude-…` part of a dotted route ID, without a `-v1:0`
    /// suffix, `@20250101` as `-20250101` and without it, without `-YYYYMMDD`.
    static func modelIDCandidates(_ raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty, !trimmed.hasPrefix("<") else { return [] }
        var candidates: [String] = []
        func append(_ value: String) {
            guard !value.isEmpty, !candidates.contains(value) else { return }
            candidates.append(value)
        }
        append(trimmed)
        if trimmed.hasPrefix("anthropic.") {
            append(String(trimmed.dropFirst("anthropic.".count)))
        }
        if trimmed.contains("claude-"), let lastDot = trimmed.lastIndex(of: ".") {
            let tail = String(trimmed[trimmed.index(after: lastDot)...])
            if tail.hasPrefix("claude-") { append(tail) }
        }
        var index = 0
        while index < candidates.count {
            let candidate = candidates[index]
            if let atSign = candidate.firstIndex(of: "@") {
                let base = String(candidate[..<atSign])
                let suffix = String(candidate[candidate.index(after: atSign)...])
                if suffix.range(of: #"^\d{8}$"#, options: .regularExpression) != nil {
                    append("\(base)-\(suffix)")
                }
                append(base)
            }
            if let version = candidate.range(of: #"-v\d+:\d+$"#, options: .regularExpression) {
                var base = candidate
                base.removeSubrange(version)
                append(base)
            }
            if let date = candidate.range(of: #"-\d{8}$"#, options: .regularExpression) {
                append(String(candidate[..<date.lowerBound]))
            }
            index += 1
        }
        return candidates
    }
}

// MARK: - Built-in table

/// Copied from Anthropic's pricing page, https://platform.claude.com/docs/en/about-claude/pricing
/// ("Model pricing" table and "Long context pricing"), checked 2026-12-05.
/// Columns: base input, 5-minute cache writes, cache hits and refreshes, output.
/// 1-hour cache writes are 2 × base input on every model, which `cost` applies.
enum ClaudeBuiltInPricing {
    private static func rates(_ input: Double, _ cacheWrite: Double, _ cacheRead: Double, _ output: Double,
                              tiers: [ClaudeModelRates.Tier] = []) -> ClaudeModelRates {
        ClaudeModelRates(input: input, output: output, cacheRead: cacheRead, cacheWrite: cacheWrite, tiers: tiers)
    }

    static let table: [String: ClaudeModelRates] = {
        let fable52 = rates(8, 10, 0.20, 40)
        let fable51 = rates(10, 12.50, 0.25, 50)
        let fable5 = rates(10, 12.50, 1, 50)
        let opus55 = rates(4, 5, 0.20, 20)
        let opus45to5 = rates(5, 6.25, 0.50, 25)
        let opus4 = rates(15, 18.75, 1.50, 75)
        let sonnet55 = rates(2, 2.50, 0.10, 10)
        let sonnet5 = rates(2, 2.50, 0.20, 10)
        let sonnet4 = rates(3, 3.75, 0.30, 15)
        // Haiku 5.5 is priced by prompt length: over 100,000 tokens (input,
        // cache reads and cache writes together) the whole request pays more.
        let haiku55 = rates(0.10, 0.125, 0.01, 0.50, tiers: [
            .init(size: 100_000, input: 0.50, output: 2.50, cacheRead: 0.05, cacheWrite: 0.625),
        ])
        let haiku45 = rates(1, 1.25, 0.10, 5)
        return [
            "claude-fable-5-2": fable52,
            "claude-fable-5-1": fable51,
            "claude-fable-5": fable5,
            "claude-opus-5-5": opus55,
            "claude-opus-5": opus45to5,
            "claude-opus-4-8": opus45to5,
            "claude-opus-4-7": opus45to5,
            "claude-opus-4-6": opus45to5,
            "claude-opus-4-5": opus45to5,
            "claude-opus-4-1": opus4,
            "claude-opus-4": opus4,
            "claude-opus-4-0": opus4,
            "claude-sonnet-5-5": sonnet55,
            "claude-sonnet-5": sonnet5,
            "claude-sonnet-4-6": sonnet4,
            "claude-sonnet-4-5": sonnet4,
            "claude-sonnet-4": sonnet4,
            "claude-sonnet-4-0": sonnet4,
            "claude-haiku-5-5": haiku55,
            "claude-haiku-4-5": haiku45,
        ]
    }()
}

// MARK: - models.dev cache

/// Anthropic and OpenAI prices from https://models.dev/api.json, kept on disk
/// at ~/Library/Caches/kxisland/model-pricing/models-dev-v1.json. Older than
/// 24 hours counts as stale: it is still used while a background refresh runs.
/// A failed fetch is not retried for 15 minutes; only one fetch runs at a time.
final class ModelsDevCatalogCache: @unchecked Sendable {
    static let shared = ModelsDevCatalogCache()

    /// Posted on the main queue after new prices were fetched or loaded.
    static let didChangeNotification = Notification.Name("kxisland.modelPricingDidChange")

    static let defaultURL = URL(string: "https://models.dev/api.json")!
    static let staleAfter: TimeInterval = 24 * 60 * 60
    static let retryAfter: TimeInterval = 15 * 60
    static let fetchTimeout: TimeInterval = 20
    #if DEBUG
    /// Debug builds only: fetch from this URL instead (to test the fallbacks).
    static let debugURLKey = "kxisland.debugModelsDevURL"
    #endif

    struct Status: Equatable, Sendable {
        /// Nil when no models.dev prices are loaded (the built-in table is used).
        var fetchedAt: Date?
        /// The last fetch failed, so the prices shown come from the cache.
        var lastFetchFailed: Bool
    }

    private struct DiskFile: Codable {
        var version: Int
        var fetchedAt: Date
        var models: [String: ClaudeModelRates]
        /// OpenAI / Codex prices. Missing in caches written before Codex cost.
        var openai: [String: ClaudeModelRates]?
    }

    struct Catalogs {
        var anthropic: [String: ClaudeModelRates]
        var openai: [String: ClaudeModelRates]
    }

    private let lock = NSLock()
    private var _models: [String: ClaudeModelRates] = [:]
    private var _openaiModels: [String: ClaudeModelRates] = [:]
    private var fetchedAt: Date?
    private var lastAttempt: Date?
    private var lastFetchFailed = false
    private var isFetching = false
    private var loaded = false

    let fileURL: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("kxisland/model-pricing/models-dev-v1.json")

    private init() {}

    var models: [String: ClaudeModelRates] {
        loadIfNeeded()
        lock.lock()
        defer { lock.unlock() }
        return _models
    }

    var openaiModels: [String: ClaudeModelRates] {
        loadIfNeeded()
        lock.lock()
        defer { lock.unlock() }
        return _openaiModels
    }

    var status: Status {
        loadIfNeeded()
        lock.lock()
        defer { lock.unlock() }
        return Status(fetchedAt: _models.isEmpty && _openaiModels.isEmpty ? nil : fetchedAt, lastFetchFailed: lastFetchFailed)
    }

    private var sourceURL: URL {
        #if DEBUG
        if let text = UserDefaults.standard.string(forKey: Self.debugURLKey), let url = URL(string: text) {
            return url
        }
        #endif
        return Self.defaultURL
    }

    // MARK: Disk

    private func loadIfNeeded() {
        lock.lock()
        let needsLoad = !loaded
        loaded = true
        lock.unlock()
        if needsLoad { reloadFromDisk() }
    }

    /// Reads the disk cache into memory (no cache: no models.dev prices).
    func reloadFromDisk() {
        var file: DiskFile?
        if let data = try? Data(contentsOf: fileURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            file = try? decoder.decode(DiskFile.self, from: data)
            if file?.version != 1 { file = nil }
        }
        lock.lock()
        loaded = true
        _models = file?.models ?? [:]
        _openaiModels = file?.openai ?? [:]
        fetchedAt = file?.fetchedAt
        lock.unlock()
        ClaudeIslandModel.logger.info("pricing: loaded \(file?.models.count ?? 0, privacy: .public) anthropic, \(file?.openai?.count ?? 0, privacy: .public) openai models from cache")
        postChange()
    }

    private func write(_ file: DiskFile) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(file) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: Refresh

    /// Starts a background fetch when the prices are missing or over 24 hours
    /// old and the last try was over 15 minutes ago. `force` (debug) skips
    /// both checks.
    func refreshIfNeeded(force: Bool = false) {
        loadIfNeeded()
        let now = Date()
        lock.lock()
        let missingOpenAI = _openaiModels.isEmpty
        let isStale = missingOpenAI || (fetchedAt.map { now.timeIntervalSince($0) > Self.staleAfter } ?? true)
        let mayRetry = lastAttempt.map { now.timeIntervalSince($0) > Self.retryAfter } ?? true
        guard !isFetching, force || (isStale && mayRetry) else {
            lock.unlock()
            return
        }
        isFetching = true
        lastAttempt = now
        lock.unlock()

        let url = sourceURL
        Task.detached(priority: .utility) { [self] in
            let result = await Self.fetch(url)
            self.finish(result)
        }
    }

    private func finish(_ result: Result<Catalogs, Error>) {
        switch result {
        case let .success(fresh):
            lock.lock()
            // Models the old cache has and the new data lacks keep their old prices.
            var merged = _models
            for (id, rates) in fresh.anthropic { merged[id] = rates }
            var mergedOpenAI = _openaiModels
            for (id, rates) in fresh.openai { mergedOpenAI[id] = rates }
            let now = Date()
            _models = merged
            _openaiModels = mergedOpenAI
            fetchedAt = now
            lastFetchFailed = false
            isFetching = false
            lock.unlock()
            write(DiskFile(version: 1, fetchedAt: now, models: merged, openai: mergedOpenAI))
            ClaudeIslandModel.logger.info("pricing: models.dev ok, \(fresh.anthropic.count, privacy: .public) anthropic (\(merged.count, privacy: .public) kept), \(fresh.openai.count, privacy: .public) openai (\(mergedOpenAI.count, privacy: .public) kept)")
        case let .failure(error):
            lock.lock()
            lastFetchFailed = true
            isFetching = false
            lock.unlock()
            ClaudeIslandModel.logger.info("pricing: models.dev failed \(error.localizedDescription, privacy: .public)")
        }
        postChange()
    }

    private func postChange() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    private struct FetchError: LocalizedError {
        let errorDescription: String?
    }

    /// A plain GET of the public catalogue: no cookies, no headers about this Mac.
    private static func fetch(_ url: URL) async -> Result<Catalogs, Error> {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = fetchTimeout
        configuration.timeoutIntervalForResource = fetchTimeout
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(from: url)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { return .failure(FetchError(errorDescription: "HTTP \(code)")) }
            let models = try autoreleasepool { try parseCatalogs(data) }
            return .success(models)
        } catch {
            return .failure(error)
        }
    }

    /// Anthropic prices, kept for tests and older callers.
    static func parseCatalog(_ data: Data) throws -> [String: ClaudeModelRates] {
        try parseCatalogs(data).anthropic
    }

    /// The anthropic and openai providers' priced models. Throws when neither
    /// has a model with both an input and an output price.
    static func parseCatalogs(_ data: Data) throws -> Catalogs {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw FetchError(errorDescription: "No models.dev catalogue")
        }
        let anthropic = pricedModels(root["anthropic"], legacyTierSize: 200_000)
        let openai = pricedModels(root["openai"], legacyTierSize: 272_000)
        guard !anthropic.isEmpty || !openai.isEmpty else {
            throw FetchError(errorDescription: "No priced anthropic or openai models")
        }
        return Catalogs(anthropic: anthropic, openai: openai)
    }

    private static func pricedModels(_ provider: Any?, legacyTierSize: Int) -> [String: ClaudeModelRates] {
        guard let provider = provider as? [String: Any],
              let models = provider["models"] as? [String: Any] else { return [:] }
        var result: [String: ClaudeModelRates] = [:]
        for (key, value) in models {
            guard let model = value as? [String: Any],
                  let cost = model["cost"] as? [String: Any],
                  let rates = rates(cost, legacyTierSize: legacyTierSize) else { continue }
            let id = ((model["id"] as? String) ?? key).lowercased()
            result[id] = rates
        }
        return result
    }

    private static func rates(_ cost: [String: Any], legacyTierSize: Int = 200_000) -> ClaudeModelRates? {
        func number(_ object: [String: Any], _ key: String) -> Double? {
            (object[key] as? NSNumber)?.doubleValue
        }
        guard let input = number(cost, "input"), let output = number(cost, "output") else { return nil }
        var tiers: [ClaudeModelRates.Tier] = []
        if let list = cost["tiers"] as? [[String: Any]] {
            for item in list {
                let tier = item["tier"] as? [String: Any]
                let type = tier?["type"] as? String ?? "context"
                guard type == "context", let size = (tier?["size"] as? NSNumber)?.intValue else { continue }
                tiers.append(.init(size: size, input: number(item, "input"), output: number(item, "output"),
                                   cacheRead: number(item, "cache_read"), cacheWrite: number(item, "cache_write")))
            }
        } else if let over = cost["context_over_200k"] as? [String: Any] {
            // Legacy field models.dev derives from a long-context tier.
            tiers.append(.init(size: legacyTierSize, input: number(over, "input"), output: number(over, "output"),
                               cacheRead: number(over, "cache_read"), cacheWrite: number(over, "cache_write")))
        }
        return ClaudeModelRates(input: input, output: output,
                                cacheRead: number(cost, "cache_read"), cacheWrite: number(cost, "cache_write"),
                                tiers: tiers.sorted { $0.size < $1.size })
    }
}
