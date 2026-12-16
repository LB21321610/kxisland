//
//  ClaudePlanCatalog.swift
//  boringNotch
//
//  kxisland: Claude's individual plans, their prices and how much each one's
//  5-hour and weekly quotas hold, in units of Pro's. The plan advisor
//  (ClaudePlanAdvisor) turns the account's usage percentages into these units.
//
//  Checked on 2026-12-16 against:
//    https://claude.com/pricing
//    https://support.claude.com/en/articles/11049741-what-is-the-max-plan
//    https://claude.com/changelog/ultra-plan
//    https://support.claude.com/en/articles/12429409-manage-usage-credits-for-paid-claude-plans
//  Anthropic changes these (weekly limits went up 25% in September 2026; Max
//  20x became Ultra in October–November 2026): update the table and release.
//
//  Foundation only, so the algorithm tests can compile it on its own.
//

import Foundation

enum ClaudePlan: String, CaseIterable, Codable, Sendable {
    case pro
    case max
    case ultra

    var displayName: String {
        switch self {
        case .pro: return "Pro"
        case .max: return "Max"
        case .ultra: return "Ultra"
        }
    }
}

struct ClaudePlanInfo: Equatable, Sendable {
    let plan: ClaudePlan
    /// US dollars a month, paid monthly.
    let monthlyDollars: Int
    /// The 5-hour quota in Pro's 5-hour quotas; nil when the plan has none.
    let fiveHourMultiple: Double?
    /// The weekly quota in Pro's weekly quotas.
    let weeklyMultiple: Double
}

enum ClaudePlanCatalog {
    static let checkedOn = "2026-12-16"
    static let sources = [
        "https://claude.com/pricing",
        "https://support.claude.com/en/articles/11049741-what-is-the-max-plan",
        "https://claude.com/changelog/ultra-plan",
        "https://support.claude.com/en/articles/12429409-manage-usage-credits-for-paid-claude-plans",
    ]

    /// Cheapest first.
    static let plans: [ClaudePlanInfo] = [
        ClaudePlanInfo(plan: .pro, monthlyDollars: 20, fiveHourMultiple: 1, weeklyMultiple: 1),
        ClaudePlanInfo(plan: .max, monthlyDollars: 100, fiveHourMultiple: 5, weeklyMultiple: 5),
        // Verified Ultra accounts have no 5-hour limit (unverified ones have a
        // temporary one, which is not modelled).
        ClaudePlanInfo(plan: .ultra, monthlyDollars: 200, fiveHourMultiple: nil, weeklyMultiple: 10),
    ]

    static func info(_ plan: ClaudePlan) -> ClaudePlanInfo {
        plans.first { $0.plan == plan }!
    }

    /// The plan Claude Code's login names (Keychain `claudeAiOauth`).
    /// `subscriptionType` is "pro" / "max" / …; a Max login whose
    /// `rateLimitTier` mentions 20x is the old Max 20x, now Ultra. Only "pro"
    /// has been seen on a real account; the others are read by name.
    static func detect(subscriptionType: String?, rateLimitTier: String?) -> ClaudePlanDetection {
        guard let raw = subscriptionType?.trimmingCharacters(in: .whitespaces).lowercased(), !raw.isEmpty else {
            return .unknown
        }
        let tier = rateLimitTier?.lowercased() ?? ""
        switch raw {
        case "pro": return .plan(.pro)
        case "max": return .plan(tier.contains("20x") ? .ultra : .max)
        case "ultra": return .plan(.ultra)
        default: return .unsupported(raw)
        }
    }
}

/// Which plan the advice is for.
enum ClaudePlanDetection: Equatable, Sendable {
    case plan(ClaudePlan)
    /// Team, Enterprise, free or anything else: no advice.
    case unsupported(String)
    case unknown

    var plan: ClaudePlan? {
        if case let .plan(plan) = self { return plan }
        return nil
    }

    /// What a history record stores: "pro" / "max" / "ultra", the raw name of
    /// another plan, or nil.
    var recordValue: String? {
        switch self {
        case let .plan(plan): return plan.rawValue
        case let .unsupported(raw): return raw
        case .unknown: return nil
        }
    }
}
