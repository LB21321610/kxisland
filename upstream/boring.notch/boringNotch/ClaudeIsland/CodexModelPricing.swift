//
//  CodexModelPricing.swift
//  boringNotch
//
//  kxisland: API prices for Codex / OpenAI models, used to estimate what the
//  local Codex logs would cost. Prices come from models.dev (cached on disk),
//  then a built-in table copied from the same catalogue.
//
//  Codex counts cached tokens inside input_tokens, unlike Claude Code. The
//  cost is uncached input, cached input, cache writes and output, each at its
//  own price. A prompt over a long-context tier pays that tier on the whole
//  request.
//

import Foundation

/// Token counts of one Codex request, as written in the logs.
struct CodexCostTokens: Equatable, Sendable {
    /// Includes `cached`.
    var input: Int
    var cached: Int
    var cacheWrite: Int
    var output: Int

    var uncached: Int { max(0, input - cached) }
    var total: Int { max(0, input) + max(0, output) + max(0, cacheWrite) }
}

enum CodexModelPricing {
    /// Estimated cost in US dollars.
    static func cost(tokens: CodexCostTokens, rates: ClaudeModelRates) -> Double {
        let input = max(0, tokens.input)
        let cached = min(max(0, tokens.cached), input)
        let uncached = input - cached
        let cacheWrite = max(0, tokens.cacheWrite)
        let output = max(0, tokens.output)
        let prompt = input + cacheWrite
        let tier = rates.tiers.last { prompt > $0.size }

        let inputRate = tier?.input ?? rates.input
        let outputRate = tier?.output ?? rates.output
        let cacheReadRate = tier?.cacheRead ?? rates.cacheRead ?? inputRate
        let cacheWriteRate = tier?.cacheWrite ?? rates.cacheWrite ?? inputRate

        let dollarsPerMillion = Double(uncached) * inputRate
            + Double(cached) * cacheReadRate
            + Double(cacheWrite) * cacheWriteRate
            + Double(output) * outputRate
        return dollarsPerMillion / 1_000_000
    }

    /// Prices for a model ID as written in the logs, or nil when unknown.
    static func rates(for rawModel: String) -> (rates: ClaudeModelRates, source: ClaudePriceSource)? {
        let candidates = modelIDCandidates(rawModel)
        guard !candidates.isEmpty else { return nil }
        ModelsDevCatalogCache.shared.refreshIfNeeded()
        let catalog = ModelsDevCatalogCache.shared.openaiModels
        for candidate in candidates {
            if let rates = catalog[candidate] { return (rates, .modelsDev) }
        }
        for candidate in candidates {
            if let rates = CodexBuiltInPricing.table[candidate] { return (rates, .builtIn) }
        }
        return nil
    }

    /// IDs to try: as written, without an `openai.` prefix, without a date suffix.
    static func modelIDCandidates(_ raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty, !trimmed.hasPrefix("<") else { return [] }
        var candidates: [String] = []
        func append(_ value: String) {
            guard !value.isEmpty, !candidates.contains(value) else { return }
            candidates.append(value)
        }
        append(trimmed)
        if trimmed.hasPrefix("openai.") {
            append(String(trimmed.dropFirst("openai.".count)))
        }
        var index = 0
        while index < candidates.count {
            let candidate = candidates[index]
            if let date = candidate.range(of: #"-\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) {
                append(String(candidate[..<date.lowerBound]))
            }
            if let date = candidate.range(of: #"-\d{8}$"#, options: .regularExpression) {
                append(String(candidate[..<date.lowerBound]))
            }
            index += 1
        }
        return candidates
    }
}

/// Copied from models.dev's OpenAI catalogue, checked 2026-12-29.
/// Columns: input, cache writes (nil: the input price), cache hits, output.
enum CodexBuiltInPricing {
    private static func rates(_ input: Double, _ cacheWrite: Double?, _ cacheRead: Double?, _ output: Double,
                              tiers: [ClaudeModelRates.Tier] = []) -> ClaudeModelRates {
        ClaudeModelRates(input: input, output: output, cacheRead: cacheRead, cacheWrite: cacheWrite, tiers: tiers)
    }

