//
//  QuotaSourceData.swift
//  boringNotch
//
//  kxisland: the balance or plan quota of AI services other than Claude and
//  Codex: relay sites (new-api, one-api, sub2api) and official APIs. This file
//  holds the plain values and the parsers of relay sites and the first official
//  APIs (the others are in QuotaSourceServices.swift); it uses Foundation only,
//  so tools/dev/quota-tests can run it without the app.
//
//  The answer shapes come from the open-source back ends themselves and from
//  the services' documentation. The GLM plan endpoint is not documented; its
//  shape follows CodexBar (MIT, see CREDITS.md).
//

import Foundation

/// The software a relay site runs.
enum QuotaRelayBackend: String, Codable, CaseIterable, Sendable {
    case newAPI
    case sub2API
    /// one-api and the many forks that keep its old billing endpoints.
    case oneAPI

    var displayName: String {
        switch self {
        case .newAPI: return "new-api"
        case .sub2API: return "sub2api"
        case .oneAPI: return "one-api"
        }
    }
}

enum QuotaUnit: Equatable, Sendable {
    /// ISO code, "USD" or "CNY" (or a service's own, "DIEM").
    case currency(String)
    /// A relay's own currency sign.
    case symbol(String)
    case tokens
    /// Points or credits a service sells.
    case credits
    /// The site does not say what it counts in.
    case unknown

    var symbol: String {
        switch self {
        case .currency("USD"): return "$"
        case .currency("CNY"): return "¥"
        case .currency("EUR"): return "€"
        case let .currency(code): return code + " "
        case let .symbol(symbol): return symbol
        case .tokens, .credits, .unknown: return ""
        }
    }

    var currencyCode: String? {
        if case let .currency(code) = self { return code } else { return nil }
    }
}

struct QuotaBalance: Equatable, Sendable {
    enum Scope: Equatable, Sendable {
        case key
        case account
        /// The site may answer for the key or for the account and does not say which.
        case unknown
    }

    var scope: Scope
    /// Nil when unlimited, or when the service only tells what was used.
    var remaining: Double?
    var used: Double?
    var total: Double?
    var unit: QuotaUnit
    var isUnlimited = false
    /// `used` is what was spent since the 1st of this month (UTC), and a total
    /// is the user's own budget for it.
    var isMonthSpend = false

    /// 0...1 of the total that is left; nil without a total.
    var remainingFraction: Double? {
        guard let remaining, let total, total > 0 else { return nil }
        return min(max(remaining / total, 0), 1)
    }
}

struct QuotaSourceWindow: Equatable, Sendable {
    let minutes: Int
    /// 0...100.
    let usedPercentage: Double
    var resetsAt: Date?
    /// The models that share this window, when a service counts them apart ("Gemini").
    var pool: String?
    /// The plan's own billing period instead of a rolling window.
    var isPeriod = false
    /// What is left in it and its size, when the service counts in credits.
    var credits: Credits?

    struct Credits: Equatable, Sendable {
        let remaining: Double
        let total: Double
    }
}

struct QuotaSourceSnapshot: Equatable, Sendable {
    var windows: [QuotaSourceWindow] = []
    var balances: [QuotaBalance] = []
    var plan: String?
    var backend: QuotaRelayBackend?
    /// The key was accepted, but the service has no way to ask for a balance.
    var isKeyOnly = false
    /// Tells one key from another, for a key that can be replaced outside kxisland.
    var keyMark: String?
    var fetchedAt: Date

    var isEmpty: Bool { windows.isEmpty && balances.isEmpty && !isKeyOnly }

    /// With the user's own budget, a month's spending becomes an amount left.
    func applying(budget: Double?) -> Self {
        guard let budget, budget > 0 else { return self }
        var result = self
        for index in result.balances.indices where result.balances[index].isMonthSpend {
            result.balances[index].total = budget
            result.balances[index].remaining = budget - (result.balances[index].used ?? 0)
        }
        return result
    }

    /// In each unit the balance that runs out first: a key's own limit and the
    /// account's balance both apply, so the smaller one is what can still be
    /// spent. Amounts in different units are separate money (DeepSeek's dollars
    /// and yuan) and are never compared.
    var mainBalances: [QuotaBalance] {
        var result: [QuotaBalance] = []
        for balance in balances {
            guard let left = balance.remaining else { continue }
            if let index = result.firstIndex(where: { $0.unit == balance.unit }) {
                if left < result[index].remaining ?? 0 { result[index] = balance }
            } else {
                result.append(balance)
            }
        }
        return result.isEmpty ? Array(balances.prefix(1)) : result
    }

