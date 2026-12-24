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
    func read(kind: QuotaSourceKind, base: URL, key: String, backend: QuotaRelayBackend? = nil) async -> Result<QuotaSourceSnapshot, QuotaSourceError> {
        do {
            switch kind {
            case .relay:
                return .success(try await readRelay(base, key: key, known: backend))
            case .deepSeek:
                return try parsed(QuotaSourceParser.deepSeek(try await get(base, "/user/balance", key: key), now: Date()))
            case .moonshotCN, .moonshotGlobal:
                let data = try await get(base, "/v1/users/me/balance", key: key)
                return try parsed(QuotaSourceParser.moonshot(data, currency: kind == .moonshotCN ? "CNY" : "USD", now: Date()))
            case .openRouter:
                let info = try await get(base, "/api/v1/key", key: key)
                let credits = try? await get(base, "/api/v1/credits", key: key)
                return try parsed(QuotaSourceParser.openRouter(key: info, credits: credits, now: Date()))
            case .zhipuCN, .zaiGlobal:
                return QuotaSourceParser.zhipu(try await get(base, "/api/monitor/usage/quota/limit", key: key), now: Date())
            }
        } catch let error as QuotaSourceError {
            return .failure(error)
        } catch {
            return .failure(.network(error.localizedDescription))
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
            let token = try await get(base, "/api/usage/token/", key: key)
            // Checked before asking for the units, so another site gets one request.
            let raw = QuotaSourceParser.RelayUnits(rawPerUnit: 1, unit: .unknown)
            guard QuotaSourceParser.newAPI(token: token, units: raw, now: Date()) != nil else { return nil }
            // The amounts are raw numbers: without the units they mean nothing.
            guard let units = QuotaSourceParser.relayUnits(try await get(base, "/api/status", key: nil)) else {
                throw QuotaSourceError.unsupported
            }
            return QuotaSourceParser.newAPI(token: token, units: units, now: Date())
        case .sub2API:
            return QuotaSourceParser.sub2API(try await get(base, "/v1/usage", key: key), now: Date())
        case .oneAPI:
            let subscription = try await get(base, "/v1/dashboard/billing/subscription", key: key)
            guard QuotaSourceParser.object(subscription)?["hard_limit_usd"] != nil else { return nil }
            let usage = try await get(base, "/v1/dashboard/billing/usage", key: key)
            let status = try? await get(base, "/api/status", key: nil)
            return QuotaSourceParser.oneAPI(subscription: subscription, usage: usage,
                                            units: status.flatMap(QuotaSourceParser.relayUnits), now: Date())
        }
    }

    // MARK: Request

    /// `key` nil: a public endpoint, asked without the key.
    private func get(_ base: URL, _ path: String, key: String?) async throws -> Data {
        guard let url = URL(string: base.absoluteString + path) else { throw QuotaSourceError.unsupported }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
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

    /// A redirect is followed only within the same scheme, host and port.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let from = task.originalRequest, let source = from.url, let target = request.url,
              QuotaSourceAddress.sameOrigin(source, target) else { return completionHandler(nil) }
        var request = request
        request.setValue(from.value(forHTTPHeaderField: "Authorization"), forHTTPHeaderField: "Authorization")
        completionHandler(request)
    }
}
