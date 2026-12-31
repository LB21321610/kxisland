// Tests of the quota sources (see run.sh). The answers are written after the
// back ends' source code and the services' documentation; none is a recording
// of a real account.

import Foundation

var passed = 0
var failed: [String] = []
func check(_ name: String, _ condition: Bool, _ got: @autoclosure () -> Any = "") {
    if condition { passed += 1 } else { failed.append(name); print("FAIL \(name) \(got())") }
}
func equal<T: Equatable>(_ name: String, _ a: T, _ b: T) { check(name, a == b, "got \(a), wanted \(b)") }
func json(_ text: String) -> Data { Data(text.utf8) }
func close(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 0.0001 } ?? false }

typealias P = QuotaSourceParser
let now = Date(timeIntervalSince1970: 1_800_000_000)
let usd = QuotaUnit.currency("USD"), cny = QuotaUnit.currency("CNY")

// MARK: Addresses

func address(_ text: String) -> String? { QuotaSourceAddress.normalize(text)?.absoluteString }
equal("adds https", address("api.example.com"), "https://api.example.com")
equal("takes /v1 off", address(" https://API.example.com/v1/ "), "https://api.example.com")
equal("takes the chat path off", address("https://a.com/v1/chat/completions"), "https://a.com")
equal("keeps another path", address("https://a.com/relay/v1"), "https://a.com/relay")
equal("keeps the port", address("https://a.com:8443"), "https://a.com:8443")
equal("no plain http", address("http://a.com"), nil)
equal("http on this Mac", address("http://127.0.0.1:3000/v1"), "http://127.0.0.1:3000")
equal("http, looks like this Mac", address("http://localhost.evil.com"), nil)
equal("no user name", address("https://me:pw@a.com"), nil)
equal("no query", address("https://a.com?x=1"), nil)
equal("no other scheme", address("file:///etc/passwd"), nil)
equal("empty", address("  "), nil)
equal("two words", address("a b"), nil)
let site = URL(string: "https://a.com/x")!
check("default port is the same origin", QuotaSourceAddress.sameOrigin(site, URL(string: "https://A.com:443/y")!))
check("http is another origin", !QuotaSourceAddress.sameOrigin(site, URL(string: "http://a.com/x")!))
check("a subdomain is another origin", !QuotaSourceAddress.sameOrigin(site, URL(string: "https://b.a.com/x")!))

// MARK: Which of Claude's sources is shown

mergeTests()

// MARK: Claude Code's /usage panel

/// The reset times read from the panel at `time` (UTC, 2027-01-15).
func panel(_ session: String, at time: String) -> ClaudeUsageScreenReading? {
    ClaudeUsageScreenParser.parse(lines: ["Current session", "92% used", "Resets \(session) (UTC)",
                                          "Current week (all models)", "35% used", "Resets Jan 20 at 7am (UTC)"], now: utc("2027-01-15T\(time)Z"))
}
func utc(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
equal("session resets later today", panel("1:50am", at: "01:49:00")?.session?.resetsAt, utc("2027-01-15T01:50:00Z"))
equal("session resets after midnight", panel("1:50am", at: "22:00:00")?.session?.resetsAt, utc("2027-01-16T01:50:00Z"))
equal("old session just after its reset", panel("1:50am", at: "01:50:03")?.session?.resetsAt, utc("2027-01-15T01:50:00Z"))
equal("old session, reset before midnight", panel("11:59pm", at: "00:00:02")?.session?.resetsAt, utc("2027-01-14T23:59:00Z"))
equal("week keeps its date", panel("1:50am", at: "01:50:03")?.week?.resetsAt, utc("2027-01-20T07:00:00Z"))
// A reset in another year names it (seen in Claude Code 2.1.356 on 2026-12-31).
func reset(_ text: String, at time: String = "2026-12-31T17:27:00Z") -> Date? { ClaudeUsageScreenParser.resetDate(text, now: utc(time)) }
equal("reset next year", reset("Resets Jan 6, 2027 at 7am (America/Toronto) · day 2 of 7"), utc("2027-01-06T12:00:00Z"))
equal("reset next year, with minutes", reset("Resets Jan 6, 2027 at 7:30am (UTC)"), utc("2027-01-06T07:30:00Z"))
equal("reset next year, with a comma", reset("Resets Jan 6, 2027, 7am (UTC)"), utc("2027-01-06T07:00:00Z"))
equal("reset next year, comma and minutes", reset("Resets Jan 6, 2027, 7:30am (UTC)"), utc("2027-01-06T07:30:00Z"))
equal("last year's reset, just passed", reset("Resets Dec 31, 2026 at 11pm (UTC)", at: "2027-01-01T00:00:05Z"), utc("2026-12-31T23:00:00Z"))
equal("no year named", reset("Resets Dec 31 at 11pm (UTC)"), utc("2026-12-31T23:00:00Z"))
/// The panel with a line below its windows, where Claude Code 2.1.303 to 2.1.356 says how the refresh went.
func panelLines(_ note: String) -> [String] {
    ["Current session", "92% used", "Resets 1:50am (UTC)", "Current week (all models)", "35% used", "Resets Jan 20 at 7am (UTC)", "", "  " + note]
}
for note in ["Showing last-known usage as of 3:14pm (rate limited until 3:20pm)", "Showing last-known usage (couldn't refresh)",
             "Couldn't refresh usage data", "Could not refresh usage data"] {
    check("old numbers: \(note)", ClaudeUsageScreenParser.couldNotRefresh(lines: panelLines(note)))
    check("not read: \(note)", ClaudeUsageScreenParser.parse(lines: panelLines(note), now: now) == nil)
}
// Only the split by model is missing; both windows come from the answer just received.
for note in ["Partial usage data (rate limited until 3:20pm)", "Per-model breakdown unavailable (rate limited until 3:20pm)"] {
    equal("read: \(note)", ClaudeUsageScreenParser.parse(lines: panelLines(note), now: now)?.week?.usedPercentage, 35)
}

// MARK: Claude Code's screen

/// As ClaudeTerminalScreen.compactText gives it.
func compact(_ text: String) -> String { text.lowercased().filter { !$0.isWhitespace } }
let inputBox = " ❯ Try \"how does <filepath> work?\" ⏵⏵ auto mode on (shift+tab to cycle) · ← for agents"
let expiring = compact("⚠ Your login expires in 2 days · run /login to renew" + inputBox + " • login expires in 2 days · /login")
equal("login ends soon: still logged in", ScreenText.classify(expiring), .ready)
equal("login ends today: still logged in", ScreenText.classify(compact("⚠ Your login expires today · run /login to renew" + inputBox)), .ready)
equal("not logged in", ScreenText.classify(compact("Not logged in · Run /login" + inputBox)), .needsLogin)
equal("login has expired", ScreenText.classify(compact("Your login has expired. Run /login." + inputBox)), .needsLogin)
equal("login expired", ScreenText.classify(compact("Login expired · run /login to renew" + inputBox)), .needsLogin)
equal("ends soon, but logged out", ScreenText.classify(expiring + compact("Not logged in · Run /login")), .needsLogin)
func loginNotice(_ text: String) -> ScreenText.LoginNotice { ScreenText.loginNotice(compact(text + inputBox), now: now) }
let midnight = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now))!
equal("login ends in 2 days", ScreenText.loginNotice(expiring, now: now), .ends(now.addingTimeInterval(2 * 86_400)))
equal("login ends in 5 hours", loginNotice("Your login expires in 5 hours · run /login to renew"), .ends(now.addingTimeInterval(5 * 3600)))
equal("login ends in less than an hour", loginNotice("Your login expires in less than an hour · run /login to renew"), .ends(now.addingTimeInterval(3600)))
equal("login ends today", loginNotice("Your login expires today · run /login to renew"), .ends(midnight))
equal("login ends tomorrow", loginNotice("Your login expires tomorrow · run /login to renew"), .ends(Calendar.current.date(byAdding: .day, value: 1, to: midnight)!))
equal("login ends, time not understood", loginNotice("Your login expires soon · run /login to renew"), .unreadable)
equal("no word of the login's end", loginNotice(""), .none)
equal("expired is not expires", loginNotice("Login expired · run /login to renew"), .none)

// MARK: Relay units

