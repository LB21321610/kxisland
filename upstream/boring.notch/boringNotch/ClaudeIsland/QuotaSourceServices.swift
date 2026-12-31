//
//  QuotaSourceServices.swift
//  boringNotch
//
//  kxisland: reads what each AI service answers (no app code, tested by
//  tools/dev/quota-tests). A parser returns nil when the answer is not the one
//  it knows; it never turns a missing number into 0.
//
//  From the services' own documentation: MiMo, MiniMax, StepFun, OpenCode Go,
//  xAI, Anthropic, Novita, PPIO, AI/ML API. The others follow CodexBar (MIT, see
//  CREDITS.md); no code is copied.
//

import CryptoKit
import Foundation

extension QuotaSourceParser {
    static let fiveHours = 300
    static let week = 10_080
    static let month = 43_200

    // MARK: Helpers

    private static let dollars = QuotaUnit.currency("USD")

    /// A date as ISO 8601 text, or as seconds or milliseconds since 1970.
    static func moment(_ value: Any?) -> Date? {
        if let date = date(value) { return date }
        guard let number = number(value), number > 0 else { return nil }
        return Date(timeIntervalSince1970: number > 100_000_000_000 ? number / 1000 : number)
    }

    private static func account(_ left: Double, used: Double? = nil, unit: QuotaUnit = dollars) -> QuotaBalance {
        .init(scope: .account, remaining: left, used: used, unit: unit)
    }

    /// "8%" or 8.
    private static func percent(_ value: Any?) -> Double? {
        if let text = value as? String, text.hasSuffix("%") { return number(String(text.dropLast())) }
        return number(value)
    }

    private static func minutes(from start: Date?, to end: Date?) -> Int? {
        guard let start, let end, end > start else { return nil }
        return max(1, Int((end.timeIntervalSince(start) / 60).rounded()))
    }

    // MARK: Xiaomi MiMo

    /// GET /v1/platform/token_plan with a Token Plan key.
    static func miMoPlan(_ data: Data, now: Date) -> QuotaSourceSnapshot? {
        guard let root = object(data), root["object"] as? String == "token_plan",
              let quota = root["quota"] as? [String: Any],
              let total = number(quota["total_credits"]), total > 0,
              let left = number(quota["remaining_credits"]) else { return nil }
        // "2026-09-21 23:59:59", in UTC on every regional address.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let period = root["period"] as? [String: Any]
        func time(_ key: String) -> Date? { (period?[key] as? String).flatMap(formatter.date) }
        let end = time("end_at")
        let window = QuotaSourceWindow(minutes: minutes(from: time("start_at"), to: end) ?? month,
                                       usedPercentage: percentage((total - left) / total * 100), resetsAt: end,
                                       isPeriod: true, credits: .init(remaining: left, total: total))
        return .init(windows: [window], plan: text(root["plan_code"]), fetchedAt: now)
    }

    /// GET /v1/platform/balance with a normal key.
    static func miMoBalance(_ data: Data, now: Date) -> QuotaSourceSnapshot? {
        guard let root = object(data), root["object"] as? String == "balance",
              let infos = root["balance_infos"] as? [[String: Any]] else { return nil }
        let balances: [QuotaBalance] = infos.compactMap { info in
            guard let available = number(info["total_available"]), let currency = text(info["currency"]) else { return nil }
            // A frozen amount is part of the total but cannot be spent.
            return account(available - (number(info["frozen_balance"]) ?? 0), unit: .currency(currency.uppercased()))
        }
        return balances.isEmpty ? nil : .init(balances: balances, fetchedAt: now)
    }

    // MARK: Grok and xAI

    /// The token `grok login` keeps in ~/.grok/auth.json: one entry per login
    /// address; the subscription's comes first. Of several of a kind the one that
    /// lasts longest is used (JSON objects have no order). Grok Build 2's
    /// `cursor::session` is not a billing token: the proxy refuses it.
    static func grokLogin(_ data: Data, now: Date) -> Result<String, QuotaSourceError> {
        let logins = (object(data) ?? [:]).compactMap { scope, value -> (scope: String, key: String, expiry: Date?)? in
            guard let entry = value as? [String: Any], let key = entry["key"] as? String, !key.isEmpty,
                  scope.hasPrefix("https://auth.x.ai::") || scope.contains("/sign-in") else { return nil }
            return (scope, key, moment(entry["expires_at"]))
        }
        guard !logins.isEmpty else { return .failure(.needsLogin("grok login")) }
        func rank(_ login: (scope: String, key: String, expiry: Date?)) -> (Int, Date, String) {
            (login.scope.hasPrefix("https://auth.x.ai::") ? 1 : 0, login.expiry ?? .distantPast, login.scope)
        }
        let valid = logins.filter { $0.expiry.map { $0 > now } ?? true }
        guard let login = valid.max(by: { rank($0) < rank($1) }) else { return .failure(.needsLogin("grok")) }
        return .success(login.key)
    }

