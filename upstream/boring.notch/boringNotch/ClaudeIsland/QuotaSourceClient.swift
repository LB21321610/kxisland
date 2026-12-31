//
//  QuotaSourceClient.swift
//  boringNotch
//
//  kxisland: asks one quota source for its balance. The key only goes to the
//  source's own address: no cookies, no cache, and a redirect to another host
//  is refused. Nothing here logs a key, an address or an answer.
//

import Foundation

final class QuotaSourceClient: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = QuotaSourceClient()

    private let local: QuotaSourceLocal

    /// `local`: where the logins of command-line tools are (the tests use their own folder).
    init(local: QuotaSourceLocal = QuotaSourceLocal()) {
        self.local = local
    }

    /// Longer answers are not a balance.
    static let maxBytes = 2 << 20

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    // MARK: Read

    /// `backend`: what the relay was found to run last time; tried first.
    func read(kind: QuotaSourceKind, base: URL, key: String, backend: QuotaRelayBackend? = nil,
              options: QuotaSourceOptions = .init()) async -> Result<QuotaSourceSnapshot, QuotaSourceError> {
        do {
            return try await answer(kind, base, key, backend, options).map { $0.applying(budget: options.budget) }
        } catch let error as QuotaSourceError {
            return .failure(error)
        } catch {
            return .failure(.network(error.localizedDescription))
        }
    }

    private func answer(_ kind: QuotaSourceKind, _ base: URL, _ key: String, _ backend: QuotaRelayBackend?,
                        _ options: QuotaSourceOptions) async throws -> Result<QuotaSourceSnapshot, QuotaSourceError> {
        typealias Parser = QuotaSourceParser
        /// The common case: one address, the key as a bearer token.
        func ask(_ path: String) async throws -> Data { try await get(base, path, key: key) }
        /// For a part that not every account or key has: a refusal is an answer.
        /// Any other failure ends the read, since without this part the numbers
        /// would be wrong and not just fewer.
        func askOptional(_ path: String) async throws -> Result<Data, QuotaSourceError> {
            do {
                return .success(try await ask(path))
            } catch QuotaSourceError.unauthorized {
                return .failure(.unauthorized)
            } catch QuotaSourceError.http(let code) where (400..<500).contains(code) {
                return .failure(.http(code))
            }
        }

        switch kind {
        case .relay:
            return .success(try await readRelay(base, key: key, known: backend))
        case .liteLLM:
            let info = try await ask("/key/info")
            let user = try await askOptional("/user/info")
            return try parsed(Parser.liteLLM(key: info, user: try? user.get(), now: Date()))
        case .custom:
            let headers = [Self.header(options.keyHeader ?? .bearer, key)]
            return Parser.custom(try await send(base, headers: headers), options: options, now: Date())

        case .antigravity:
            let local = local
            return await withCheckedContinuation { continuation in
                // Waits for a process: not on a thread that async work shares.
                DispatchQueue.global(qos: .utility).async { continuation.resume(returning: local.antigravity()) }
            }
        case .geminiCLI:
            return try await readGeminiCLI(base)
        case .grokCLI:
            return try await readGrokCLI(base)
        case .miMoPlanCN, .miMoPlanSGP:
            return try parsed(Parser.miMoPlan(try await ask("/v1/platform/token_plan"), now: Date()))
        case .kimiCodeCN, .kimiCodeGlobal:
            return try parsed(Parser.kimiCode(try await ask("/coding/v1/usages"), now: Date()))
        case .miniMaxCN, .miniMaxGlobal:
            return Parser.miniMax(try await ask("/backend/account/token_plan/remains_percent"), now: Date())
        case .zhipuCN, .zaiGlobal:
            return Parser.zhipu(try await ask("/api/monitor/usage/quota/limit"), now: Date())
        case .stepPlan:
            return Parser.stepPlan(try await ask("/step_plan/v1/usage"), now: Date())
        case .copilot:
            return Parser.copilot(try await ask("/copilot_internal/user"), now: Date())
        case .openCodeGo:
            return try parsed(Parser.openCodeGo(try await ask("/inference/go/v1/usage"), now: Date()))
        case .mistral:
            return Parser.mistral(try await get(base, "/v1/billing/budget", key: nil, headers: [("x-api-key", key)]), now: Date())
        case .synthetic:
            return try parsed(Parser.synthetic(try await ask("/v2/quotas"), now: Date()))
        case .elevenLabs:
            return try parsed(Parser.elevenLabs(try await get(base, "/v1/user/subscription", key: nil, headers: [("xi-api-key", key)]), now: Date()))

        case .deepSeek:
            return try parsed(Parser.deepSeek(try await ask("/user/balance"), now: Date()))
        case .deepSeekHarness:
            let key = try local.harnessKey().get()
            do {
                var snapshot = Parser.deepSeek(try await get(base, "/user/balance", key: key), now: Date())
                snapshot?.keyMark = Parser.keyMark(key)
                return try parsed(snapshot)
            } catch QuotaSourceError.unauthorized {
                throw QuotaSourceError.needsHarnessKey(refused: true)
            }
        case .moonshotCN, .moonshotGlobal:
            return try parsed(Parser.moonshot(try await ask("/v1/users/me/balance"), currency: kind == .moonshotCN ? "CNY" : "USD", now: Date()))
        case .miMoAPI:
            return try parsed(Parser.miMoBalance(try await ask("/v1/platform/balance"), now: Date()))
        case .xAI:
            guard let team = options.team.flatMap(QuotaSourceOptions.normalizeTeam) else { throw QuotaSourceError.unsupported }
            let balance = try await ask("/v1/billing/teams/\(team)/prepaid/balance")
            let preview = try await askOptional("/v1/billing/teams/\(team)/postpaid/invoice/preview")
            return try parsed(Parser.xAI(balance: balance, preview: try? preview.get(), now: Date()))
        case .stepFun:
            return try parsed(Parser.stepFun(try await ask("/v1/accounts"), now: Date()))
        case .openRouter:
            let info = try await ask("/api/v1/key")
            let credits = try? await ask("/api/v1/credits")
            return try parsed(Parser.openRouter(key: info, credits: credits, now: Date()))
        case .vercel:
            return try parsed(Parser.vercel(try await ask("/v1/credits"), now: Date()))
        case .zenMux:
            // No plan, or no prepaid money: one of the two may be refused.
            let plan = try await askOptional("/api/v1/management/subscription/detail")
            let balance = try await askOptional("/api/v1/management/payg/balance")
            if case let .failure(first) = plan, case let .failure(second) = balance { throw first == .unauthorized ? first : second }
            return try parsed(Parser.zenMux(plan: try? plan.get(), balance: try? balance.get(), now: Date()))
        case .novita, .ppio:
            return try parsed(Parser.novita(try await ask("/openapi/v1/billing/balance/detail"), currency: kind == .ppio ? "CNY" : "USD", now: Date()))
        case .deepInfra:
            return try parsed(Parser.deepInfra(try await ask("/payment/checklist?compute_owed=true"), now: Date()))
        case .venice:
            let data: Data
            do { data = try await ask("/api/v1/billing/balance") } catch QuotaSourceError.unauthorized { data = try await ask("/api/v1/api_keys/rate_limits") }
            return try parsed(Parser.venice(data, now: Date()))
        case .poe:
            return try parsed(Parser.poe(try await ask("/usage/current_balance"), now: Date()))
        case .aimlAPI:
            return try parsed(Parser.aimlAPI(try await ask("/v2/billing"), now: Date()))

        case .openAI:
            let start = Int(Parser.monthStart(Date()).timeIntervalSince1970)
            return .success(try await monthSpend(base, "/v1/organization/costs?start_time=\(start)&bucket_width=1d&limit=31", key: key, headers: [], inCents: false))
        case .anthropic:
            let start = ISO8601DateFormatter().string(from: Parser.monthStart(Date()))
            return .success(try await monthSpend(base, "/v1/organizations/cost_report?starting_at=\(start)&bucket_width=1d&limit=31", key: nil,
                                                 headers: [("x-api-key", key), ("anthropic-version", "2026-10-21")], inCents: true))
        case .geminiAPI:
            do {
                return try parsed(Parser.geminiKey(try await get(base, "/v1beta/models?pageSize=1", key: nil, headers: [("x-goog-api-key", key)]), now: Date()))
            } catch QuotaSourceError.http(400) {
                // Google answers a wrong key with 400; nothing else in this request can be wrong.
                throw QuotaSourceError.unauthorized
            }
        }
    }

    /// This month's bill, all pages of it.
    private func monthSpend(_ base: URL, _ path: String, key: String?, headers: [(String, String)], inCents: Bool) async throws -> QuotaSourceSnapshot {
        var spent = 0.0
        var page: String?
        for _ in 0..<20 {
            let next = page.flatMap { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) }.map { "&page=\($0)" } ?? ""
            guard let answer = QuotaSourceParser.costPage(try await get(base, path + next, key: key, headers: headers), inCents: inCents) else {
                throw QuotaSourceError.unsupported
            }
            spent += answer.spent
            guard let following = answer.next, following != page else { return QuotaSourceParser.monthSpend(spent, now: Date()) }
            page = following
        }
        // Half a bill is not the bill.
        throw QuotaSourceError.unsupported
    }

    /// A command-line tool's login was refused: there is no key to correct, the
    /// user has to log in again (`command`).
    private func asLogin(_ command: String, _ request: () async throws -> Data) async throws -> Data {
        do { return try await request() } catch QuotaSourceError.unauthorized { throw QuotaSourceError.needsLogin(command) }
    }

    /// The billing proxy takes an `auth.x.ai` login. Grok Build 2's
    /// `cursor::session` is asked through `grok usage --json` instead.
    private func readGrokCLI(_ base: URL) async throws -> Result<QuotaSourceSnapshot, QuotaSourceError> {
        switch local.grokToken() {
        case let .success(token):
            do {
                let data = try await asLogin("grok login") {
                    try await get(base, "/v1/billing?format=credits", key: token, headers: [("x-xai-token-auth", "xai-grok-cli")])
                }
                return try parsed(QuotaSourceParser.grokPlan(data, now: Date()))
            } catch QuotaSourceError.needsLogin(let command) {
                let fallback = await grokCLIUsage()
                // The billing login was refused, and this Mac has no Grok CLI to ask.
                if case .failure(.needsTool) = fallback { throw QuotaSourceError.needsLogin(command) }
                return fallback
            }
        case let .failure(error):
            let fallback = await grokCLIUsage()
            // The billing login ran out (`grok` renews it), and no Grok CLI here knows the usage command.
            if case .failure(.needsTool) = fallback, error == .needsLogin("grok") { throw error }
            return fallback
        }
    }

    private func grokCLIUsage() async -> Result<QuotaSourceSnapshot, QuotaSourceError> {
        let local = local
        return await withCheckedContinuation { continuation in
            // Waits for a process: not on a thread that async work shares.
            DispatchQueue.global(qos: .utility).async { continuation.resume(returning: local.grokCLIUsage()) }
        }
    }

    private func readGeminiCLI(_ base: URL) async throws -> Result<QuotaSourceSnapshot, QuotaSourceError> {
        let token = try local.geminiToken().get()
        let who = Data(#"{"metadata":{"ideType":"GEMINI_CLI","pluginType":"GEMINI"}}"#.utf8)
        let account = try await asLogin("gemini") { try await get(base, "/v1internal:loadCodeAssist", key: token, body: who) }
        let project = QuotaSourceParser.geminiProject(account)
        let body = try JSONSerialization.data(withJSONObject: project.id.map { ["project": $0] } ?? [:])
        do {
            let quota = try await get(base, "/v1internal:retrieveUserQuota", key: token, body: body)
            return try parsed(QuotaSourceParser.geminiQuota(quota, plan: project.plan, now: Date()))
        } catch QuotaSourceError.unauthorized {
            // The login was accepted a moment ago: it is the account that is not served.
            throw QuotaSourceError.geminiRetired
        }
    }

    private func parsed(_ snapshot: QuotaSourceSnapshot?) throws -> Result<QuotaSourceSnapshot, QuotaSourceError> {
        guard let snapshot, !snapshot.isEmpty else { throw QuotaSourceError.unsupported }
        return .success(snapshot)
    }

    // MARK: Relay

    /// Tries the known back end, then the others. Only "not this back end"
    /// moves on to the next: after a time-out or a 429 another endpoint could
    /// answer with a number that means something else.
    private func readRelay(_ base: URL, key: String, known: QuotaRelayBackend?) async throws -> QuotaSourceSnapshot {
        let order = [known].compactMap { $0 } + QuotaRelayBackend.allCases.filter { $0 != known }
        var rejected = false
        for backend in order {
            do {
                if let snapshot = try await read(backend, base, key: key) { return snapshot }
            } catch QuotaSourceError.unauthorized {
                // An unknown path can also answer 401 or 403: ask the others first.
                rejected = true
            } catch QuotaSourceError.http(let code) where (400..<500).contains(code) {
                continue
            }
        }
        throw rejected ? QuotaSourceError.unauthorized : QuotaSourceError.unsupported
    }

    /// Nil: the site answered, but it does not run `backend`.
    private func read(_ backend: QuotaRelayBackend, _ base: URL, key: String) async throws -> QuotaSourceSnapshot? {
        switch backend {
        case .newAPI:
            let token = try await getRelay(base, "/api/usage/token/", key: key)
            // Checked before asking for the units, so another site gets one request.
            let raw = QuotaSourceParser.RelayUnits(rawPerUnit: 1, unit: .unknown)
            guard QuotaSourceParser.newAPI(token: token, units: raw, now: Date()) != nil else { return nil }
            // The amounts are raw numbers: without the units they mean nothing.
            guard let units = QuotaSourceParser.relayUnits(try await getRelay(base, "/api/status", key: nil)) else {
                throw QuotaSourceError.unsupported
            }
            return QuotaSourceParser.newAPI(token: token, units: units, now: Date())
        case .sub2API:
            return QuotaSourceParser.sub2API(try await getRelay(base, "/v1/usage", key: key), now: Date())
        case .oneAPI:
            let subscription = try await getRelay(base, "/v1/dashboard/billing/subscription", key: key)
            guard QuotaSourceParser.object(subscription)?["hard_limit_usd"] != nil else { return nil }
            let usage = try await getRelay(base, "/v1/dashboard/billing/usage", key: key)
            let status = try? await getRelay(base, "/api/status", key: nil)
            return QuotaSourceParser.oneAPI(subscription: subscription, usage: usage,
                                            units: status.flatMap(QuotaSourceParser.relayUnits), now: Date())
        }
    }

    // MARK: Request

    private static func header(_ style: QuotaSourceOptions.KeyHeader, _ key: String) -> (String, String) {
        switch style {
        case .bearer: return ("Authorization", "Bearer \(key)")
        case .xAPIKey: return ("x-api-key", key)
        case .apiKey: return ("api-key", key)
        }
    }

    /// `key` nil: a public endpoint, asked without the key, or one that wants it
    /// in a header of its own (`headers`). With a `body` (JSON) it is a POST.
    private func get(_ base: URL, _ path: String, key: String?, headers: [(String, String)] = [], body: Data? = nil) async throws -> Data {
        guard let url = QuotaSourceAddress.join(base, path) else { throw QuotaSourceError.unsupported }
        return try await send(url, headers: (key.map { [Self.header(.bearer, $0)] } ?? []) + headers, body: body)
    }

    /// The same for a relay, whose address is taken as it is: a site may well
    /// serve "/api/api/…".
    private func getRelay(_ base: URL, _ path: String, key: String?) async throws -> Data {
        guard let url = URL(string: base.absoluteString + path) else { throw QuotaSourceError.unsupported }
        return try await send(url, headers: key.map { [Self.header(.bearer, $0)] } ?? [])
    }

    private func send(_ url: URL, headers: [(String, String)], body: Data? = nil) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("kxisland", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw QuotaSourceError.unsupported }
        switch http.statusCode {
        case 200..<300: break
        case 300..<400: throw QuotaSourceError.redirected
        case 401, 403: throw QuotaSourceError.unauthorized
        case 429:
            throw QuotaSourceError.rateLimited(retryAfter: http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init))
        default: throw QuotaSourceError.http(http.statusCode)
        }
        guard data.count <= Self.maxBytes else { throw QuotaSourceError.unsupported }
        return data
    }

    /// A redirect is followed only within the same scheme, host and port: the key
    /// may be in any header, and all of them go along.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let from = task.originalRequest, let source = from.url, let target = request.url,
              QuotaSourceAddress.sameOrigin(source, target) else { return completionHandler(nil) }
        var request = request
        request.setValue(from.value(forHTTPHeaderField: "Authorization"), forHTTPHeaderField: "Authorization")
        completionHandler(request)
    }
}
