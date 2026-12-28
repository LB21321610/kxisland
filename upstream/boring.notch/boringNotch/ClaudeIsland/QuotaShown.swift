//
//  QuotaShown.swift
//  boringNotch
//
//  kxisland: which AIs' usage is shown, in the closed notch and in the Usage
//  tab (a choice for each). Foundation only, so tools/dev/quota-tests can
//  run it without the app.
//

import Foundation

/// One AI whose usage can be shown.
enum QuotaShownAI: RawRepresentable, Hashable {
    case claude
    case codex
    /// QuotaSource.id, and one currency (ISO code) of a service with several;
    /// nil: the first one that holds money.
    case source(String, currency: String? = nil)

    init?(rawValue: String) {
        switch rawValue {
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
        case .claude: return "claude"
        case .codex: return "codex"
        case let .source(id, currency): return "source:" + id + (currency.map { ":" + $0 } ?? "")
        }
    }

    var sourceID: String? {
        if case let .source(id, _) = self { return id } else { return nil }
    }

    /// The same AI, whatever the currency.
    func isSame(as other: Self) -> Bool {
        sourceID == nil ? self == other : sourceID == other.sourceID
    }
}

/// Where usage is shown. Each place has its own list of AIs.
enum QuotaPlace: CaseIterable {
    case closedNotch
    case usageTab

    /// The list, separated by commas.
    var key: String {
        switch self {
        case .closedNotch: return "kxisland.quotaClosedShown"
        case .usageTab: return "kxisland.quotaShown"
        }
    }

    /// The choice from before there were lists, read until the list is set.
    private var legacyToolKey: String {
        switch self {
        case .closedNotch: return "kxisland.quotaClosedProvider"
        case .usageTab: return "kxisland.quotaTabProvider"
        }
    }

    func shown(in defaults: UserDefaults) -> [QuotaShownAI] {
        if let list = defaults.string(forKey: key) { return QuotaShown.parse(list) }
        let tool = defaults.string(forKey: legacyToolKey)
        // There, "sources" meant all of them; the two sides were the closed notch's.
        if self == .usageTab, tool == "sources" { return QuotaShown.normalized(Self.sourceIDs(in: defaults).map { .source($0) }) }
        return QuotaShown.legacy(tool: tool, left: defaults.string(forKey: "kxisland.quotaLeftSlot"), right: defaults.string(forKey: "kxisland.quotaRightSlot"))
    }

    /// The sources added in Settings (QuotaSourceSettings), in their order.
    private static func sourceIDs(in defaults: UserDefaults) -> [String] {
        struct Source: Decodable { let id: String }
        return defaults.data(forKey: "kxisland.quotaSources").flatMap { try? JSONDecoder().decode([Source].self, from: $0) }?.map(\.id) ?? []
    }

    func setShown(_ shown: [QuotaShownAI], in defaults: UserDefaults) {
        defaults.set(QuotaShown.text(QuotaShown.normalized(shown)), forKey: key)
    }
}

/// A list of shown AIs: in the order they were chosen, each once, never empty.
enum QuotaShown {
    static let limit = 4

    static func normalized(_ list: [QuotaShownAI]) -> [QuotaShownAI] {
        var result: [QuotaShownAI] = []
        for ai in list where !result.contains(where: ai.isSame) { result.append(ai) }
        return result.isEmpty ? [.claude] : Array(result.prefix(limit))
    }

    static func parse(_ text: String) -> [QuotaShownAI] {
        normalized(text.split(separator: ",").compactMap { QuotaShownAI(rawValue: String($0)) })
    }

    static func text(_ list: [QuotaShownAI]) -> String {
        list.map(\.rawValue).joined(separator: ",")
    }

    /// The choice made before there were lists: a tool ("claude", "codex",
    /// "both") or, for "sources", the closed notch's two sides.
    static func legacy(tool: String?, left: String?, right: String?) -> [QuotaShownAI] {
        switch tool {
        case "codex": return [.codex]
        case "both": return [.claude, .codex]
        case "sources": return normalized([left ?? "claude", right ?? ""].compactMap(QuotaShownAI.init(rawValue:)))
        default: return [.claude]
        }
    }

    /// Whether `ai` can be added or taken off: at most `limit`, at least one.
    static func canToggle(_ ai: QuotaShownAI, in list: [QuotaShownAI]) -> Bool {
        list.contains(where: ai.isSame) ? list.count > 1 : list.count < limit
    }

    static func toggled(_ ai: QuotaShownAI, in list: [QuotaShownAI]) -> [QuotaShownAI] {
        guard canToggle(ai, in: list) else { return list }
        return list.contains(where: ai.isSame) ? list.filter { !ai.isSame(as: $0) } : list + [ai]
    }
}