    /// `grok usage --json`: the plan's included pool, for a Grok Build 2 login
    /// the billing proxy will not take. `payAsYouGo` is left out: it is not the
    /// extra-usage meter.
    static func grokUsage(_ data: Data, now: Date) -> QuotaSourceSnapshot? {
        guard let root = object(data), text(root["status"]) == "ok",
              let used = number(root["usedPercent"]) else { return nil }
        let period = (text(root["period"]) ?? "weekly").lowercased()
        let length = period.contains("month") ? month : week
        return .init(windows: [.init(minutes: length, usedPercentage: percentage(used), resetsAt: date(root["resetsAt"]),
                                     isPeriod: length != week)],
                     plan: text(root["plan"]), fetchedAt: now)
    }

    /// Grok CLI's GET /v1/billing?format=credits.
    static func grokPlan(_ data: Data, now: Date) -> QuotaSourceSnapshot? {
        guard let root = object(data), let config = root["config"] as? [String: Any] else { return nil }
        let period = config["currentPeriod"] as? [String: Any]
        let ownEnd = date(period?["end"])
        let end = ownEnd ?? date(config["billingPeriodEnd"])
        let start = ownEnd == nil ? date(config["billingPeriodStart"]) : date(period?["start"])

        var result = QuotaSourceSnapshot(plan: text(config["subscriptionTier"]) ?? text(root["subscriptionTier"]), fetchedAt: now)
        // At the start of a week the percentage can be missing: that is not 0%,
        // and what was paid on demand (onDemandUsed) is not the plan's.
        if let used = number(config["creditUsagePercent"]) {
            let length = minutes(from: start, to: end) ?? week
            result.windows = [.init(minutes: length, usedPercentage: percentage(used), resetsAt: end, isPeriod: length != week)]
        }
        if let cents = number((config["prepaidBalance"] as? [String: Any])?["val"]), cents > 0 { result.balances = [account(cents / 100)] }
        return result.isEmpty ? nil : result
    }

    /// Management API GET …/prepaid/balance: a ledger in US cents where money
    /// paid in is negative. It is only settled when a month closes, so what the
    /// running month used (…/postpaid/invoice/preview) is taken off. Once the
    /// prepaid money is gone, usage goes on the month's invoice up to the team's
    /// spending limit: then the invoice is shown, not a debt.
    static func xAI(balance: Data, preview: Data?, now: Date) -> QuotaSourceSnapshot? {
        guard let total = object(balance)?["total"] as? [String: Any], let cents = number(total["val"]) else { return nil }
        var left = -cents / 100
        var used: Double?
        if let answer = preview.flatMap(object), let invoice = answer["coreInvoice"] as? [String: Any], let due = number(invoice["amountAfterVat"]) {
            let prepaid = (invoice["prepaidCreditsUsed"] as? [String: Any]).map { number($0["val"]) } ?? 0
            if let prepaid {
                let spent = (due - prepaid) / 100
                left -= spent
                used = spent
                // A limit of 0 means prepaid money only: then nothing is left.
                let limit = number(answer["effectiveSpendingLimit"])
                if left <= 0, limit.map({ $0 > 0 }) ?? (due > 0) {
                    let invoiced = QuotaBalance(scope: .account, remaining: limit.map { ($0 - due) / 100 }, used: due / 100,
                                                total: limit.map { $0 / 100 }, unit: dollars, isMonthSpend: true)
                    return .init(balances: [invoiced], fetchedAt: now)
                }
            }
        }
        return .init(balances: [account(left == 0 ? 0 : left, used: used)], fetchedAt: now)
    }

    // MARK: Gemini