    var mainBalance: QuotaBalance? { mainBalances.first }

    /// The currencies that hold money (or owe some), when there are several.
    var fundedCurrencies: [String] {
        let all = mainBalances
        return all.count < 2 ? [] : all.filter { $0.remaining != 0 }.compactMap(\.unit.currencyCode)
    }

    /// The currencies that have held money: the `known` ones and those that do
    /// now. Another key can be another account, whose money `known` is not about.
    func fundedCurrencies(known: [String], keyMark: String?) -> [String] {
        let known = keyMark == self.keyMark ? known : []
        return known + fundedCurrencies.filter { !known.contains($0) }
    }

    /// The balances that can run out. A currency that never held money
    /// (`funded`: those that did) is always at 0 and must not alert.
    func watchedBalances(funded: [String]) -> [QuotaBalance] {
        let all = mainBalances
        guard all.count > 1 else { return all }
        let watched = all.filter { balance in
            balance.remaining != 0 || balance.unit.currencyCode.map(funded.contains) == true
        }
        return watched.isEmpty ? Array(all.prefix(1)) : watched
    }
}

enum QuotaSourceError: Error, Equatable, Sendable {
    /// No key saved for this source.
    case missingKey
    /// macOS does not let the app read its Keychain item without asking.
    case needsKeychainAccess
    case unauthorized
    case rateLimited(retryAfter: TimeInterval?)
    case noPlan
    /// The site answered, but not as any known back end.
    case unsupported
    /// A custom source's answer has no number in the named field.
    case noField
    /// A command-line tool is missing or too old (its name).
    case needsTool(String)
    /// Its login is missing or has run out (the command that renews it).
    case needsLogin(String)
    /// DeepSeek Harness has no API key saved, or DeepSeek refused it.
    case needsHarnessKey(refused: Bool)
    /// Google does not serve personal accounts through Gemini CLI any more.
    case geminiRetired
    /// The address sent the request on to another host; the key was not sent there.
    case redirected
    case http(Int)
    /// Already localized by the system.
    case network(String)
}

// MARK: - Address

enum QuotaSourceAddress {
    /// The base address of a relay from what the user pasted: "https://" is
    /// added, a trailing "/v1" (as in the API address the site gives) is taken
    /// off. Nil when a key must not be sent there: plain http (except this
    /// Mac), or an address with a user name, query or fragment.
    static func normalize(_ text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard var parts = URLComponents(string: text),
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else { return nil }
        switch parts.scheme?.lowercased() {
        case "https": parts.scheme = "https"
        case "http" where isLoopback(host): parts.scheme = "http"
        default: return nil
        }
        parts.host = host
        var path = parts.path
        for suffix in ["/chat/completions", "/messages", "/responses"] where path.hasSuffix(suffix) {
            path.removeLast(suffix.count)
        }
        while path.hasSuffix("/") { path.removeLast() }
        if path == "/v1" || path.hasSuffix("/v1") { path.removeLast(3) }
        while path.hasSuffix("/") { path.removeLast() }
        parts.path = path
        return parts.url
    }

    /// The full address of a custom source: kept as typed (path and query too),
    /// under the same rules about where a key may be sent.
    static func endpoint(_ text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard var parts = URLComponents(string: text), let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.fragment == nil else { return nil }
        switch parts.scheme?.lowercased() {
        case "https": parts.scheme = "https"
        case "http" where isLoopback(host): parts.scheme = "http"
        default: return nil
        }
        parts.host = host
        return parts.url
    }

    /// `path` below `base`. A base that already ends with the start of the path
    /// (".../api" and "/api/v1/key") does not repeat it.
    static func join(_ base: URL, _ path: String) -> URL? {
        var base = base.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        for count in stride(from: parts.count - 1, to: 0, by: -1) {
            let start = "/" + parts.prefix(count).joined(separator: "/")
            // Only the path may overlap, never the host.
            if base.hasSuffix(start), URL(string: base)?.path.hasSuffix(start) == true {
                base.removeLast(start.count)
                break
            }
        }
        return URL(string: base + path)
    }

    static func isLoopback(_ host: String) -> Bool {
        ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
    }