func units(_ fields: String) -> P.RelayUnits? { P.relayUnits(json("{\"data\":{\(fields)}}")) }
equal("dollars", units(#""quota_per_unit":500000,"quota_display_type":"USD""#), .init(rawPerUnit: 500_000, unit: usd))
equal("yuan", units(#""quota_per_unit":500000,"quota_display_type":"CNY","usd_exchange_rate":8"#), .init(rawPerUnit: 62_500, unit: cny))
equal("yuan without a rate: dollars", units(#""quota_per_unit":500000,"quota_display_type":"CNY""#), .init(rawPerUnit: 500_000, unit: usd))
equal("tokens", units(#""quota_per_unit":500000,"quota_display_type":"TOKENS""#), .init(rawPerUnit: 1, unit: .tokens))
equal("own currency", units(#""quota_per_unit":500000,"quota_display_type":"CUSTOM","custom_currency_symbol":"K","custom_currency_exchange_rate":2"#), .init(rawPerUnit: 250_000, unit: .symbol("K")))
equal("one-api in tokens", units(#""quota_per_unit":500000,"display_in_currency":false"#), .init(rawPerUnit: 1, unit: .tokens))
equal("no units", units(#""system_name":"x""#), nil)
equal("zero per unit", units(#""quota_per_unit":0"#), nil)

// MARK: new-api

let dollars = P.RelayUnits(rawPerUnit: 500_000, unit: usd)
func newAPI(_ fields: String) -> QuotaSourceSnapshot? {
    P.newAPI(token: json("{\"code\":true,\"data\":{\"object\":\"token_usage\",\(fields)}}"), units: dollars, now: now)
}
let limited = newAPI(#""total_granted":5000000,"total_used":1000000,"total_available":4000000,"unlimited_quota":false"#)!
equal("key limit", limited.mainBalance?.remaining, 8)
equal("key used", limited.mainBalance?.used, 2)
equal("key total", limited.mainBalance?.total, 10)
equal("scope", limited.mainBalance?.scope, .key)
let both = newAPI(#""total_granted":5000000,"total_used":0,"total_available":5000000,"unlimited_quota":false,"user_quota":{"total_available":1500000,"total_used":1}"#)!
equal("two balances", both.balances.count, 2)
equal("the smaller one is the main one", both.mainBalance?.remaining, 3)
equal("which is the account's", both.mainBalance?.scope, .account)
equal("same unit: one amount", both.mainBalances.count, 1)
equal("one unit: nothing to remember", both.fundedCurrencies, [])
let unlimitedUser = newAPI(#""total_used":10,"total_available":-10,"unlimited_quota":true,"user_quota":{"total_available":1500000,"total_used":0}"#)!
equal("unlimited key shows the account", unlimitedUser.mainBalance?.remaining, 3)
equal("and only that", unlimitedUser.balances.count, 1)
let unlimited = newAPI(#""total_used":500000,"total_available":-500000,"unlimited_quota":true"#)!
check("unlimited key", unlimited.mainBalance?.isUnlimited == true && unlimited.mainBalance?.remaining == nil)
equal("unlimited key, used", unlimited.mainBalance?.used, 1)
check("another site's answer", P.newAPI(token: json(#"{"error":{"message":"Invalid URL"}}"#), units: dollars, now: now) == nil)
check("a web page", P.newAPI(token: json("<html>"), units: dollars, now: now) == nil)

// MARK: one-api

func oneAPI(_ limit: String, _ used: String, _ units: P.RelayUnits? = dollars) -> QuotaSourceSnapshot? {
    P.oneAPI(subscription: json(#"{"hard_limit_usd":\#(limit)}"#), usage: json(#"{"total_usage":\#(used)}"#), units: units, now: now)
}
equal("limit minus cents", oneAPI("20", "750")?.mainBalance?.remaining, 12.5)
equal("scope is not known", oneAPI("20", "750")?.mainBalance?.scope, .unknown)
equal("overdrawn", oneAPI("1", "150")?.mainBalance?.remaining, -0.5)
check("100,000,000 is not a balance", oneAPI("100000000", "100")?.mainBalance?.isUnlimited == true)
check("nor a remaining amount", oneAPI("100000000", "100")?.mainBalance?.remaining == nil)
equal("no units: no currency", oneAPI("20", "0", nil)?.mainBalance?.unit, .unknown)
check("an error answered with 200", P.oneAPI(subscription: json(#"{"error":{"message":"x"}}"#), usage: json("{}"), units: nil, now: now) == nil)

// MARK: sub2api

let quotaLimited = P.sub2API(json(#"""
{"mode":"quota_limited","isValid":true,"quota":{"limit":50,"used":20,"remaining":30,"unit":"USD"},"remaining":30,
"rate_limits":[{"window":"5h","limit":10,"used":4,"remaining":6,"window_start":"2027-01-15T06:00:00Z","reset_at":"2027-01-15T11:00:00.123456789+08:00"},
{"window":"7d","limit":0,"used":4},{"window":"1d","limit":20,"used":30,"window_start":null}]}
"""#), now: now)!
equal("windows with a limit", quotaLimited.windows.map(\.minutes), [300, 1440])
equal("5 hours used", quotaLimited.windows[0].usedPercentage, 40)
check("nanoseconds in a date", quotaLimited.windows[0].resetsAt != nil)
equal("never above 100%", quotaLimited.windows[1].usedPercentage, 100)
equal("key quota", quotaLimited.mainBalance?.remaining, 30)
let subscription = P.sub2API(json(#"""
{"mode":"unrestricted","planName":"Claude Max","unit":"USD","remaining":5,"subscription":{"daily_usage_usd":5,"weekly_usage_usd":30,"monthly_usage_usd":30,
"daily_limit_usd":10,"weekly_limit_usd":null,"monthly_limit_usd":300}}
"""#), now: now)!
equal("subscription windows", subscription.windows.map(\.usedPercentage), [50, 10])
equal("plan", subscription.plan, "Claude Max")
check("no invented balance", subscription.balances.isEmpty)
let wallet = P.sub2API(json(#"{"mode":"unrestricted","planName":"钱包余额","remaining":-5.5,"unit":"USD","balance":-5.5}"#), now: now)!
equal("wallet, overdrawn", wallet.mainBalance?.remaining, -5.5)
equal("the wallet is not a plan", wallet.plan, nil)
let bare = P.sub2API(json(#"{"mode":"unrestricted","planName":"Pro","usage":{"total":{"actual_cost":1.5}}}"#), now: now)!
check("limits left out: only what was used", bare.mainBalance?.used == 1.5 && bare.mainBalance?.remaining == nil && bare.mainBalance?.isUnlimited == false)
check("another service's /v1/usage", P.sub2API(json(#"{"data":[]}"#), now: now) == nil)

// MARK: Official APIs

let deepSeek = P.deepSeek(json(#"""
{"is_available":true,"balance_infos":[{"currency":"USD","total_balance":"0.00"},{"currency":"CNY","total_balance":"110.00","granted_balance":"10.00","topped_up_balance":"100.00"}]}
"""#), now: now)!
equal("the currency with money", deepSeek.mainBalance?.unit, cny)
equal("text amounts", deepSeek.mainBalance?.remaining, 110)
equal("both currencies kept", deepSeek.balances.count, 2)
equal("both currencies shown", deepSeek.mainBalances.map(\.remaining), [110, 0])
equal("the empty one never held money", deepSeek.fundedCurrencies, ["CNY"])
equal("so it does not alert", deepSeek.watchedBalances(funded: ["CNY"]).map(\.unit), [cny])
equal("one that ran out does", deepSeek.watchedBalances(funded: ["USD", "CNY"]).map(\.unit), [cny, usd])
let twoCurrencies = P.deepSeek(json(#"""
{"is_available":true,"balance_infos":[{"currency":"USD","total_balance":"5.00"},{"currency":"CNY","total_balance":"3.27"}]}
"""#), now: now)!
equal("money in both: both shown, never compared", twoCurrencies.mainBalances.map(\.remaining), [5, 3.27])
equal("in their own units", twoCurrencies.mainBalances.map(\.unit), [usd, cny])
equal("the first is the main one", twoCurrencies.mainBalance?.unit, usd)
equal("both hold money", twoCurrencies.fundedCurrencies, ["USD", "CNY"])
equal("both alert", twoCurrencies.watchedBalances(funded: []).count, 2)
let noMoney = P.deepSeek(json(#"{"balance_infos":[{"currency":"USD","total_balance":"0.00"},{"currency":"CNY","total_balance":"0.00"}]}"#), now: now)!
equal("nothing in either: one alert", noMoney.watchedBalances(funded: []).map(\.unit), [usd])
equal("nothing left: the one that held money", noMoney.watchedBalances(funded: ["CNY"]).map(\.unit), [cny])
equal("money seen earlier still counts", deepSeek.fundedCurrencies(known: ["USD"], keyMark: nil), ["USD", "CNY"])
var otherKey = deepSeek
otherKey.keyMark = "b"
equal("not with another key", otherKey.fundedCurrencies(known: ["USD"], keyMark: "a"), ["CNY"])
equal("so the empty currency of another account does not alert", otherKey.watchedBalances(funded: otherKey.fundedCurrencies(known: ["USD"], keyMark: "a")).map(\.unit), [cny])
equal("with the same key it does", otherKey.watchedBalances(funded: otherKey.fundedCurrencies(known: ["USD"], keyMark: "b")).map(\.unit), [cny, usd])
equal("services with several currencies", QuotaSourceKind.allCases.filter { !$0.currencies.isEmpty }, [.deepSeek, .deepSeekHarness, .venice])
check("empty list", P.deepSeek(json(#"{"balance_infos":[]}"#), now: now) == nil)
equal("Kimi", P.moonshot(json(#"{"code":0,"data":{"available_balance":49.58,"voucher_balance":46.5,"cash_balance":3}}"#), currency: "CNY", now: now)?.mainBalance?.remaining, 49.58)
check("Kimi error", P.moonshot(json(#"{"error":{}}"#), currency: "CNY", now: now) == nil)
let router = P.openRouter(key: json(#"{"data":{"usage":3,"limit":10,"limit_remaining":7}}"#), credits: json(#"{"data":{"total_credits":25.5,"total_usage":20}}"#), now: now)!
equal("credits below the key limit", router.mainBalance?.remaining, 5.5)
equal("no credits: the key limit", P.openRouter(key: json(#"{"data":{"usage":3,"limit":10,"limit_remaining":7}}"#), credits: nil, now: now)?.mainBalance?.remaining, 7)
let onlyUsed = P.openRouter(key: json(#"{"data":{"usage":3,"limit":null,"limit_remaining":null}}"#), credits: nil, now: now)!
check("neither: only what was used", onlyUsed.mainBalance?.remaining == nil && onlyUsed.mainBalance?.used == 3 && onlyUsed.mainBalance?.isUnlimited == false)

func glm(_ text: String) -> Result<QuotaSourceSnapshot, QuotaSourceError> { P.zhipu(json(text), now: now) }
let plan = try! glm(#"""
{"code":200,"success":true,"data":{"level":"pro","limits":[{"type":"TIME_LIMIT","unit":5,"number":1,"usage":1000,"percentage":7},
{"type":"TOKENS_LIMIT","unit":6,"number":1,"percentage":44,"nextResetTime":1800300000000},{"type":"TOKENS_LIMIT","unit":3,"number":5,"percentage":12}]}}
"""#).get()
equal("GLM windows, shortest first", plan.windows.map(\.minutes), [300, 10_080])
equal("GLM used", plan.windows.map(\.usedPercentage), [12, 44])
equal("GLM reset", plan.windows[1].resetsAt, Date(timeIntervalSince1970: 1_800_300_000))
equal("GLM plan", plan.plan, "pro")
equal("GLM without a plan", glm(#"{"code":500,"success":false,"msg":"当前用户不存在coding plan"}"#), .failure(.noPlan))
equal("GLM wrong key, answered with 200", glm(#"{"code":401,"success":false,"msg":"x"}"#), .failure(.unauthorized))
equal("GLM something else", glm("[]"), .failure(.unsupported))

// MARK: The catalogue

for kind in QuotaSourceKind.allCases {
    check("\(kind.rawValue) has an address or asks for one", (kind.officialBase == nil) == (kind.group == .ownAddress))
    check("\(kind.rawValue) only over https", kind.officialBase?.scheme ?? "https" == "https")
}
// Stored in the settings: these must never change.
equal("stored names", ["relay", "deepSeek", "moonshotCN", "moonshotGlobal", "openRouter", "zhipuCN", "zaiGlobal"].compactMap(QuotaSourceKind.init).count, 7)
check("a login never goes to an address the user typed", QuotaSourceKind.allCases.allSatisfy { $0.usesKey || !$0.allowsOtherAddress })
equal("team ID", QuotaSourceOptions.normalizeTeam(" ab-12_C "), "ab-12_C")
check("nothing else in a team ID", ["", "a/b", "..", "a?b", "é"].allSatisfy { QuotaSourceOptions.normalizeTeam($0) == nil })

func join(_ base: String, _ path: String) -> String? { QuotaSourceAddress.join(URL(string: base)!, path)?.absoluteString }
equal("joins", join("https://a.com", "/api/v1/key"), "https://a.com/api/v1/key")
equal("does not repeat the start", join("https://a.com/api", "/api/v1/key"), "https://a.com/api/v1/key")
equal("nor two steps of it", join("https://a.com/x/api/v1/", "/api/v1/key"), "https://a.com/x/api/v1/key")
equal("a proxy's own path stays", join("https://a.com/proxy", "/v1/usage?a=b"), "https://a.com/proxy/v1/usage?a=b")
equal("a host is not a path", join("https://api", "/api/v1"), "https://api/api/v1")
func endpoint(_ text: String) -> String? { QuotaSourceAddress.endpoint(text)?.absoluteString }
equal("a custom address is kept", endpoint(" a.com/v1/me?x=1 "), "https://a.com/v1/me?x=1")
equal("custom: no plain http", endpoint("http://a.com/me"), nil)
equal("custom: no user name", endpoint("https://u:p@a.com/me"), nil)

// MARK: MiMo

let miMo = P.miMoPlan(json(#"{"object":"token_plan","plan_code":"pro","period":{"start_at":"2026-12-01 00:00:00","end_at":"2026-12-31 00:00:00"},"quota":{"total_credits":10000000,"used_credits":1500000,"remaining_credits":8500000}}"#), now: now)!
equal("MiMo plan used", miMo.windows.map(\.usedPercentage), [15])
equal("MiMo plan credits", miMo.windows[0].credits, .init(remaining: 8_500_000, total: 10_000_000))
equal("MiMo plan period", miMo.windows[0].minutes, 43_200)
equal("MiMo plan end, UTC", miMo.windows[0].resetsAt, ISO8601DateFormatter().date(from: "2026-12-31T00:00:00Z"))
equal("MiMo plan name", miMo.plan, "pro")
check("MiMo: another answer", P.miMoPlan(json(#"{"object":"balance"}"#), now: now) == nil && P.miMoPlan(json(#"{"object":"token_plan","quota":{}}"#), now: now) == nil)
let miMoMoney = P.miMoBalance(json(#"{"object":"balance","balance_infos":[{"currency":"CNY","frozen_balance":"0.50","total_available":"500.50"}]}"#), now: now)!
equal("MiMo balance without the frozen part", miMoMoney.mainBalance?.remaining, 500)
equal("MiMo in yuan", miMoMoney.mainBalance?.unit, cny)

// MARK: Grok and xAI

func grokLogin(_ text: String) -> Result<String, QuotaSourceError> { P.grokLogin(json(text), now: now) }
equal("Grok login: the subscription's first", grokLogin(#"{"https://accounts.x.ai/sign-in":{"key":"old"},"https://auth.x.ai::c":{"key":"new","expires_at":"2099-01-01T00:00:00Z"}}"#), .success("new"))
equal("Grok login ran out", grokLogin(#"{"https://auth.x.ai::c":{"key":"new","expires_at":"2020-01-01T00:00:00Z"}}"#), .failure(.needsLogin("grok")))
equal("no Grok login", grokLogin("{}"), .failure(.needsLogin("grok login")))
equal("Grok: a login that ran out does not hide a valid one", grokLogin(#"{"https://auth.x.ai::a":{"key":"old","expires_at":"2020-01-01T00:00:00Z"},"https://auth.x.ai::b":{"key":"valid","expires_at":"2098-01-01T00:00:00Z"}}"#), .success("valid"))
equal("Grok: of two valid logins the one that lasts longest", grokLogin(#"{"https://auth.x.ai::a":{"key":"longer","expires_at":"2099-01-01T00:00:00Z"},"https://auth.x.ai::b":{"key":"shorter","expires_at":"2098-01-01T00:00:00Z"}}"#), .success("longer"))
equal("Grok Build 2 login is not a billing token", grokLogin(#"{"cursor::session":{"key":"session","expires_at":"2099-01-01T00:00:00Z"}}"#), .failure(.needsLogin("grok login")))
let grokUsage = P.grokUsage(json(#"{"status":"ok","plan":"Premium","period":"weekly","usedPercent":12.5,"resetsAt":"2027-01-05T13:37:28Z","payAsYouGo":{"mode":"unlimited","usedCents":0}}"#), now: now)!
equal("Grok usage week", grokUsage.windows.map(\.minutes), [10_080])
equal("Grok usage used", grokUsage.windows[0].usedPercentage, 12.5)
equal("Grok usage plan", grokUsage.plan, "Premium")
equal("Grok usage reset", grokUsage.windows[0].resetsAt, ISO8601DateFormatter().date(from: "2027-01-05T13:37:28Z"))
check("Grok usage without a percentage is not 0%", P.grokUsage(json(#"{"status":"ok","plan":"Premium","period":"weekly"}"#), now: now) == nil)
equal("Grok usage month", P.grokUsage(json(#"{"status":"ok","period":"monthly","usedPercent":40}"#), now: now)?.windows.map(\.minutes), [43_200])
let grok = P.grokPlan(json(#"{"config":{"creditUsagePercent":30.5,"currentPeriod":{"start":"2026-12-20T00:00:00Z","end":"2026-12-27T00:00:00Z"},"subscriptionTier":"SuperGrok","prepaidBalance":{"val":1250}}}"#), now: now)!
equal("Grok week", grok.windows.map(\.minutes), [10_080])
equal("Grok used", grok.windows[0].usedPercentage, 30.5)
equal("Grok extra money, from cents", grok.mainBalance?.remaining, 12.5)
equal("Grok plan", grok.plan, "SuperGrok")
check("Grok without a percentage is not 0%", P.grokPlan(json(#"{"config":{"currentPeriod":{"start":"2026-12-20T00:00:00Z","end":"2026-12-27T00:00:00Z"}}}"#), now: now) == nil)
let grokOnDemand = P.grokPlan(json(#"{"config":{"onDemandCap":{"val":5000},"onDemandUsed":{"val":5000},"prepaidBalance":{"val":100}}}"#), now: now)
check("Grok: on-demand spending is not the week", grokOnDemand?.windows.isEmpty == true && grokOnDemand?.mainBalance?.remaining == 1)
equal("xAI: paid in is negative", P.xAI(balance: json(#"{"total":{"val":"-1000"}}"#), preview: nil, now: now)?.mainBalance?.remaining, 10)
equal("xAI: less what this month used", P.xAI(balance: json(#"{"total":{"val":"-1000"}}"#), preview: json(#"{"coreInvoice":{"amountAfterVat":"0","prepaidCreditsUsed":{"val":"-250"}}}"#), now: now)?.mainBalance?.remaining, 7.5)
check("xAI without a total", P.xAI(balance: json("{}"), preview: nil, now: now) == nil)
func xAI(_ total: Int, _ due: Int, _ prepaidUsed: Int, limit: Int?) -> QuotaBalance? {
    let limit = limit.map { #","effectiveSpendingLimit":"\#($0)""# } ?? ""
    return P.xAI(balance: json(#"{"total":{"val":"\#(total)"}}"#), preview: json(#"{"coreInvoice":{"amountAfterVat":"\#(due)","prepaidCreditsUsed":{"val":"\#(prepaidUsed)"}}\#(limit)}"#), now: now)?.mainBalance
}
equal("xAI by invoice: what is left of the limit", xAI(0, 500, 0, limit: 20000).map { [$0.remaining, $0.used, $0.total] }, [195, 5, 200])
equal("xAI by invoice, nothing used yet: not used up", xAI(0, 0, 0, limit: 20000)?.remaining, 200)
equal("xAI: prepaid money gone, then the invoice", xAI(-1000, 500, -1000, limit: 20000)?.remaining, 195)
equal("xAI by invoice, limit reached", xAI(0, 20000, 0, limit: 20000)?.remaining, 0)
check("xAI by invoice, limit unknown: only the spending", xAI(0, 500, 0, limit: nil).map { $0.remaining == nil && $0.used == 5 && $0.isMonthSpend } == true)
equal("xAI prepaid only: used up", xAI(-1000, 0, -1000, limit: 0)?.remaining, 0)
equal("xAI: a limit does not hide prepaid money", xAI(-1000, 0, -250, limit: 20000)?.remaining, 7.5)

// MARK: Gemini

let agyReport = #"""
{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
{"name":"Claude and GPT models","buckets":[{"id":"3p-weekly","window":"weekly","remaining_fraction":0.89,"reset_time":"2026-09-17T02:38:46Z"},{"id":"3p-5h","window":"5h","remaining_fraction":1.0,"reset_time":"1970-01-01T00:00:00Z"}]},
{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","window":"weekly","remaining_fraction":0.86,"reset_time":"2026-09-17T18:40:27Z"},{"id":"gemini-5h","window":"5h","remaining_fraction":0.95},{"id":"x-5h","window":"5h","disabled":true,"remaining_fraction":0.1}]}]}}}
"""#
let agy = P.antigravity(json(agyReport), now: now)!
equal("Antigravity: Gemini first", agy.windows.map { $0.pool ?? "" }, ["Gemini", "Gemini", "Claude/GPT", "Claude/GPT"])
equal("Antigravity windows", agy.windows.map(\.minutes), [300, 10_080, 300, 10_080])
check("Antigravity used", close(agy.windows[0].usedPercentage, 5) && close(agy.windows[1].usedPercentage, 14))
check("1970 is not a reset time", agy.windows[2].resetsAt == nil)
check("Antigravity failed", P.antigravity(json(#"{"status":"ERROR","command":{"name":"usage","data":{"groups":[]}}}"#), now: now) == nil)
let geminiDay = P.geminiQuota(json(#"{"buckets":[{"modelId":"gemini-3-pro","remainingFraction":0.6},{"modelId":"gemini-3-pro-x","remainingFraction":0.2},{"modelId":"gemini-3-flash","remainingFraction":1},{"modelId":"other","remainingFraction":0}]}"#), plan: nil, now: now)!
equal("Gemini CLI: a family is as full as its fullest model", geminiDay.windows.map { "\($0.pool!) \(Int($0.usedPercentage))" }, ["Pro 80", "Flash 0"])
// DeepSeek Harness's ~/.dsh/.credentials.yaml.
func harnessKey(_ text: String) -> String? { P.harnessKey(json(text)) }
let harnessFile = """
version: 1
refs:
  XIAOMI_API_KEY: tp-other
  DEEPSEEK_API_KEY: sk-mine
records:
  deepseek-account-platform/default:
    kind: grant
    payload:
      token: account-token

"""
equal("Harness key", harnessKey(harnessFile), "sk-mine")
equal("Harness key, Windows line ends", harnessKey(harnessFile.replacingOccurrences(of: "\n", with: "\r\n")), "sk-mine")
equal("Harness key in double quotes", harnessKey("refs:\n  DEEPSEEK_API_KEY: \"sk-mine\" # mine\n"), "sk-mine")
equal("Harness key in single quotes", harnessKey("refs:\n    DEEPSEEK_API_KEY: 'sk-mine'\n"), "sk-mine")
equal("Harness key before a comment", harnessKey("refs: # keys\n# note\n\n  DEEPSEEK_API_KEY: sk-mine # mine\n"), "sk-mine")
equal("signed in to the Harness with an account only", harnessKey("version: 1\nrecords:\n  deepseek-account-platform/default:\n    payload:\n      token: account-token\n"), nil)
equal("a key of that name elsewhere is not it", harnessKey("version: 1\nrecords:\n  a/b:\n    env:\n      DEEPSEEK_API_KEY: sk-other\n"), nil)
equal("nor one after the section", harnessKey("refs:\n  A: b\nrecords:\n  DEEPSEEK_API_KEY: sk-other\n"), nil)
equal("nor a longer name", harnessKey("refs:\n  DEEPSEEK_API_KEY_2: sk-other\n"), nil)
check("nothing that cannot be a key", ["", "''", "# none", "|", "two words", "sk-é", "\"sk-open", "*alias"].allSatisfy { harnessKey("refs:\n  DEEPSEEK_API_KEY: \($0)\n") == nil })

equal("Gemini CLI login", P.geminiLogin(json(#"{"access_token":"t","expiry_date":1800000060000}"#), now: now), .success("t"))
equal("Gemini CLI login ran out", P.geminiLogin(json(#"{"access_token":"t","expiry_date":1799999940000}"#), now: now), .failure(.needsLogin("gemini")))
let geminiKey = P.geminiKey(json(#"{"models":[]}"#), now: now)!
check("a Gemini key works but has no balance", geminiKey.isKeyOnly && !geminiKey.isEmpty && geminiKey.mainBalance == nil)
check("Antigravity CLI versions", QuotaSourceLocal.isRecent(json("agy 1.5.22")) && QuotaSourceLocal.isRecent(json("2.0.0")) && !QuotaSourceLocal.isRecent(json("1.5.21")) && !QuotaSourceLocal.isRecent(json("?")))

// MARK: Plans

let kimiCode = P.kimiCode(json(#"{"user":{"membership":{"level":"LEVEL_BASIC"}},"usage":{"limit":"100","used":"40","resetTime":"2026-12-27T00:00:00Z"},"limits":[{"window":{"duration":300,"timeUnit":"TIME_UNIT_MINUTE"},"detail":{"limit":"50","remaining":"45"}}]}"#), now: now)!
equal("Kimi Code windows", kimiCode.windows.map(\.minutes), [300, 10_080])
equal("Kimi Code used", kimiCode.windows.map(\.usedPercentage), [10, 40])
equal("Kimi Code plan", kimiCode.plan, "Moderato")
equal("Kimi Code, newer answer", P.kimiCode(json(#"{"usages":{"limit_5h":{"used_ratio":0.5},"limit_7d":{"used_ratio":0.25},"limit_month_total":{"used_ratio":0.1}}}"#), now: now)?.windows.map(\.usedPercentage), [50, 25, 10])
check("Kimi Code: nothing known", P.kimiCode(json("{}"), now: now) == nil)
equal("Kimi Code: one week, the fuller one", P.kimiCode(json(#"{"usage":{"limit":100,"used":40},"limits":[{"window":{"duration":7,"timeUnit":"TIME_UNIT_DAY"},"detail":{"limit":100,"used":70}}]}"#), now: now)?.windows.map(\.usedPercentage), [70])

func miniMax(_ text: String) -> Result<QuotaSourceSnapshot, QuotaSourceError> { P.miniMax(json(text), now: now) }
let miniMaxPlan = try! miniMax(#"{"model_remains":[{"model_name":"general","current_interval_used_percent":"8%","current_interval_total_percent":"100%","current_interval_status":1,"end_time":1796731215319,"current_weekly_used_percent":"45%","current_weekly_total_percent":"150%","current_weekly_status":1}],"base_resp":{"status_code":0}}"#).get()
equal("MiniMax used, with a raised limit", miniMaxPlan.windows.map(\.usedPercentage), [8, 30])
equal("MiniMax reset, milliseconds", miniMaxPlan.windows[0].resetsAt.map { Int($0.timeIntervalSince1970) }, 1_796_731_215)
equal("MiniMax without a 5-hour limit", try? miniMax(#"{"model_remains":[{"model_name":"general","current_interval_status":3,"current_interval_used_percent":"0%","current_weekly_status":1,"current_weekly_used_percent":"5%"}]}"#).get().windows.map(\.minutes), [10_080])
equal("MiniMax wrong key, answered with 200", miniMax(#"{"base_resp":{"status_code":1016,"status_msg":"invalid api key"}}"#), .failure(.unauthorized))
let step = try! P.stepPlan(json(#"{"plan":{"name":"Plus"},"quota":{"windows":[],"credit_buckets":[{"type":"subscription","total":"1600000000","remaining":"400000000","resets_at_ms":null,"expires_at_ms":1769875200000}]}}"#), now: now).get()
equal("Step Plan used", step.windows.map(\.usedPercentage), [75])
equal("Step Plan ends", step.windows[0].resetsAt, Date(timeIntervalSince1970: 1_769_875_200))
equal("no Step Plan", P.stepPlan(json(#"{"quota":{"credit_buckets":[]}}"#), now: now), .failure(.noPlan))
let stepTwo = try! P.stepPlan(json(#"{"quota":{"credit_buckets":[{"total":100,"remaining":0,"resets_at_ms":1800086400000},{"total":300,"remaining":300,"expires_at_ms":1800172800000}]}}"#), now: now).get()
equal("Step Plan: two buckets are one window", stepTwo.windows.map(\.usedPercentage), [25])
equal("Step Plan: until the first of them ends", stepTwo.windows[0].resetsAt, Date(timeIntervalSince1970: 1_800_086_400))
let copilot = try! P.copilot(json(#"{"copilot_plan":"individual","quota_reset_date":"2027-01-01","quota_snapshots":{"premium_interactions":{"entitlement":300,"remaining":75,"percent_remaining":25,"unlimited":false},"chat":{"unlimited":true}}}"#), now: now).get()
equal("Copilot used", copilot.windows.map(\.usedPercentage), [75])
equal("Copilot reset", copilot.windows[0].resetsAt, ISO8601DateFormatter().date(from: "2027-01-01T00:00:00Z"))
equal("Copilot 0 of 0 is no quota", P.copilot(json(#"{"quota_snapshots":{"chat":{"entitlement":0,"remaining":0,"percent_remaining":100}}}"#), now: now), .failure(.unsupported))
equal("OpenCode Go", P.openCodeGo(json(#"{"usage":{"rolling":{"percent":30},"weekly":{"percent":100},"monthly":{"percent":50}}}"#), now: now)?.windows.map(\.usedPercentage), [30, 100, 50])
equal("Synthetic, older plan", P.synthetic(json(#"{"rollingFiveHourLimit":{"remaining":600,"max":750},"weeklyTokenLimit":{"percentRemaining":0.75}}"#), now: now)?.windows.map(\.usedPercentage), [20, 25])
equal("Synthetic, newer plan: points below 1", P.synthetic(json(#"{"planWeeklyLimit":{"percentRemaining":0.5}}"#), now: now)?.windows.map(\.usedPercentage), [99.5])
check("Synthetic: the next refill step is not a reset", P.synthetic(json(#"{"rollingFiveHourLimit":{"remaining":75,"max":750,"nextTickAt":"2027-01-15T08:10:00Z","tickPercent":0.05},"weeklyTokenLimit":{"percentRemaining":10,"nextRegenAt":"2027-01-15T10:00:00Z"}}"#), now: now)?.windows.map(\.resetsAt) == [nil, nil])

// MARK: Balances

equal("StepFun", P.stepFun(json(#"{"object":"account","balance":26.5}"#), now: now)?.mainBalance?.remaining, 26.5)
let vercel = P.vercel(json(#"{"balance":"95.50","total_used":"4.50","token_pass":{"granted":"20","remaining":"5","resets_at":"2027-01-01T00:00:00Z","window":{"limit":"4","used":"1"}}}"#), now: now)!
equal("Vercel credits", vercel.mainBalance?.remaining, 95.5)
equal("Vercel Token Pass", vercel.windows.map(\.usedPercentage), [25, 75])
let zenMux = P.zenMux(plan: json(#"{"success":true,"data":{"plan":{"tier":"pro"},"quota_5_hour":{"usage_percentage":0.25},"quota_7_day":{"usage_percentage":0.5}}}"#), balance: nil, now: now)!
equal("ZenMux windows", zenMux.windows.map(\.usedPercentage), [25, 50])
equal("Novita, ten-thousandths", P.novita(json(#"{"availableBalance":"1000000"}"#), currency: "USD", now: now)?.mainBalance?.remaining, 100)
check("DeepInfra: paid in is negative", close(P.deepInfra(json(#"{"stripe_balance":-99.75,"recent":3.94}"#), now: now)?.mainBalance?.remaining, 95.81))
equal("DeepInfra owes", P.deepInfra(json(#"{"stripe_balance":2,"recent":0}"#), now: now)?.mainBalance?.remaining, -2)
let venice = P.venice(json(#"{"balances":{"diem":0,"usd":"4.5"},"diemEpochAllocation":10}"#), now: now)!
equal("Venice: the one with money first", venice.mainBalances.map(\.unit), [usd, .currency("DIEM")])
equal("Poe points", P.poe(json(#"{"current_point_balance":1500000}"#), now: now)?.mainBalance.map { QuotaAmountText.full($0.remaining!, unit: $0.unit) }, "1.5M")
check("Poe without a number", P.poe(json(#"{"current_point_balance":" "}"#), now: now) == nil)

// MARK: Spending

equal("the month starts in UTC", P.monthStart(ISO8601DateFormatter().date(from: "2026-12-31T23:30:00-05:00")!), ISO8601DateFormatter().date(from: "2027-01-01T00:00:00Z"))
let spend = P.monthSpend(12, now: now)
check("spending alone is not a balance", spend.mainBalance?.remaining == nil && spend.mainBalance?.used == 12)
equal("with a budget it is", spend.applying(budget: 50).mainBalance?.remaining, 38)
equal("a budget changes nothing else", deepSeek.applying(budget: 50), deepSeek)
check("an unreadable amount is not left out", P.costPage(json(#"{"data":[{"results":[{"amount":"x"}]}]}"#), inCents: true) == nil)

// MARK: The user's own address

let lite = P.liteLLM(key: json(#"{"info":{"spend":3,"max_budget":10}}"#), user: json(#"{"user_info":{"spend":95,"max_budget":100}}"#), now: now)!
equal("LiteLLM: what runs out first", lite.mainBalance?.remaining, 5)
check("LiteLLM without a budget: only what was used", P.liteLLM(key: json(#"{"info":{"spend":3,"max_budget":null}}"#), user: nil, now: now)?.mainBalance?.remaining == nil)
func custom(_ text: String, _ change: (inout QuotaSourceOptions) -> Void) -> Result<QuotaSourceSnapshot, QuotaSourceError> {
    var options = QuotaSourceOptions()
    change(&options)
    return P.custom(json(text), options: options, now: now)
}
let customAnswer = #"{"data":{"list":[{"left":"1250","used":750}],"total":2000,"ok":true}}"#
equal("custom field in a list, divided", try? custom(customAnswer) { $0.remainingPath = "data.list.0.left"; $0.divisor = 100; $0.currency = "eur" }.get().mainBalance, .init(scope: .unknown, remaining: 12.5, unit: .currency("EUR")))
equal("custom: total less used", try? custom(customAnswer) { $0.usedPath = "data.list.0.used"; $0.totalPath = "data.total" }.get().mainBalance?.remaining, 1250)
equal("custom: a field that is not there", custom(customAnswer) { $0.remainingPath = "data.left" }, .failure(.noField))
equal("custom: not a number", custom(customAnswer) { $0.remainingPath = "data.ok" }, .failure(.noField))
equal("custom: used alone says nothing about what is left", custom(customAnswer) { $0.usedPath = "data.total" }, .failure(.noField))
equal("custom: a web page", custom("<html>") { $0.remainingPath = "a" }, .failure(.unsupported))

check("true is not a number", P.number(true) == nil)
check("not a number", P.number("NaN") == nil && P.number("1e400") == nil)

// MARK: Amounts

equal("cents", QuotaAmountText.full(12.346, unit: usd), "$12.35")
equal("thousands", QuotaAmountText.full(1204.4, unit: cny), "¥1,204")
equal("minus", QuotaAmountText.full(-0.5, unit: usd), "-$0.50")
equal("tokens", QuotaAmountText.full(1_250_000, unit: .tokens), "1.2M")
equal("short", [0, 0.04, 3.27, 9.99, 36.9, 999.9, 1204, 15_300, 2_500_000].map(QuotaAmountText.short), ["0", "0", "3.2", "9.9", "36", "999", "1.2K", "15K", "2.5M"])
equal("short minus", QuotaAmountText.short(-5.5), "-5.5")

// MARK: Requests (server.py)

let port = CommandLine.arguments[1]
func base(_ site: String) -> URL { URL(string: "http://127.0.0.1:\(port)/\(site)")! }
func read(_ site: String, _ kind: QuotaSourceKind = .relay, key: String = "sk-test", known: QuotaRelayBackend? = nil) async -> Result<QuotaSourceSnapshot, QuotaSourceError> {
    await QuotaSourceClient.shared.read(kind: kind, base: base(site), key: key, backend: known)
}
func failure(_ result: Result<QuotaSourceSnapshot, QuotaSourceError>) -> QuotaSourceError? {
    if case let .failure(error) = result { return error } else { return nil }
}

let newAPISite = try? await read("newapi").get()
equal("finds new-api", newAPISite?.backend, .newAPI)
equal("new-api amount", newAPISite?.mainBalance?.remaining, 8)
let oneAPISite = try? await read("oneapi").get()
equal("finds one-api", oneAPISite?.backend, .oneAPI)
equal("one-api amount", oneAPISite?.mainBalance?.remaining, 12.5)
let sub2APISite = try? await read("sub2api").get()
equal("finds sub2api", sub2APISite?.backend, .sub2API)
equal("a wrong guess is corrected", try? await read("sub2api", known: .oneAPI).get().backend, .sub2API)
equal("OpenRouter without access to credits", try? await read("openrouter", .openRouter).get().mainBalance?.remaining, 7)
equal("wrong key", failure(await read("newapi", key: "sk-wrong")), .unauthorized)
equal("no amounts without units", failure(await read("nounits")), .unsupported)
equal("web pages only", failure(await read("html")), .unsupported)
equal("nothing there", failure(await read("empty")), .unsupported)
equal("rate limited: no other guess", failure(await read("busy")), .rateLimited(retryAfter: 90))
equal("server error: no other guess", failure(await read("broken")), .http(502))
equal("a redirect inside the site is followed", try? await read("moved", known: .sub2API).get().mainBalance?.remaining, 7.5)
equal("a redirect to another host is refused", failure(await read("elsewhere")), .redirected)
// The services added later, through the client.
let home = FileManager.default.temporaryDirectory.appendingPathComponent("quota-tests-\(UUID().uuidString)")
func write(_ path: String, _ text: String, mode: Int = 0o600) {
    let file = home.appendingPathComponent(path)
    try! FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! Data(text.utf8).write(to: file)
    try! FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
}
write(".grok/auth.json", #"{"https://auth.x.ai::c":{"key":"grok-token","expires_at":"2099-01-01T00:00:00Z"}}"#)
write(".gemini/oauth_creds.json", #"{"access_token":"gemini-token","expiry_date":4070908800000}"#)
let geminiFile = try! Data(contentsOf: home.appendingPathComponent(".gemini/oauth_creds.json"))
func client(agy: String? = nil, grok: String? = nil) -> QuotaSourceClient {
    QuotaSourceClient(local: QuotaSourceLocal(home: home,
                                              agyCandidates: [agy.map { home.appendingPathComponent($0).path } ?? "/nowhere/agy"],
                                              grokCandidates: [grok.map { home.appendingPathComponent($0).path } ?? "/nowhere/grok"]))
}
func ask(_ site: String, _ kind: QuotaSourceKind, key: String = "sk-test", _ change: (inout QuotaSourceOptions) -> Void = { _ in }) async -> Result<QuotaSourceSnapshot, QuotaSourceError> {
    var options = QuotaSourceOptions()
    change(&options)
    return await client().read(kind: kind, base: base(site), key: key, options: options)
}
equal("MiMo plan over the net", try? await ask("mimoplan", .miMoPlanCN).get().windows.map(\.usedPercentage), [15])
equal("MiMo balance over the net", try? await ask("mimo", .miMoAPI).get().mainBalance?.remaining, 500)
equal("MiMo wrong key", failure(await ask("mimo", .miMoAPI, key: "tp-wrong")), .unauthorized)
equal("a pasted API address works too", try? await ask("mimo/v1", .miMoAPI).get().mainBalance?.remaining, 500)
equal("xAI with a team", try? await ask("xai", .xAI) { $0.team = "team-1" }.get().mainBalance?.remaining, 10)
equal("xAI without one asks nothing", failure(await ask("xai", .xAI)), .unsupported)
equal("Venice key without access to the bill", try? await ask("venice", .venice).get().mainBalance?.remaining, 4.5)
equal("ZenMux without a plan", try? await ask("zenmux", .zenMux).get().mainBalance?.remaining, 12.5)
equal("ZenMux: the plan is refused, the money is not", try? await ask("zenmux403", .zenMux).get().mainBalance?.remaining, 12.5)
equal("ZenMux wrong key", failure(await ask("zenmux", .zenMux, key: "x")), .unauthorized)
equal("xAI: a failed invoice is not left out", failure(await ask("xaibusy", .xAI) { $0.team = "team-1" }), .http(503))
equal("LiteLLM: nor a failed account", failure(await ask("litellmbusy", .liteLLM)), .http(503))
equal("LiteLLM: a refused account is", try? await ask("litellm403", .liteLLM).get().mainBalance?.remaining, 7)
equal("LiteLLM over the net", try? await ask("litellm", .liteLLM).get().mainBalance?.remaining, 7)
equal("OpenAI, both pages", try? await ask("openai", .openAI).get().mainBalance?.used, 10)
equal("OpenAI with a budget", try? await ask("openai", .openAI) { $0.budget = 25 }.get().mainBalance?.remaining, 15)
check("Anthropic, cents, own header", close(try? await ask("anthropic", .anthropic).get().mainBalance?.used, 2))
equal("Mistral, own header", try? await ask("mistral", .mistral).get().windows.map(\.usedPercentage), [20])
equal("ElevenLabs, own header", try? await ask("eleven", .elevenLabs).get().windows.map(\.usedPercentage), [25])
equal("Gemini key", try? await ask("gemini", .geminiAPI).get().isKeyOnly, true)
equal("Gemini wrong key is a 400", failure(await ask("gemini", .geminiAPI, key: "x")), .unauthorized)
equal("custom address, query kept", try? await ask("custom/me?unit=cent", .custom) { $0.remainingPath = "wallet.0.left"; $0.divisor = 100 }.get().mainBalance?.remaining, 12.5)
equal("custom header", try? await ask("customheader/me", .custom) { $0.remainingPath = "left"; $0.keyHeader = .apiKey }.get().mainBalance?.remaining, 5)
equal("a key in its own header is not sent to another host", failure(await ask("elsewhere/me", .custom) { $0.remainingPath = "left"; $0.keyHeader = .xAPIKey }), .redirected)
equal("Grok CLI's login", try? await ask("grok", .grokCLI, key: "").get().windows.map(\.usedPercentage), [30])
equal("Grok CLI's login refused", failure(await ask("grokout", .grokCLI, key: "")), .needsLogin("grok login"))
write(".grok/auth.json", #"{"cursor::session":{"key":"session","expires_at":"2099-01-01T00:00:00Z"}}"#)
write("bin/grok-good", """
#!/bin/sh
[ "$1 $2" = "usage --help" ] && { echo 'Usage: grok usage [OPTIONS]  --json'; exit 0; }
[ "$1 $2" = "usage --json" ] || exit 9
case "$PWD" in */kxisland-grok-*) ;; *) exit 6;; esac
[ "$GROK_DISABLE_AUTOUPDATER" = 1 ] || exit 8
[ "$BROWSER" = /usr/bin/false ] || exit 7
cat <<'X'
{"status":"ok","plan":"Premium","period":"weekly","usedPercent":12.5,"resetsAt":"2027-01-05T13:37:28Z"}
X

""", mode: 0o700)
/// Knows `usage --json`, and then does this.
func grokStub(_ name: String, _ body: String) {
    write("bin/\(name)", "#!/bin/sh\n[ \"$2\" = --help ] && { echo 'Usage: grok usage [OPTIONS]  --json'; exit 0; }\n\(body)\n", mode: 0o700)
}
grokStub("grok-out", "exit 1")
grokStub("grok-signedout", "echo 'You are not signed in.' >&2; exit 1")
grokStub("grok-oldservice", "echo \"Grok's background service can't report usage yet\" >&2; exit 1")
grokStub("grok-shell", "echo 'Error: `grok usage` can'\"'\"'t show your plan'\"'\"'s usage here yet. Run /usage inside grok instead.' >&2; exit 1")
grokStub("grok-offline", "echo 'Error: error sending request: connection refused' >&2; exit 1")
// One without the command prints its general help, and would send "usage" to the model.
write("bin/grok-old", "#!/bin/sh\n[ \"$2\" = --help ] && { echo 'Usage: grok [OPTIONS] [PROMPT]...'; exit 0; }\ntouch '\(home.path)/grok-prompted'\n", mode: 0o700)
write("bin/grok-asked", "#!/bin/sh\ntouch '\(home.path)/grok-asked'\nexit 9\n", mode: 0o700)
func askGrok(_ name: String?) async -> Result<QuotaSourceSnapshot, QuotaSourceError> {
    await client(grok: name).read(kind: .grokCLI, base: base("grok"), key: "")
}
equal("Grok Build 2 login is asked with grok usage", try? await askGrok("bin/grok-good").get().windows.map(\.usedPercentage), [12.5])
equal("no Grok CLI for a Build 2 login", failure(await askGrok(nil)), .needsTool("Grok CLI"))
equal("Grok CLI logged out", failure(await askGrok("bin/grok-out")), .needsLogin("grok login"))
equal("Grok CLI logged out, and says so", failure(await askGrok("bin/grok-signedout")), .needsLogin("grok login"))
equal("Grok's service is too old", failure(await askGrok("bin/grok-oldservice")), .needsTool("Grok CLI"))
equal("a login does not help where usage cannot be shown", failure(await askGrok("bin/grok-shell")), .unsupported)
check("no connection is tried again soon", { if case .network = failure($0) { return true } else { return false } }(await askGrok("bin/grok-offline")))
equal("a Grok CLI without the usage command", failure(await askGrok("bin/grok-old")), .needsTool("Grok CLI"))
check("and nothing was asked of its model", !FileManager.default.fileExists(atPath: home.appendingPathComponent("grok-prompted").path))
write(".grok/auth.json", #"{"https://auth.x.ai::c":{"key":"grok-token","expires_at":"2099-01-01T00:00:00Z"}}"#)
equal("an auth.x.ai login still uses billing", try? await askGrok("bin/grok-asked").get().windows.map(\.usedPercentage), [30])
check("and does not start grok usage", !FileManager.default.fileExists(atPath: home.appendingPathComponent("grok-asked").path))
write(".grok/auth.json", #"{"https://auth.x.ai::c":{"key":"grok-token","expires_at":"2020-01-01T00:00:00Z"}}"#)
equal("a login that ran out, and a Grok CLI without the usage command", failure(await askGrok("bin/grok-old")), .needsLogin("grok"))
equal("a login that ran out, and one that has it", try? await askGrok("bin/grok-good").get().windows.map(\.usedPercentage), [12.5])
equal("Gemini CLI's login refused", failure(await ask("geminiout", .geminiCLI, key: "")), .needsLogin("gemini"))
equal("Gemini CLI's login", try? await ask("geminicli", .geminiCLI, key: "").get().windows.map(\.usedPercentage), [75])
equal("an account Google no longer serves", failure(await ask("geminiold", .geminiCLI, key: "")), .geminiRetired)
equal("Gemini CLI's file is untouched", try! Data(contentsOf: home.appendingPathComponent(".gemini/oauth_creds.json")), geminiFile)

// DeepSeek with the key DeepSeek Harness keeps.
func askHarness() async -> Result<QuotaSourceSnapshot, QuotaSourceError> { await ask("deepseek", .deepSeekHarness, key: "") }
check("no Harness on this Mac", !QuotaSourceLocal(home: home).hasHarness)
equal("no Harness, no key", failure(await askHarness()), .needsHarnessKey(refused: false))
write(".dsh/.credentials.yaml", harnessFile.replacingOccurrences(of: "sk-mine", with: "sk-test"))
let harnessBefore = try! Data(contentsOf: home.appendingPathComponent(".dsh/.credentials.yaml"))
check("the Harness is found", QuotaSourceLocal(home: home).hasHarness)
equal("DeepSeek with the Harness's key", try? await askHarness().get().mainBalance?.remaining, 110)
equal("which key that was", try? await askHarness().get().keyMark, P.keyMark("sk-test"))
check("told from another, without saying the key", P.keyMark("sk-test") != P.keyMark("sk-mine") && !P.keyMark("sk-test").contains("test"))
equal("a key kxisland keeps needs no mark", try? await ask("deepseek", .deepSeek).get().keyMark, nil)
equal("the Harness's file is untouched", try! Data(contentsOf: home.appendingPathComponent(".dsh/.credentials.yaml")), harnessBefore)
write(".dsh/.credentials.yaml", harnessFile)
equal("the Harness's key refused", failure(await askHarness()), .needsHarnessKey(refused: true))
write(".dsh/.credentials.yaml", "version: 1\nrefs: {}\n")
equal("a Harness without a key", failure(await askHarness()), .needsHarnessKey(refused: false))

// Pretend Antigravity CLIs.
func askAgy(_ name: String?) async -> Result<QuotaSourceSnapshot, QuotaSourceError> {
    await client(agy: name).read(kind: .antigravity, base: base("x"), key: "")
}
let version = #"if [ "$1" = --version ]; then echo "agy ${V:-1.6.0}"; exit; fi"#
write("bin/good", "#!/bin/sh\n\(version)\n[ \"$1 $2\" = \"usage --json\" ] || exit 9\n[ \"$BROWSER\" = /usr/bin/false ] || exit 8\ncat <<'X'\n\(agyReport)\nX\n", mode: 0o700)
write("bin/old", "#!/bin/sh\nV=1.5.21\n\(version)\ntouch '\(home.path)/asked'\n", mode: 0o700)
write("bin/out", "#!/bin/sh\n\(version)\necho 'Please sign in with Google' >&2; exit 1\n", mode: 0o700)
equal("Antigravity CLI is asked", try? await askAgy("bin/good").get().windows.count, 4)
equal("no Antigravity CLI", failure(await askAgy(nil)), .needsTool("Antigravity CLI"))
equal("an old one", failure(await askAgy("bin/old")), .needsTool("Antigravity CLI"))
check("is not asked, it would talk to the model", !FileManager.default.fileExists(atPath: home.appendingPathComponent("asked").path))
equal("logged out", failure(await askAgy("bin/out")), .needsLogin("agy login"))
let begun = Date()
check("a tool that hangs is ended", QuotaSourceLocal.run("/bin/sh", ["-c", "sleep 30 & sleep 30"], environment: [:], folder: home, timeout: 0.5) == nil && Date().timeIntervalSince(begun) < 5)
check("and one that floods", QuotaSourceLocal.run("/usr/bin/yes", [], environment: [:], folder: home, timeout: 20) == nil && Date().timeIntervalSince(begun) < 15)
try? FileManager.default.removeItem(at: home)

// MARK: The shown AIs (QuotaShown)

let mimo = QuotaShownAI.source("A-1"), yuan = QuotaShownAI.source("B-2", currency: "CNY")
equal("a list is stored and read back", QuotaShown.parse(QuotaShown.text([mimo, .claude, yuan])), [mimo, .claude, yuan])
equal("an empty list shows Claude", QuotaShown.parse(""), [.claude])
equal("unknown entries are left out", QuotaShown.parse("nothing,codex"), [.codex])
equal("each AI once, whatever the currency", QuotaShown.parse("source:B-2:USD,claude,source:B-2:CNY,claude"), [.source("B-2", currency: "USD"), .claude])
equal("four at most", QuotaShown.parse("claude,codex,source:1,source:2,source:3").count, 4)
equal("nothing chosen before", QuotaShown.legacy(tool: nil, left: nil, right: "source:A-1"), [.claude])
equal("Codex before", QuotaShown.legacy(tool: "codex", left: nil, right: nil), [.codex])
equal("both before", QuotaShown.legacy(tool: "both", left: nil, right: nil), [.claude, .codex])
equal("two sides before", QuotaShown.legacy(tool: "sources", left: "source:A-1", right: "source:B-2:CNY"), [mimo, yuan])
equal("only the default left side before", QuotaShown.legacy(tool: "sources", left: nil, right: ""), [.claude])
equal("two empty sides before", QuotaShown.legacy(tool: "sources", left: "", right: ""), [.claude])
equal("added at the end", QuotaShown.toggled(mimo, in: [.claude]), [.claude, mimo])
equal("taken off, whatever the currency", QuotaShown.toggled(.source("B-2"), in: [yuan, .claude]), [.claude])
equal("the last one stays", QuotaShown.toggled(.claude, in: [.claude]), [.claude])
equal("a fifth is not added", QuotaShown.toggled(.source("C"), in: [.claude, .codex, mimo, yuan]).count, 4)

// Each place keeps its own list.
let suite = FileManager.default.temporaryDirectory.appendingPathComponent("kxisland-quota-tests-\(UUID().uuidString)").path
let stored = UserDefaults(suiteName: suite)!
stored.removePersistentDomain(forName: suite)
equal("the closed notch starts with Claude", QuotaPlace.closedNotch.shown(in: stored), [.claude])
equal("and the Usage tab too", QuotaPlace.usageTab.shown(in: stored), [.claude])
QuotaPlace.usageTab.setShown([.claude, .codex, mimo], in: stored)
equal("a choice for the Usage tab is kept", QuotaPlace.usageTab.shown(in: stored), [.claude, .codex, mimo])
equal("and leaves the closed notch alone", QuotaPlace.closedNotch.shown(in: stored), [.claude])
QuotaPlace.closedNotch.setShown([.codex], in: stored)
equal("a choice for the closed notch leaves the Usage tab alone", QuotaPlace.usageTab.shown(in: stored), [.claude, .codex, mimo])
equal("and is kept", QuotaPlace.closedNotch.shown(in: stored), [.codex])
stored.removePersistentDomain(forName: suite)
stored.set("codex", forKey: "kxisland.quotaClosedProvider")
stored.set("both", forKey: "kxisland.quotaTabProvider")
equal("the closed notch's earlier choice", QuotaPlace.closedNotch.shown(in: stored), [.codex])
equal("the Usage tab's earlier choice", QuotaPlace.usageTab.shown(in: stored), [.claude, .codex])
stored.removePersistentDomain(forName: suite)
stored.set("sources", forKey: "kxisland.quotaTabProvider")
equal("other AIs before, none added", QuotaPlace.usageTab.shown(in: stored), [.claude])
stored.set(Data(#"[{"id":"A-1","kind":"deepSeek","name":"a"},{"id":"B-2","kind":"relay","name":"b"}]"#.utf8), forKey: "kxisland.quotaSources")
equal("other AIs before: all that were added", QuotaPlace.usageTab.shown(in: stored), [mimo, .source("B-2")])
equal("that says nothing about the closed notch", QuotaPlace.closedNotch.shown(in: stored), [.claude])
stored.set("source:B-2:CNY", forKey: "kxisland.quotaRightSlot")
equal("the closed notch's sides are not the Usage tab's", QuotaPlace.usageTab.shown(in: stored), [mimo, .source("B-2")])
stored.set(Data(#"[{"id":"1"},{"id":"2"},{"id":"3"},{"id":"4"},{"id":"5"}]"#.utf8), forKey: "kxisland.quotaSources")
equal("four of them at most", QuotaPlace.usageTab.shown(in: stored).count, 4)
stored.set("claude", forKey: "kxisland.quotaShown")
equal("a new choice counts more", QuotaPlace.usageTab.shown(in: stored), [.claude])
stored.removePersistentDomain(forName: suite)

// MARK: Icons

let icons = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../upstream/boring.notch/boringNotch/Assets.xcassets/AIIcons")
func hasIcon(_ name: String) -> Bool { FileManager.default.fileExists(atPath: icons.appendingPathComponent("\(name).imageset/\(name).svg").path) }
for name in ["claude", "codex"] + QuotaSourceKind.allCases.compactMap({ $0.iconName() }) + QuotaRelayBackend.allCases.compactMap({ QuotaSourceKind.relay.iconName(backend: $0) }) {
    check("icon \(name) exists", hasIcon(name))
}
equal("services without an icon", QuotaSourceKind.allCases.filter { $0.iconName() == nil }, [.relay, .liteLLM, .custom, .synthetic])

let leaks = try! await URLSession.shared.data(from: base("leaks")).0
let counts = P.object(leaks)!
equal("no key reached the other host", P.number(counts["leaked"]), 0)
equal("no key sent to the public status page", P.number(counts["status"]), 0)
if case .network = failure(await QuotaSourceClient.shared.read(kind: .deepSeek, base: URL(string: "http://127.0.0.1:1")!, key: "x")) { passed += 1 } else {
    failed.append("no connection"); print("FAIL no connection")
}

print("\(passed) passed, \(failed.count) failed")
exit(failed.isEmpty ? 0 : 1)