    /// `agy usage --json` (Antigravity CLI 1.5.22 and later): a five-hour and a
    /// weekly window for each group of models.
    static func antigravity(_ data: Data, now: Date) -> QuotaSourceSnapshot? {
        guard let root = object(data) else { return nil }
        let groups: [[String: Any]]?
        if let command = root["command"] as? [String: Any] {
            guard root["status"] as? String == "SUCCESS", command["name"] as? String == "usage" else { return nil }
            groups = (command["data"] as? [String: Any])?["groups"] as? [[String: Any]]
        } else {
            groups = root["groups"] as? [[String: Any]]
        }
        var windows: [QuotaSourceWindow] = []
        for group in groups ?? [] {
            let name = text(group["name"]) ?? text(group["display_name"]) ?? text(group["displayName"])
            var pool: [QuotaSourceWindow] = []
            for bucket in group["buckets"] as? [[String: Any]] ?? [] {
                guard bucket["disabled"] as? Bool != true,
                      let left = number(bucket["remaining_fraction"]) ?? number(bucket["remainingFraction"]) else { continue }
                let id = ((bucket["window"] as? String) ?? "") + " " + ((bucket["id"] as? String) ?? (bucket["bucket_id"] as? String) ?? "")
                let length: Int
                if id.localizedCaseInsensitiveContains("week") { length = week } else if id.localizedCaseInsensitiveContains("5h") { length = fiveHours } else { continue }
                // A time in 1970 means that nothing is scheduled.
                let reset = date(bucket["reset_time"] ?? bucket["resetTime"]).flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
                pool.append(.init(minutes: length, usedPercentage: percentage((1 - left) * 100), resetsAt: reset, pool: poolName(name)))
            }
            windows += pool.sorted { $0.minutes < $1.minutes }
        }
        // Gemini first: the closed notch shows the first group.
        let gemini = windows.filter { $0.pool == "Gemini" }
        windows = gemini + windows.filter { $0.pool != "Gemini" }
        return windows.isEmpty ? nil : .init(windows: windows, fetchedAt: now)
    }

    /// "Gemini Models" → "Gemini", "Claude and GPT models" → "Claude/GPT".
    private static func poolName(_ name: String?) -> String? {
        guard var name else { return nil }
        for suffix in [" Models", " models"] where name.hasSuffix(suffix) { name.removeLast(suffix.count) }
        return name.replacingOccurrences(of: " and ", with: "/")
    }

    /// Gemini CLI's login file. The access token lasts an hour and only Gemini
    /// CLI renews it: the file is read, never written.
    static func geminiLogin(_ data: Data, now: Date) -> Result<String, QuotaSourceError> {
        guard let login = object(data), let token = login["access_token"] as? String, !token.isEmpty,
              let expiry = moment(login["expiry_date"]), expiry > now else { return .failure(.needsLogin("gemini")) }
        return .success(token)
    }