    /// Same scheme, host and port: the only place a key may go.
    static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        func port(_ url: URL) -> Int { url.port ?? (url.scheme?.lowercased() == "http" ? 80 : 443) }
        return a.scheme?.lowercased() == b.scheme?.lowercased()
            && a.host?.lowercased() == b.host?.lowercased() && port(a) == port(b)
    }
}

// MARK: - Parsers

enum QuotaSourceParser {
    /// one-api and new-api answer this much for a key without a limit.
    static let unlimitedSentinel = 100_000_000.0

    static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Numbers arrive as numbers or as strings; true/false is not a number.
    static func number(_ value: Any?) -> Double? {
        let result: Double?
        switch value {
        case let number as NSNumber:
            result = CFGetTypeID(number) == CFBooleanGetTypeID() ? nil : number.doubleValue
        case let string as String: result = Double(string.trimmingCharacters(in: .whitespaces))
        default: result = nil
        }
        return result.flatMap { $0.isFinite && abs($0) < 1e15 ? $0 : nil }
    }

    static func percentage(_ value: Double) -> Double { min(max(value, 0), 100) }

    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }

    static func text(_ value: Any?, limit: Int = 40) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return String(text.prefix(limit))
    }

    // MARK: new-api / one-api

    /// How a relay counts, from its public GET /api/status.
    struct RelayUnits: Equatable, Sendable {
        /// Raw quota for one shown unit.
        var rawPerUnit: Double
        var unit: QuotaUnit
    }

    static func relayUnits(_ data: Data) -> RelayUnits? {
        guard let status = object(data)?["data"] as? [String: Any],
              let perUnit = number(status["quota_per_unit"]), perUnit > 0 else { return nil }
        func rate(_ key: String) -> Double? { number(status[key]).flatMap { $0 > 0 ? $0 : nil } }
        switch (status["quota_display_type"] as? String)?.uppercased() {
        case "TOKENS":
            return .init(rawPerUnit: 1, unit: .tokens)
        case "CNY":
            // Without the rate the amount cannot be converted: show dollars.
            guard let rate = rate("usd_exchange_rate") else { return .init(rawPerUnit: perUnit, unit: .currency("USD")) }
            return .init(rawPerUnit: perUnit / rate, unit: .currency("CNY"))
        case "CUSTOM":
            guard let rate = rate("custom_currency_exchange_rate"), let symbol = text(status["custom_currency_symbol"]) else {
                return .init(rawPerUnit: perUnit, unit: .currency("USD"))
            }
            return .init(rawPerUnit: perUnit / rate, unit: .symbol(String(symbol.prefix(3))))
        case "USD":
            return .init(rawPerUnit: perUnit, unit: .currency("USD"))
        default:
            // one-api, and new-api before it had display types.
            return status["display_in_currency"] as? Bool == false
                ? .init(rawPerUnit: 1, unit: .tokens)
                : .init(rawPerUnit: perUnit, unit: .currency("USD"))
        }
    }

    /// new-api GET /api/usage/token/. Nil: another back end's answer.
    static func newAPI(token data: Data, units: RelayUnits, now: Date) -> QuotaSourceSnapshot? {
        guard let usage = object(data)?["data"] as? [String: Any],
              usage["object"] as? String == "token_usage" || usage["total_available"] != nil,
              let available = number(usage["total_available"]) else { return nil }
        func shown(_ raw: Double?) -> Double? { raw.map { $0 / units.rawPerUnit } }
        let used = number(usage["total_used"])
        let unlimited = usage["unlimited_quota"] as? Bool ?? false
        var balances: [QuotaBalance] = []
        if let user = usage["user_quota"] as? [String: Any], let left = number(user["total_available"]) {
            balances.append(.init(scope: .account, remaining: shown(left), used: shown(number(user["total_used"])), unit: units.unit))
        }
        if !unlimited {
            balances.append(.init(scope: .key, remaining: shown(available), used: shown(used),
                                  total: shown(number(usage["total_granted"])), unit: units.unit))
        } else if balances.isEmpty {
            balances.append(.init(scope: .key, used: shown(used), unit: units.unit, isUnlimited: true))
        }
        return .init(balances: balances, backend: .newAPI, fetchedAt: now)
    }

    /// one-api GET /v1/dashboard/billing/subscription and …/usage. The amounts
    /// are already in the site's unit. Whether they are the key's or the
    /// account's is a site setting the answer does not tell.
    static func oneAPI(subscription: Data, usage: Data, units: RelayUnits?, now: Date) -> QuotaSourceSnapshot? {
        guard let plan = object(subscription), plan["error"] == nil, let total = number(plan["hard_limit_usd"]),
              let spent = object(usage), spent["error"] == nil, let cents = number(spent["total_usage"]) else { return nil }
        let used = cents / 100
        let unit = units?.unit ?? .unknown
        let balance: QuotaBalance = total == unlimitedSentinel
            ? .init(scope: .key, used: used, unit: unit, isUnlimited: true)
            : .init(scope: .unknown, remaining: total - used, used: used, total: total, unit: unit)
        return .init(balances: [balance], backend: .oneAPI, fetchedAt: now)
    }

    // MARK: sub2api

    /// GET /v1/usage: a key with its own limits, a subscription or a wallet.
    static func sub2API(_ data: Data, now: Date) -> QuotaSourceSnapshot? {
        guard let root = object(data), let mode = root["mode"] as? String,
              mode == "quota_limited" || mode == "unrestricted" else { return nil }
        let dollars = QuotaUnit.currency("USD")
        let spent = ((root["usage"] as? [String: Any])?["total"] as? [String: Any]).flatMap { number($0["actual_cost"]) }
        var result = QuotaSourceSnapshot(backend: .sub2API, fetchedAt: now)

        for limit in root["rate_limits"] as? [[String: Any]] ?? [] {
            guard let minutes = ["5h": 300, "1d": 1440, "7d": 10_080][limit["window"] as? String ?? ""],
                  let total = number(limit["limit"]), total > 0, let used = number(limit["used"]) else { continue }
            result.windows.append(.init(minutes: minutes, usedPercentage: percentage(used / total * 100), resetsAt: date(limit["reset_at"])))
        }
        if let quota = root["quota"] as? [String: Any], let left = number(quota["remaining"]) {
            result.balances.append(.init(scope: .key, remaining: left, used: number(quota["used"]), total: number(quota["limit"]), unit: dollars))
        }
        if let subscription = root["subscription"] as? [String: Any] {
            for (name, minutes) in [("daily", 1440), ("weekly", 10_080), ("monthly", 43_200)] {
                guard let total = number(subscription["\(name)_limit_usd"]), total > 0,
                      let used = number(subscription["\(name)_usage_usd"]) else { continue }
                let reset = name == "weekly"
                    ? date(subscription["weekly_window_start"])?.addingTimeInterval(7 * 86_400) : nil
                result.windows.append(.init(minutes: minutes, usedPercentage: percentage(used / total * 100), resetsAt: reset))
            }
        }
        if let balance = number(root["balance"]) {
            result.balances.append(.init(scope: .account, remaining: balance, used: nil, unit: dollars))
        } else if mode == "unrestricted" {
            result.plan = text(root["planName"])
        }
        // Nothing limits this key (or the site leaves the limits out): what it spent.
        if result.isEmpty {
            result.balances = [.init(scope: .key, used: spent, unit: dollars, isUnlimited: number(root["remaining"]) == -1)]
        }
        return result
    }

    // MARK: Official APIs

    /// DeepSeek GET /user/balance: one entry per currency, the ones with money first.
    static func deepSeek(_ data: Data, now: Date) -> QuotaSourceSnapshot? {
        guard let infos = object(data)?["balance_infos"] as? [[String: Any]] else { return nil }
        let balances: [QuotaBalance] = infos.compactMap { info in
            guard let left = number(info["total_balance"]), let currency = text(info["currency"]) else { return nil }
            return .init(scope: .account, remaining: left, unit: .currency(currency.uppercased()))
        }
        guard !balances.isEmpty else { return nil }
        let sorted = balances.filter { $0.remaining != 0 } + balances.filter { $0.remaining == 0 }
        return .init(balances: sorted, fetchedAt: now)
    }

    /// Kimi Open Platform GET /v1/users/me/balance: yuan on .cn, dollars on .ai.
    static func moonshot(_ data: Data, currency: String, now: Date) -> QuotaSourceSnapshot? {
        guard let balance = object(data)?["data"] as? [String: Any],
              let left = number(balance["available_balance"]) else { return nil }
        return .init(balances: [.init(scope: .account, remaining: left, unit: .currency(currency))], fetchedAt: now)
    }

    /// OpenRouter GET /api/v1/key, and /api/v1/credits when the key may read it.
    static func openRouter(key: Data, credits: Data?, now: Date) -> QuotaSourceSnapshot? {
        guard let info = object(key)?["data"] as? [String: Any], let used = number(info["usage"]) else { return nil }
        let dollars = QuotaUnit.currency("USD")
        var result = QuotaSourceSnapshot(fetchedAt: now)
        if let credits, let account = object(credits)?["data"] as? [String: Any],
           let total = number(account["total_credits"]), let spent = number(account["total_usage"]) {
            result.balances.append(.init(scope: .account, remaining: total - spent, used: spent, total: total, unit: dollars))
        }
        if let limit = number(info["limit"]), let left = number(info["limit_remaining"]) {
            result.balances.append(.init(scope: .key, remaining: left, used: used, total: limit, unit: dollars))
        }
        if result.balances.isEmpty {
            // No key limit, and the account's credits need a management key.
            result.balances = [.init(scope: .key, used: used, unit: dollars, isUnlimited: false)]
        }
        return result
    }

    /// GLM Coding Plan GET /api/monitor/usage/quota/limit.
    static func zhipu(_ data: Data, now: Date) -> Result<QuotaSourceSnapshot, QuotaSourceError> {
        guard let root = object(data) else { return .failure(.unsupported) }
        guard root["success"] as? Bool == true, let quota = root["data"] as? [String: Any],
              let limits = quota["limits"] as? [[String: Any]] else {
            if number(root["code"]) == 401 || number(root["code"]) == 1001 { return .failure(.unauthorized) }
            let message = (root["msg"] as? String ?? "").lowercased()
            return .failure(message.contains("coding plan") ? .noPlan : .unsupported)
        }
        let minutesPerUnit: [Int: Double] = [1: 1440, 3: 60, 5: 1, 6: 10_080]
        // TIME_LIMIT is the separate allowance for the MCP tools: left out.
        let windows: [QuotaSourceWindow] = limits.compactMap { limit in
            guard ["TOKENS_LIMIT", "CREDIT_LIMIT"].contains(limit["type"] as? String ?? ""),
                  let unit = number(limit["unit"]), let count = number(limit["number"]), count > 0, count <= 1000,
                  let perUnit = minutesPerUnit[Int(unit)], let used = number(limit["percentage"]) else { return nil }
            let reset = number(limit["nextResetTime"]).map { Date(timeIntervalSince1970: $0 / 1000) }
            return .init(minutes: Int(count * perUnit), usedPercentage: percentage(used), resetsAt: reset)
        }
        guard !windows.isEmpty else { return .failure(.noPlan) }
        let plan = ["planName", "plan", "packageName", "level"].lazy.compactMap { text(quota[$0]) }.first
        return .success(.init(windows: windows.sorted { $0.minutes < $1.minutes }, plan: plan, fetchedAt: now))
    }
}

