//
//  FantasyClient.swift
//  boringNotch
//
//  kxisland: the only file that talks to ESPN's fantasy servers. Not a public
//  interface: it may change at any time.
//
//  It can only read. Every request is made in `request`, which knows GET, no
//  body and two hosts; the session goes to one of them, and redirects are
//  refused so that it stays there. Nothing is logged here: the addresses hold
//  the user's ID.
//

import Foundation

enum FantasyClient {
    private static let leagueHost = "lm-api-reads.fantasy.espn.com"
    private static let fanHost = "fan.api.espn.com"
    /// Only this round's matchups: a whole season with players is 2 MB.
    private static let currentRound = #"{"schedule":{"filterCurrentMatchupPeriod":{"value":true}}}"#

    #if FANTASY_TESTS
    /// Answers in place of the network (see tools/dev/fantasy-tests).
    static var testProtocols: [AnyClass] = []
    #endif

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpAdditionalHeaders = ["User-Agent": "sports-scores/1.0", "Accept": "application/json", "Accept-Language": "en"]
        #if FANTASY_TESTS
        configuration.protocolClasses = testProtocols
        #endif
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()

    // MARK: Reading

    /// The user's basketball leagues, newest season of each. An account with none gives an empty list.
    static func leagues(swid: String) async -> Result<[FantasyLeagueRef], FantasyError> {
        // It becomes part of the address: nothing but an ID may.
        let id = FantasyParser.bareSWID(swid)
        guard !id.isEmpty, id.unicodeScalars.allSatisfy({ $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil || $0 == "-") }) else {
            return .failure(.refused)
        }
        let request = request(fanHost, "/apis/v2/fans/%7B\(id)%7D", [("displayHiddenPrefs", "true"), ("context", "fantasy")])
        let result = await get(request) { try FantasyParser.leagues($0) }
        // ESPN's way of saying that the account has none.
        return result == .failure(.notFound) ? .success([]) : result
    }

    /// Teams and this round's matchups.
    static func board(_ league: FantasyLeagueRef, _ credentials: FantasyCredentials) async -> Result<FantasyBoard, FantasyError> {
        let views = ["mMatchupScore", "mTeam", "mStatus", "mSettings"].map { ("view", $0) }
        return await get(request(leagueHost, path(league), views, filter: currentRound, session: credentials)) {
            try FantasyParser.board($0, league: league, swid: credentials.swid)
        }
    }

    /// Every team's players, by team ID. Large: only when someone looks.
    static func rosters(_ league: FantasyLeagueRef, day: Int, _ credentials: FantasyCredentials) async -> Result<[Int: FantasyRoster], FantasyError> {
        let items = [("view", "mMatchupScore"), ("view", "mMatchup"), ("scoringPeriodId", String(day))]
        return await get(request(leagueHost, path(league), items, filter: currentRound, session: credentials)) {
            try FantasyParser.rosters($0, day: day)
        }
    }

    /// When each NBA game of the season starts. Public, asked for without the session.
    static func gameStarts(season: Int) async -> Result<[Date], FantasyError> {
        await get(request(leagueHost, "/apis/v3/games/fba/seasons/\(season)", [("view", "proTeamSchedules_wl")])) {
            try FantasyParser.gameStarts($0)
        }
    }

    private static func path(_ league: FantasyLeagueRef) -> String {
        "/apis/v3/games/fba/seasons/\(league.season)/segments/0/leagues/\(league.leagueID)"
    }

    // MARK: Requests

    /// The only place that makes a request. Nil: not one this app may send.
    /// `path` is already percent-encoded.
    private static func request(
        _ host: String, _ path: String, _ items: [(String, String)], filter: String? = nil, session: FantasyCredentials? = nil
    ) -> URLRequest? {
        guard host == leagueHost || host == fanHost, session == nil || host == leagueHost else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.percentEncodedPath = path
        components.queryItems = items.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = components.url, url.scheme == "https", url.host == host else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        if let filter { request.setValue(filter, forHTTPHeaderField: "x-fantasy-filter") }
        if let session { request.setValue("espn_s2=\(session.espnS2)", forHTTPHeaderField: "Cookie") }
        return request
    }

    #if FANTASY_TESTS
    static func testRequest(_ host: String, session: FantasyCredentials?) -> URLRequest? { request(host, "/x", [], session: session) }
    #endif

    /// Runs off the main thread, reading included.
    private static func get<Value: Sendable>(_ request: URLRequest?, _ read: @Sendable (Data) throws -> Value) async -> Result<Value, FantasyError> {
        guard let request else { return .failure(.network) }
        do {
            let (data, response) = try await session.data(for: request)
            switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200: return .success(try read(data))
            case 401, 403: return .failure(.refused)
            case 404: return .failure(.notFound)
            case let code: return .failure(.http(code))
            }
        } catch let error as FantasyError {
            return .failure(error)
        } catch let error as URLError where error.code == .notConnectedToInternet {
            return .failure(.offline)
        } catch let error as URLError where error.code == .cancelled {
            return .failure(.cancelled)
        } catch {
            return .failure(.network)
        }
    }

    /// A redirect is an answer like any other (an error): following it could
    /// take the session to another host.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