    private static func long(_ size: Int, _ input: Double, _ cacheWrite: Double?, _ cacheRead: Double?, _ output: Double)
        -> ClaudeModelRates.Tier {
        .init(size: size, input: input, output: output, cacheRead: cacheRead, cacheWrite: cacheWrite)
    }

    static let table: [String: ClaudeModelRates] = {
        let gpt54 = rates(2.5, nil, 0.25, 15, tiers: [long(272_000, 5, nil, 0.5, 22.5)])
        let gpt55 = rates(5, nil, 0.5, 30, tiers: [long(272_000, 10, nil, 1, 45)])
        let gpt56sol = rates(5, 6.25, 0.5, 30, tiers: [long(272_000, 10, 12.5, 1, 45)])
        let gpt56luna = rates(0.2, 0.25, 0.02, 1.2, tiers: [long(272_000, 0.4, 0.5, 0.04, 1.8)])
        let gpt56terra = rates(2, 2.5, 0.2, 12, tiers: [long(272_000, 4, 5, 0.4, 18)])
        let gpt6luna = rates(0.1, 0.125, 0.01, 0.5, tiers: [long(272_000, 0.2, 0.25, 0.02, 0.75)])
        let gpt6sol = rates(2, 2.5, 0.2, 10, tiers: [long(272_000, 4, 5, 0.4, 15)])
        let gpt61sol = rates(2, 2.5, 0.1, 10, tiers: [long(272_000, 4, 5, 0.2, 15)])
        let gpt61terra = rates(1, 1.25, 0.05, 5, tiers: [long(272_000, 2, 2.5, 0.1, 7.5)])
        let gpt62sol = rates(2, 2.5, 0.1, 10, tiers: [long(272_000, 4, 5, 0.2, 15)])
        let astra = rates(8, 10, 0.4, 40, tiers: [long(272_000, 16, 20, 0.8, 60)])
        let astra6 = rates(10, 12.5, 1, 50, tiers: [long(272_000, 20, 25, 2, 75)])
        return [
            "gpt-4.1": rates(2, nil, 0.5, 8),
            "gpt-4.1-mini": rates(0.4, nil, 0.1, 1.6),
            "gpt-4o": rates(2.5, nil, 1.25, 10),
            "gpt-4o-mini": rates(0.15, nil, 0.075, 0.6),
            "gpt-5.1": rates(1.25, nil, 0.125, 10),
            "gpt-5.2": rates(1.75, nil, 0.175, 14),
            "gpt-5.2-pro": rates(21, nil, nil, 168),
            "gpt-5.3-codex": rates(1.75, nil, 0.175, 14),
            "gpt-5.4": gpt54,
            "gpt-5.4-mini": rates(0.75, nil, 0.075, 4.5),
            "gpt-5.4-nano": rates(0.2, nil, 0.02, 1.25),
            "gpt-5.4-pro": rates(30, nil, nil, 180, tiers: [long(272_000, 60, nil, nil, 270)]),
            "gpt-5.5": gpt55,
            "gpt-5.5-pro": rates(30, nil, nil, 180, tiers: [long(272_000, 60, nil, nil, 270)]),
            "gpt-5.6": gpt56sol,
            "gpt-5.6-sol": gpt56sol,
            "gpt-5.6-luna": gpt56luna,
            "gpt-5.6-terra": gpt56terra,
            "gpt-6-astra": astra6,
            "gpt-6-luna": gpt6luna,
            "gpt-6-sol": gpt6sol,
            "gpt-6.1-sol": gpt61sol,
            "gpt-6.1-terra": gpt61terra,
            "gpt-6.2-astra": astra,
            "gpt-6.2-sol": gpt62sol,
            "gpt-6.3-astra": astra,
            "gpt-daybreak-blue-latest": gpt56sol,
        ]
    }()
}