// MARK: - Amounts as text

enum QuotaAmountText {
    /// "$12.34", "¥1,204", "1.2M" for tokens.
    static func full(_ value: Double, unit: QuotaUnit) -> String {
        let sign = value < 0 ? "-" : ""
        let amount = abs(value)
        if unit == .tokens || unit == .credits { return sign + compact(amount) }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US")
        let digits = amount < 1000 ? 2 : 0
        formatter.minimumFractionDigits = digits
        formatter.maximumFractionDigits = digits
        return sign + unit.symbol + (formatter.string(from: NSNumber(value: amount)) ?? String(format: "%.2f", amount))
    }

    /// At most four characters and a minus sign, for the closed notch: "3.2", "36", "1.2K".
    static func short(_ value: Double) -> String {
        let sign = value < 0 ? "-" : ""
        let amount = abs(value)
        // Rounded down: never show more than there is.
        if amount < 10 { return sign + trimmed((amount * 10).rounded(.down) / 10) }
        if amount < 1000 { return sign + String(Int(amount)) }
        return sign + compact(amount)
    }

    private static func compact(_ amount: Double) -> String {
        guard amount >= 1000 else { return String(Int(amount)) }
        let (size, suffix) = amount >= 1e9 ? (1e9, "B") : amount >= 1e6 ? (1e6, "M") : (1e3, "K")
        let scaled = amount / size
        return (scaled < 10 ? trimmed((scaled * 10).rounded(.down) / 10) : String(Int(scaled))) + suffix
    }

    private static func trimmed(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }
}