    /// The DeepSeek API key in DeepSeek Harness's ~/.dsh/.credentials.yaml: one
    /// line of its flat `refs` section. The file also holds other services' keys
    /// and the account sign-in, which are left alone.
    static func harnessKey(_ data: Data) -> String? {
        var isInRefs = false
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            guard let first = line.first, first != "#" else { continue }
            // A comment starts after a space.
            let words = line.split(whereSeparator: \.isWhitespace).prefix { !$0.hasPrefix("#") }
            if !first.isWhitespace {
                isInRefs = words == ["refs:"]
            } else if isInRefs, words.count == 2, words[0] == "DEEPSEEK_API_KEY:" {
                var key = words[1]
                if let quote = key.first, quote == "\"" || quote == "'", key.count > 1, key.last == quote { key = key.dropFirst().dropLast() }
                let isKey = !key.isEmpty && key.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
                return isKey ? String(key) : nil
            }
        }
        return nil
    }

    /// Enough to notice another key, and nothing the key can be read from.
    static func keyMark(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    /// Code Assist v1internal:loadCodeAssist: the project the quota belongs to.
    static func geminiProject(_ data: Data) -> (id: String?, plan: String?) {
        let root = object(data)
        let project = root?["cloudaicompanionProject"]
        let tier = (root?["paidTier"] ?? root?["currentTier"]) as? [String: Any]
        return (text(project) ?? text((project as? [String: Any])?["id"]), text(tier?["name"]))
    }

    /// v1internal:retrieveUserQuota: a day's requests, one bucket per model.
    /// Models of a family share their limit, so the fullest one stands for it.
    static func geminiQuota(_ data: Data, plan: String?, now: Date) -> QuotaSourceSnapshot? {
        guard let buckets = object(data)?["buckets"] as? [[String: Any]] else { return nil }
        var families: [String: QuotaSourceWindow] = [:]
        for bucket in buckets {
            guard let model = (bucket["modelId"] as? String)?.lowercased(), let left = number(bucket["remainingFraction"]) else { continue }
            let family = model.contains("flash-lite") ? "Flash Lite" : model.contains("flash") ? "Flash" : model.contains("pro") ? "Pro" : nil
            guard let family else { continue }
            let used = percentage((1 - left) * 100)
            if let known = families[family], known.usedPercentage >= used { continue }
            families[family] = .init(minutes: 1440, usedPercentage: used, resetsAt: date(bucket["resetTime"]), pool: family)
        }
        let windows = ["Pro", "Flash", "Flash Lite"].compactMap { families[$0] }
        return windows.isEmpty ? nil : .init(windows: windows, plan: plan, fetchedAt: now)
    }

    /// GET /v1beta/models. Google has no way to ask for an API key's balance
    /// (AI Studio shows it): this only tells that the key works.
    static func geminiKey(_ data: Data, now: Date) -> QuotaSourceSnapshot? {
        guard object(data)?["models"] is [Any] else { return nil }
        return .init(isKeyOnly: true, fetchedAt: now)
    }

    // MARK: Plans

    /// Kimi Code GET /coding/v1/usages.
    static func kimiCode(_ data: Data, now: Date) -> QuotaSourceSnapshot? {
        guard let root = object(data) else { return nil }
        let level = ((root["user"] as? [String: Any])?["membership"] as? [String: Any])?["level"] as? String
        let plans = ["LEVEL_FREE": "Adagio", "LEVEL_TRIAL": "Andante", "LEVEL_BASIC": "Moderato",
                     "LEVEL_INTERMEDIATE": "Allegretto", "LEVEL_ADVANCED": "Allegro"]
        var result = QuotaSourceSnapshot(plan: level.flatMap { plans[$0] }, fetchedAt: now)

        if let pools = root["usages"] as? [String: Any] {
            for (key, length) in [("limit_5h", fiveHours), ("limit_7d", week), ("limit_month_total", month)] {
                guard let pool = pools[key] as? [String: Any], let used = number(pool["used_ratio"]) else { continue }
                result.windows.append(.init(minutes: length, usedPercentage: percentage(used * 100), resetsAt: date(pool["reset_time"]), isPeriod: length == month))
            }
            if !result.windows.isEmpty { return result }
        }
        let spans: [String: Double] = ["TIME_UNIT_MINUTE": 1, "TIME_UNIT_HOUR": 60, "TIME_UNIT_DAY": 1440]
        func window(_ detail: [String: Any]?, _ length: Int) -> QuotaSourceWindow? {
            guard let detail, let limit = number(detail["limit"]), limit > 0,
                  let used = number(detail["used"]) ?? number(detail["remaining"]).map({ (left: Double) -> Double in limit - left }) else { return nil }
            let reset = ["resetTime", "resetAt", "reset_time", "reset_at"].lazy.compactMap { date(detail[$0]) }.first
            return .init(minutes: length, usedPercentage: percentage(used / limit * 100), resetsAt: reset)
        }
        // One window of each length, the fuller one: alerts tell them apart by it.
        func add(_ window: QuotaSourceWindow) {
            guard let index = result.windows.firstIndex(where: { $0.minutes == window.minutes }) else { return result.windows.append(window) }
            if window.usedPercentage > result.windows[index].usedPercentage { result.windows[index] = window }
        }
        for limit in root["limits"] as? [[String: Any]] ?? [] {
            guard let span = limit["window"] as? [String: Any], let count = number(span["duration"]), count > 0, count < 100_000,
                  let unit = spans[span["timeUnit"] as? String ?? ""] else { continue }
            if let window = window(limit["detail"] as? [String: Any], Int(count * unit)) { add(window) }
        }
        if let window = window(root["usage"] as? [String: Any], week) { add(window) }
        result.windows.sort { $0.minutes < $1.minutes }
        return result.isEmpty ? nil : result
    }

    /// MiniMax GET /backend/account/token_plan/remains_percent. A total above
    /// 100% is a raised limit; status 3 is a window without a limit.
    static func miniMax(_ data: Data, now: Date) -> Result<QuotaSourceSnapshot, QuotaSourceError> {
        guard let root = object(data) else { return .failure(.unsupported) }
        if let code = number((root["base_resp"] as? [String: Any])?["status_code"]), code != 0 {
            return .failure([1003, 1004, 1016].contains(code) ? .unauthorized : code == 1002 ? .rateLimited(retryAfter: nil) : .unsupported)
        }
        let all = root["model_remains"] as? [[String: Any]] ?? []
        guard let quota = all.first(where: { $0["model_name"] as? String == "general" }) ?? all.first else { return .failure(.noPlan) }
        var windows: [QuotaSourceWindow] = []
        var isUnlimited = false
        for (name, length, end) in [("interval", fiveHours, "end_time"), ("weekly", week, "weekly_end_time")] {
            if number(quota["current_\(name)_status"]) == 3 { isUnlimited = true; continue }
            guard let used = percent(quota["current_\(name)_used_percent"]) else { continue }
            let total = percent(quota["current_\(name)_total_percent"]) ?? 100
            guard total > 0 else { continue }
            windows.append(.init(minutes: length, usedPercentage: percentage(used / total * 100), resetsAt: moment(quota[end])))
        }
        if windows.isEmpty {
            guard isUnlimited else { return .failure(.unsupported) }
            return .success(.init(balances: [.init(scope: .key, unit: .unknown, isUnlimited: true)], fetchedAt: now))
        }
        return .success(.init(windows: windows, fetchedAt: now))
    }

    /// StepFun Step Plan GET /step_plan/v1/usage. The buckets (the plan's own and
    /// bought ones) are spent together, so they are one window; it changes when
    /// the first of them ends.
    static func stepPlan(_ data: Data, now: Date) -> Result<QuotaSourceSnapshot, QuotaSourceError> {
        guard let root = object(data), let quota = root["quota"] as? [String: Any] else { return .failure(.unsupported) }
        let buckets = (quota["credit_buckets"] as? [[String: Any]] ?? []).compactMap { bucket -> (left: Double, total: Double, end: Date?)? in
            guard let total = number(bucket["total"]), total > 0, let left = number(bucket["remaining"]) else { return nil }
            return (left, total, moment(bucket["resets_at_ms"]) ?? moment(bucket["expires_at_ms"]))
        }
        guard !buckets.isEmpty else { return .failure(.noPlan) }
        let left = buckets.reduce(0) { $0 + $1.left }, total = buckets.reduce(0) { $0 + $1.total }
        let ends = buckets.compactMap(\.end)
        let window = QuotaSourceWindow(minutes: month, usedPercentage: percentage((total - left) / total * 100),
                                       resetsAt: ends.filter { $0 > now }.min() ?? ends.max(),
                                       isPeriod: true, credits: .init(remaining: left, total: total))
        return .success(.init(windows: [window], plan: text((root["plan"] as? [String: Any])?["name"]), fetchedAt: now))
    }

    /// GitHub GET /copilot_internal/user.
    static func copilot(_ data: Data, now: Date) -> Result<QuotaSourceSnapshot, QuotaSourceError> {
        guard let root = object(data) else { return .failure(.unsupported) }
        let quotas = root["quota_snapshots"] as? [String: Any]
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = TimeZone(identifier: "UTC")
        day.dateFormat = "yyyy-MM-dd"
        let reset = date(root["quota_reset_date"]) ?? (root["quota_reset_date"] as? String).flatMap(day.date)
        var windows: [QuotaSourceWindow] = []
        var isUnlimited = false
        for (key, pool) in [("premium_interactions", "Premium"), ("chat", "Chat")] {
            guard let quota = quotas?[key] as? [String: Any] else { continue }
            if quota["unlimited"] as? Bool == true { isUnlimited = true; continue }
            let total = number(quota["entitlement"]), left = number(quota["remaining"])
            // Seats billed by tokens answer 0 of 0: that is no quota.
            if total == 0, left ?? 0 == 0 { continue }
            var remaining = number(quota["percent_remaining"])
            if remaining == nil, let total, total > 0, let left { remaining = left / total * 100 }
            guard let remaining else { continue }
            windows.append(.init(minutes: month, usedPercentage: percentage(100 - remaining), resetsAt: reset, pool: pool, isPeriod: true,
                                 credits: total.flatMap { total in left.map { .init(remaining: max(0, $0), total: total) } }))
        }
        let plan = text(root["copilot_plan"])?.capitalized
        if windows.isEmpty {
            guard isUnlimited else { return .failure(quotas == nil ? .noPlan : .unsupported) }
            return .success(.init(balances: [.init(scope: .account, unit: .unknown, isUnlimited: true)], plan: plan, fetchedAt: now))
        }
        return .success(.init(windows: windows, plan: plan, fetchedAt: now))
    }

    /// OpenCode Go GET /inference/go/v1/usage.
    static func openCodeGo(_ data: Data, now: Date) -> QuotaSourceSnapshot? {
        guard let usage = object(data)?["usage"] as? [String: Any] else { return nil }
        let windows: [QuotaSourceWindow] = [("rolling", fiveHours), ("weekly", week), ("monthly", month)].compactMap { key, length in
            guard let meter = usage[key] as? [String: Any], let used = number(meter["percent"]) else { return nil }
            return .init(minutes: length, usedPercentage: percentage(used), resetsAt: date(meter["resetsAt"]), isPeriod: length == month)
        }
        return windows.isEmpty ? nil : .init(windows: windows, fetchedAt: now)
    }

    /// Mistral GET /v1/billing/budget: what the plan includes for the API and for Vibe.
    static func mistral(_ data: Data, now: Date) -> Result<QuotaSourceSnapshot, QuotaSourceError> {
        guard let root = object(data) else { return .failure(.unsupported) }
        let windows: [QuotaSourceWindow] = [("api_budget", "API"), ("vibe_budget", "Vibe")].compactMap { key, pool in
            guard let budget = root[key] as? [String: Any], let used = number(budget["usage_percentage"]),
                  let total = number(budget["initial_budget"]), total > 0 else { return nil }
            return .init(minutes: month, usedPercentage: percentage(used), resetsAt: date(budget["reset_at"]), pool: pool, isPeriod: true)
        }
        return windows.isEmpty ? .failure(.noPlan) : .success(.init(windows: windows, fetchedAt: now))
    }

    /// Synthetic GET /v2/quotas. Newer plans have a weekly limit only. The limits
    /// refill a few percent at a time: nextTickAt and nextRegenAt are the next
    /// such step, not a reset, so there is no reset time.
    static func synthetic(_ data: Data, now: Date) -> QuotaSourceSnapshot? {
        guard let answer = object(data) else { return nil }
        let root = answer["data"] as? [String: Any] ?? answer
        /// `isPoints`: percentages of 0...100; the older fields use 0...1.
        func window(_ key: String, _ length: Int, isPoints: Bool = false) -> QuotaSourceWindow? {
            guard let quota = root[key] as? [String: Any] else { return nil }
            let left: Double
            if let total = number(quota["max"]) ?? number(quota["limit"]), total > 0, let remaining = number(quota["remaining"]) {
                left = remaining / total * 100
            } else if let share = number(quota["percentRemaining"]) {
                left = isPoints || share > 1 ? share : share * 100
            } else {
                return nil
            }
            return .init(minutes: length, usedPercentage: percentage(100 - left))
        }
        if let weekly = window("planWeeklyLimit", week, isPoints: true) { return .init(windows: [weekly], fetchedAt: now) }
        let windows = [window("rollingFiveHourLimit", fiveHours), window("weeklyTokenLimit", week)].compactMap { $0 }
        return windows.isEmpty ? nil : .init(windows: windows, fetchedAt: now)
    }

    /// ElevenLabs GET /v1/user/subscription.
    static func elevenLabs(_ data: Data, now: Date) -> QuotaSourceSnapshot? {
        guard let root = object(data), let used = number(root["character_count"]),
              let total = number(root["character_limit"]), total > 0 else { return nil }
        let window = QuotaSourceWindow(minutes: month, usedPercentage: percentage(used / total * 100),
                                       resetsAt: moment(root["next_character_count_reset_unix"]), isPeriod: true,
                                       credits: .init(remaining: max(0, total - used), total: total))
        return .init(windows: [window], plan: text(root["tier"])?.capitalized, fetchedAt: now)
    }

    // MARK: Balances

    /// StepFun GET /v1/accounts, in yuan.
    static func stepFun(_ data: Data, now: Date) -> QuotaSourceSnapshot? {
        guard let root = object(data), root["object"] as? String == "account", let left = number(root["balance"]) else { return nil }
        return .init(balances: [account(left, unit: .currency("CNY"))], fetchedAt: now)
    }

    /// Vercel AI Gateway GET /v1/credits, with the Token Pass if there is one.
    static func vercel(_ data: Data, now: Date) -> QuotaSourceSnapshot? {
        guard let root = object(data), let left = number(root["balance"]) else { return nil }
        var result = QuotaSourceSnapshot(balances: [account(left, used: number(root["total_used"]))], fetchedAt: now)
        guard let pass = root["token_pass"] as? [String: Any] else { return result }
        if let window = pass["window"] as? [String: Any], let total = number(window["limit"]), total > 0, let used = number(window["used"]) {
            result.windows.append(.init(minutes: fiveHours, usedPercentage: percentage(used / total * 100), resetsAt: date(window["resets_at"])))
        }
        if let total = number(pass["granted"]), total > 0, let remaining = number(pass["remaining"]) {
            result.windows.append(.init(minutes: month, usedPercentage: percentage((total - remaining) / total * 100),
                                        resetsAt: date(pass["resets_at"]), isPeriod: true))
        }
        return result
    }

    /// ZenMux Management API: GET …/subscription/detail and …/payg/balance.
    /// An account may have only one of them.
    static func zenMux(plan: Data?, balance: Data?, now: Date) -> QuotaSourceSnapshot? {
        func answer(_ data: Data?) -> [String: Any]? {
            guard let root = data.flatMap(object), root["success"] as? Bool == true else { return nil }
            return root["data"] as? [String: Any]
        }
        var result = QuotaSourceSnapshot(fetchedAt: now)
        if let detail = answer(plan) {
            result.plan = text((detail["plan"] as? [String: Any])?["tier"])?.capitalized
            for (key, length) in [("quota_5_hour", fiveHours), ("quota_7_day", week)] {
                guard let quota = detail[key] as? [String: Any], let used = number(quota["usage_percentage"]) else { continue }
                result.windows.append(.init(minutes: length, usedPercentage: percentage(used * 100), resetsAt: date(quota["resets_at"])))
            }
        }
        if let credits = answer(balance), let left = number(credits["total_credits"]) {
            result.balances = [account(left, unit: .currency((text(credits["currency"]) ?? "USD").uppercased()))]
        }
        return result.isEmpty ? nil : result
    }

    /// Novita (dollars) and PPIO (yuan) GET /openapi/v1/billing/balance/detail,
    /// in ten-thousandths.
    static func novita(_ data: Data, currency: String, now: Date) -> QuotaSourceSnapshot? {
        guard let left = number(object(data)?["availableBalance"]) else { return nil }
        return .init(balances: [account(left / 10_000, unit: .currency(currency))], fetchedAt: now)
    }

    /// DeepInfra GET /payment/checklist: money paid in is negative, and what
    /// was used since the last bill is not taken off yet.
    static func deepInfra(_ data: Data, now: Date) -> QuotaSourceSnapshot? {
        guard let root = object(data), let ledger = number(root["stripe_balance"]) else { return nil }
        let recent = max(0, number(root["recent"]) ?? 0)
        let left = -(ledger + recent)
        return .init(balances: [account(left == 0 ? 0 : left, used: recent)], fetchedAt: now)
    }

    /// Venice GET /api/v1/billing/balance, or …/api_keys/rate_limits for a key
    /// that may not read the billing. DIEM is a daily allowance of its own.
    static func venice(_ data: Data, now: Date) -> QuotaSourceSnapshot? {
        guard let root = object(data) else { return nil }
        let holder = root["data"] as? [String: Any] ?? root
        guard let amounts = holder["balances"] as? [String: Any] else { return nil }
        var balances: [QuotaBalance] = []
        for (key, code) in [("diem", "DIEM"), ("usd", "USD")] {
            guard let left = number(amounts[key] ?? amounts[code]) else { continue }
            var balance = account(left, unit: .currency(code))
            if code == "DIEM", let total = number(holder["diemEpochAllocation"]), total > 0 { balance.total = total }
            balances.append(balance)
        }
        guard !balances.isEmpty else { return nil }
        return .init(balances: balances.filter { $0.remaining != 0 } + balances.filter { $0.remaining == 0 }, fetchedAt: now)
    }

    /// Poe GET /usage/current_balance, in points.
    static func poe(_ data: Data, now: Date) -> QuotaSourceSnapshot? {
        guard let left = number(object(data)?["current_point_balance"]) else { return nil }
        return .init(balances: [account(left, unit: .credits)], fetchedAt: now)
    }

    /// AI/ML API GET /v2/billing.
    static func aimlAPI(_ data: Data, now: Date) -> QuotaSourceSnapshot? {
        guard let root = object(data), let left = number(root["current_balance"]) else { return nil }
        return .init(balances: [account(left, unit: .currency((text(root["currency"]) ?? "USD").uppercased()))], fetchedAt: now)
    }

    // MARK: Spending

    /// The first moment of the month `now` is in, UTC: bills are counted in it.
    static func monthStart(_ now: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
    }

    /// One page of OpenAI's GET /v1/organization/costs (dollars) or Anthropic's
    /// GET /v1/organizations/cost_report (cents, as text). Nil: not a cost report.
    static func costPage(_ data: Data, inCents: Bool) -> (spent: Double, next: String?)? {
        guard let root = object(data), let days = root["data"] as? [[String: Any]] else { return nil }
        var spent = 0.0
        for day in days {
            for item in day["results"] as? [[String: Any]] ?? [] {
                // An amount that cannot be read makes the sum wrong.
                guard let amount = number((item["amount"] as? [String: Any])?["value"] ?? item["amount"]) else { return nil }
                spent += inCents ? amount / 100 : amount
            }
        }
        return (spent, root["has_more"] as? Bool == true ? text(root["next_page"], limit: 2000) : nil)
    }

    static func monthSpend(_ spent: Double, now: Date) -> QuotaSourceSnapshot {
        .init(balances: [.init(scope: .account, used: spent, unit: dollars, isMonthSpend: true)], fetchedAt: now)
    }

    // MARK: The user's own address

    /// LiteLLM GET /key/info, and /user/info when the key has no budget of its own.
    static func liteLLM(key: Data, user: Data?, now: Date) -> QuotaSourceSnapshot? {
        guard let info = object(key)?["info"] as? [String: Any] else { return nil }
        func balance(_ info: [String: Any], _ scope: QuotaBalance.Scope) -> QuotaBalance? {
            guard let used = number(info["spend"]), let total = number(info["max_budget"]), total > 0 else { return nil }
            return .init(scope: scope, remaining: total - used, used: used, total: total, unit: dollars)
        }
        var balances = [balance(info, .key)].compactMap { $0 }
        if let user, let account = object(user)?["user_info"] as? [String: Any], let left = balance(account, .account) { balances.append(left) }
        if balances.isEmpty {
            guard let used = number(info["spend"]) else { return nil }
            balances = [.init(scope: .key, used: used, unit: dollars)]
        }
        return .init(balances: balances, fetchedAt: now)
    }

    /// The value at "data.balances.0.amount"; nil when a step is missing.
    static func value(at path: String, in data: Data) -> Any? {
        guard var value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        for step in path.split(separator: ".") {
            if let object = value as? [String: Any], let next = object[String(step)] {
                value = next
            } else if let list = value as? [Any], let index = Int(step), list.indices.contains(index) {
                value = list[index]
            } else {
                return nil
            }
        }
        return value
    }

    /// Any JSON answer, read with the fields the user named.
    static func custom(_ data: Data, options: QuotaSourceOptions, now: Date) -> Result<QuotaSourceSnapshot, QuotaSourceError> {
        guard (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) != nil else { return .failure(.unsupported) }
        let divisor = options.divisor.flatMap { $0 > 0 ? $0 : nil } ?? 1
        func amount(_ path: String?) -> Double?? {
            guard let path, !path.isEmpty else { return .some(nil) }
            // Named but not there: the setting is wrong, do not guess.
            guard let number = number(value(at: path, in: data)) else { return nil }
            return number / divisor
        }
        guard let left = amount(options.remainingPath), let used = amount(options.usedPath), let total = amount(options.totalPath) else {
            return .failure(.noField)
        }
        guard let remaining = left ?? total.flatMap({ total in used.map { total - $0 } }) else { return .failure(.noField) }
        let unit = options.currency.map { QuotaUnit.currency($0.uppercased()) } ?? .unknown
        return .success(.init(balances: [.init(scope: .unknown, remaining: remaining, used: used, total: total, unit: unit)], fetchedAt: now))
    }
}
