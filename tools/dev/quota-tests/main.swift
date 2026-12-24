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
equal("only DeepSeek has several currencies", QuotaSourceKind.allCases.filter { !$0.currencies.isEmpty }, [.deepSeek])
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
let leaks = try! await URLSession.shared.data(from: base("leaks")).0
let counts = P.object(leaks)!
equal("no key reached the other host", P.number(counts["leaked"]), 0)
equal("no key sent to the public status page", P.number(counts["status"]), 0)
if case .network = failure(await QuotaSourceClient.shared.read(kind: .deepSeek, base: URL(string: "http://127.0.0.1:1")!, key: "x")) { passed += 1 } else {
    failed.append("no connection"); print("FAIL no connection")
}

print("\(passed) passed, \(failed.count) failed")
exit(failed.isEmpty ? 0 : 1)
