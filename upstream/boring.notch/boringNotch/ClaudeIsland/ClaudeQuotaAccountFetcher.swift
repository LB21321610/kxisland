//
//  ClaudeQuotaAccountFetcher.swift
//  boringNotch
//
//  kxisland: reads Claude plan usage straight from the account, the same data
//  Claude Code's /usage and claude.ai's usage page show, so the gauge works
//  without a terminal session.
//
//  Uses Claude Code's own login (Keychain item "Claude Code-credentials") and
//  the undocumented endpoint GET https://api.anthropic.com/api/oauth/usage.
//  The token is only sent to api.anthropic.com, never logged or stored. The
//  refresh token is never read or used here. Claude Code rewrites this item
//  whenever it renews the login, which takes away kxisland's Keychain access,
//  so the token is read through /usr/bin/security first (trusted by the item's
//  ACL). If neither read works, ClaudeCodeUsageProbe reads the usage through
//  Claude Code instead.
//

import Foundation
import OpenIslandCore
import Security

/// What happened on the last attempt to read usage from the account.
enum ClaudeQuotaAccountStatus: Equatable {
    case idle
    case ok
    /// macOS needs the user to allow Keychain access (only asked on "Refresh now").
    case needsKeychainAccess
    /// No Claude Code login in the Keychain.
    case notLoggedIn
    /// Token expired or rejected; Claude Code renews it the next time it runs.
    /// Shown when reading through Claude Code is off.
    case tokenExpired
    /// The Keychain could not be used; the usage was read through Claude Code.
    case viaClaudeCode
    /// The account endpoint was rate limited; the usage was read through Claude Code.
    case viaClaudeCodeRateLimited
    /// Claude Code is running in the background to read the usage.
    case readingViaClaudeCode
    /// Reading through Claude Code did not work; the reason is already localized.
    case claudeCodeFailed(String)
    case rateLimited
    case failed(String)

    var summary: String {
        switch self {
        case .idle: return String(localized: "Not checked yet")
        case .ok: return String(localized: "Connected")
        case .needsKeychainAccess: return String(localized: "Needs Keychain access: click Refresh now and allow")
        case .notLoggedIn: return String(localized: "No Claude Code login found")
        case .tokenExpired: return String(localized: "Login expired: open Claude Code once to renew it")
        case .viaClaudeCode: return String(localized: "Read through Claude Code (Keychain not available)")
        case .viaClaudeCodeRateLimited: return String(localized: "Read through Claude Code (account rate limited)")
        case .readingViaClaudeCode: return String(localized: "Reading usage through Claude Code…")
        case let .claudeCodeFailed(reason): return String(localized: "Could not read usage through Claude Code: \(reason)")
        case .rateLimited: return String(localized: "Rate limited, will retry later")
        case let .failed(reason): return String(localized: "Failed: \(reason)")
        }
    }
}

/// Claude Code's login ends soon: from 3 days before, like Claude Code's own notice.
enum ClaudeLoginExpiryNotice {
    static let lead: TimeInterval = 3 * 86_400

    static func text(expiresAt: Date?, now: Date) -> String? {
        guard let left = expiresAt?.timeIntervalSince(now), left > 0, left <= lead else { return nil }
        guard left > 86_400 else {
            return String(localized: "Claude Code login expires within 24 hours: run /login in Claude Code to renew")
        }
        return String(localized: "Claude Code login expires in \(Int((left / 86_400).rounded(.up))) days: run /login in Claude Code to renew")
    }
}

/// Paid usage beyond the plan ("extra usage"). Amounts are in dollars, or in
/// `currency` when it is another one (the endpoint sends its smallest unit:
/// cents). kxisland's own type: `ClaudeUsageSnapshot` belongs to
/// open-vibe-island and is left alone.
struct ClaudeExtraUsage: Equatable, Sendable {
    let isEnabled: Bool
    let usedDollars: Double?
    let limitDollars: Double?
    let utilization: Double?
    let currency: String?

    /// Used share of the monthly limit, 0–100.
    var usedPercentage: Double? {
        if let usedDollars, let limitDollars, limitDollars > 0 {
            return usedDollars / limitDollars * 100
        }
        return utilization
    }

    /// How many of the smallest unit make one of the currency (ISO 4217).
    /// NumberFormatter's decimals are for showing: none for forints, which do
    /// have a smaller unit.
    static func smallestUnits(in currency: String?) -> Double {
        switch currency?.uppercased() {
        case "BIF", "CLP", "DJF", "GNF", "ISK", "JPY", "KMF", "KRW", "PYG",
             "RWF", "UGX", "VND", "VUV", "XAF", "XOF", "XPF": return 1
        case "BHD", "IQD", "JOD", "KWD", "LYD", "OMR", "TND": return 1000
        default: return 100
        }
    }
}

/// One successful read of the usage endpoint.
struct ClaudeQuotaAccountUsage: Sendable {
    let snapshot: ClaudeUsageSnapshot
    let extra: ClaudeExtraUsage?
}

struct ClaudeQuotaAccountToken: Sendable {
    let accessToken: String
    let expiresAt: Date?
    /// The login's plan fields (`subscriptionType`, `rateLimitTier`), for the
    /// plan advisor. Not secret; the token itself is never logged or stored.
    var subscriptionType: String? = nil
    var rateLimitTier: String? = nil
    /// When the login itself ends and only /login helps (`expiresAt` is the
    /// token's, which Claude Code renews by itself).
    var loginExpiresAt: Date? = nil
    /// When Claude Code had last written the Keychain item as this was read.
    /// Another date now: a renewed login, or another account.
    var keychainModifiedAt: Date? = nil

    var plan: ClaudePlanDetection {
        ClaudePlanCatalog.detect(subscriptionType: subscriptionType, rateLimitTier: rateLimitTier)
    }

    func isUsable(at now: Date) -> Bool {
        guard let expiresAt else { return true }
        return expiresAt.timeIntervalSince(now) > 60
    }
}

enum ClaudeQuotaAccountFetcher {
    static let keychainService = "Claude Code-credentials"
    static let usageURL = URL(string: "https://api.anthropic.com/api/oauth/usage")!

    enum Failure: Error, Equatable {
        case needsKeychainAccess
        case notLoggedIn
        case tokenExpired
        case rateLimited
        case other(String)

        var status: ClaudeQuotaAccountStatus {
            switch self {
            case .needsKeychainAccess: return .needsKeychainAccess
            case .notLoggedIn: return .notLoggedIn
            case .tokenExpired: return .tokenExpired
            case .rateLimited: return .rateLimited
            case let .other(reason): return .failed(reason)
            }
        }
    }

    // MARK: Keychain

    /// Reads Claude Code's OAuth token: first through /usr/bin/security, which
    /// the item's ACL trusts (Claude Code itself reads and writes the item that
    /// way), so it keeps working without a dialog after Claude Code renews the
    /// login; if that fails, through the Keychain API as before. With
    /// `allowPrompt == false` macOS is not allowed to show its "allow access"
    /// dialog for the Keychain API read; that read fails instead. The tool is
    /// a program of its own, which that does not hold back: with the Keychain
    /// locked it would ask to unlock it, so it is then left out.
    static func readToken(allowPrompt: Bool) -> Result<ClaudeQuotaAccountToken, Failure> {
        guard (allowPrompt && KeychainPrompts.areAllowed) || isKeychainUnlocked() else {
            ClaudeIslandModel.logger.info("quota: keychain locked, security not used")
            return readTokenViaKeychainAPI(allowPrompt: allowPrompt)
        }
        switch readTokenViaSecurityTool() {
        case let .success(token):
            ClaudeIslandModel.logger.info("quota: token via security ok prompt=\(allowPrompt, privacy: .public)")
            return checkUsable(token)
        case .notFound:
            ClaudeIslandModel.logger.info("quota: token via security not found prompt=\(allowPrompt, privacy: .public)")
            return .failure(.notLoggedIn)
        case let .failed(reason):
            ClaudeIslandModel.logger.info("quota: token via security failed \(reason, privacy: .public) prompt=\(allowPrompt, privacy: .public)")
            return readTokenViaKeychainAPI(allowPrompt: allowPrompt)
        }
    }

    /// Whether the default (login) Keychain, where Claude Code keeps its login,
    /// is unlocked. Never shows a dialog.
    static func isKeychainUnlocked() -> Bool {
        var status: SecKeychainStatus = 0
        return SecKeychainGetStatus(nil, &status) == errSecSuccess && status & kSecUnlockStateStatus != 0
    }

    private enum SecurityToolResult {
        case success(ClaudeQuotaAccountToken)
        case notFound
        /// Exit code, timeout or unexpected output; never the output itself.
        case failed(String)
    }

    static let securityToolPath = "/usr/bin/security"
    private static let securityToolTimeout: TimeInterval = 5

    /// This user's login item, or any account's when there is none (an item
    /// left from an earlier user name must not be taken for the login).
    private static func readTokenViaSecurityTool() -> SecurityToolResult {
        let own = readTokenViaSecurityTool(matching: ["-a", ClaudeCodeLookup.keychainAccount()])
        guard case .notFound = own else { return own }
        return readTokenViaSecurityTool(matching: [])
    }

    /// `security find-generic-password -s <service> -w`, run directly (no
    /// shell). stdout is kept in memory only; stderr is discarded.
    private static func readTokenViaSecurityTool(matching account: [String]) -> SecurityToolResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: securityToolPath)
        #if DEBUG
        // Debug only: make this read fail (tests the Keychain API fallback).
        if UserDefaults.standard.bool(forKey: ClaudeQuotaSettings.debugSecurityToolFailsKey) {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/false")
        }
        #endif
        process.arguments = ["find-generic-password"] + account + ["-s", keychainService, "-w"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        // Read stdout while the process runs, so a full pipe cannot stall it.
        var output = Data()
        let drained = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            return .failed("launch")
        }
        DispatchQueue.global(qos: .utility).async {
            output = pipe.fileHandleForReading.readDataToEndOfFile()
            drained.signal()
        }
        if finished.wait(timeout: .now() + securityToolTimeout) == .timedOut {
            process.terminate()
            _ = finished.wait(timeout: .now() + 1)
            _ = drained.wait(timeout: .now() + 1)
            return .failed("timeout")
        }
        _ = drained.wait(timeout: .now() + 1)

        let code = process.terminationStatus
        if process.terminationReason == .exit, code == 44 { return .notFound }  // errSecItemNotFound
        guard process.terminationReason == .exit, code == 0 else { return .failed("exit \(code)") }
        let text = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let token = parseToken(Data(text.utf8)) else { return .failed("unexpected output") }
        return .success(token)
    }

    /// A healthy Keychain answers `isKeychainSlow`'s read in well under 0.1 s.
    private static let slowKeychainThreshold: TimeInterval = 1.5

    /// True when macOS's Keychain service answers so slowly that Claude Code
    /// gives up on its own login and says it is logged out. Times
    /// `security find-generic-password` without `-w`: it reads no secret, so no
    /// dialog can delay it. A new process each time, because only the first
    /// read of a process waits (later ones in kxisland answer at once).
    /// Blocks up to `securityToolTimeout`.
    static func isKeychainSlow() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: securityToolPath)
        process.arguments = ["find-generic-password", "-a", ClaudeCodeLookup.keychainAccount(), "-s", keychainService]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        let started = Date()
        do { try process.run() } catch { return false }
        if finished.wait(timeout: .now() + securityToolTimeout) == .timedOut { process.terminate() }
        let seconds = Date().timeIntervalSince(started)
        ClaudeIslandModel.logger.info("quota: keychain answered in \(String(format: "%.1f", seconds), privacy: .public)s")
        return seconds >= slowKeychainThreshold
    }

    /// The login item through the Keychain API, chosen like
    /// `readTokenViaSecurityTool` does.
    private static func copyLoginItem(returning key: CFString, allowPrompt: Bool) -> (status: OSStatus, item: CFTypeRef?) {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: ClaudeCodeLookup.keychainAccount(),
            key as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status: OSStatus = withKeychainInteraction(allowed: allowPrompt) {
            let own = SecItemCopyMatching(query as CFDictionary, &item)
            guard own == errSecItemNotFound else { return own }
            query[kSecAttrAccount as String] = nil
            return SecItemCopyMatching(query as CFDictionary, &item)
        }
        return (status, item)
    }

    private static func readTokenViaKeychainAPI(allowPrompt: Bool) -> Result<ClaudeQuotaAccountToken, Failure> {
        let (status, item) = copyLoginItem(returning: kSecReturnData, allowPrompt: allowPrompt)
        switch status {
        case errSecSuccess:
            break
        case errSecItemNotFound:
            return .failure(.notLoggedIn)
        case errSecInteractionNotAllowed, errSecAuthFailed, errSecUserCanceled:
            return .failure(.needsKeychainAccess)
        default:
            return .failure(.other("Keychain error \(status)"))
        }

        guard let data = item as? Data, let token = parseToken(data) else {
            return .failure(.notLoggedIn)
        }
        return checkUsable(token)
    }

    /// The item's secret is JSON: `claudeAiOauth.accessToken`,
    /// `claudeAiOauth.expiresAt` and `refreshTokenExpiresAt` (milliseconds) and
    /// the plan fields `subscriptionType` / `rateLimitTier`. Nil when it is not.
    private static func parseToken(_ data: Data) -> ClaudeQuotaAccountToken? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = object["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty else {
            return nil
        }
        func date(_ key: String) -> Date? {
            (oauth[key] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
        }
        return ClaudeQuotaAccountToken(
            accessToken: token, expiresAt: date("expiresAt"),
            subscriptionType: oauth["subscriptionType"] as? String,
            rateLimitTier: oauth["rateLimitTier"] as? String,
            loginExpiresAt: date("refreshTokenExpiresAt")
        )
    }

    private static func checkUsable(_ token: ClaudeQuotaAccountToken) -> Result<ClaudeQuotaAccountToken, Failure> {
        token.isUsable(at: Date()) ? .success(token) : .failure(.tokenExpired)
    }

    /// When Claude Code last wrote its login to the Keychain. Reads attributes
    /// only (no secret), never shows a dialog. Nil when there is no item.
    static func credentialsModificationDate() -> Date? {
        let (status, item) = copyLoginItem(returning: kSecReturnAttributes, allowPrompt: false)
        guard status == errSecSuccess, let attributes = item as? [String: Any] else { return nil }
        return attributes[kSecAttrModificationDate as String] as? Date
    }

    /// The login keychain's ACL dialogs ignore kSecUseAuthenticationUI, so the
    /// (deprecated, still working) process-wide switch is used for silent reads.
    private static let interactionLock = NSLock()

    static func withKeychainInteraction(allowed: Bool, _ body: () -> OSStatus) -> OSStatus {
        interactionLock.lock()
        defer { interactionLock.unlock() }
        // Off for the whole run in a build without a certificate: leave it off.
        guard !allowed, KeychainPrompts.areAllowed else { return body() }
        SecKeychainSetUserInteractionAllowed(false)
        defer { SecKeychainSetUserInteractionAllowed(true) }
        return body()
    }

    // MARK: Request

    /// No cache: `URLSession.shared` writes each request to Cache.db on disk,
    /// with its Authorization header, even when told not to read the cache.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    /// Takes the token that earlier versions left in Cache.db off the disk.
    /// All of the shared cache goes: removing only that entry leaves its bytes
    /// in the file. Runs at every launch, because the system does it in the
    /// background and nothing is removed if the app quits before that.
    static func removeCachedTokens() {
        URLCache.shared.removeAllCachedResponses()
    }

    static func fetchUsage(token: ClaudeQuotaAccountToken) async -> Result<ClaudeQuotaAccountUsage, Failure> {
        var request = URLRequest(url: usageURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Bearer \(token.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("kxisland", forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            return .failure(.other(error.localizedDescription))
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200:
            break
        case 401, 403:
            return .failure(.tokenExpired)
        case 429:
            return .failure(.rateLimited)
        default:
            return .failure(.other("HTTP \(code)"))
        }
        guard let usage = parse(data, fetchedAt: Date()) else {
            return .failure(.other("Unexpected response"))
        }
        return .success(usage)
    }

    /// `five_hour` / `seven_day` with `utilization` (0–100) and ISO `resets_at`,
    /// plus `extra_usage` (paid usage beyond the plan).
    static func parse(_ data: Data, fetchedAt: Date) -> ClaudeQuotaAccountUsage? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func window(_ key: String) -> ClaudeUsageWindow? {
            guard let window = object[key] as? [String: Any],
                  let value = (window["utilization"] as? NSNumber).flatMap({ UsageNumber.percentage($0.doubleValue) }) else { return nil }
            return ClaudeUsageWindow(usedPercentage: value, resetsAt: date(window["resets_at"]))
        }
        let snapshot = ClaudeUsageSnapshot(
            fiveHour: window("five_hour"),
            sevenDay: window("seven_day") ?? window("seven_day_oauth_apps"),
            cachedAt: fetchedAt
        )
        return ClaudeQuotaAccountUsage(snapshot: snapshot, extra: extraUsage(object["extra_usage"]))
    }

    /// `extra_usage`: `is_enabled`, `monthly_limit` and `used_credits` in the
    /// smallest unit of `currency` (cents), `utilization` (0–100). Nil when the
    /// field is missing.
    static func extraUsage(_ value: Any?) -> ClaudeExtraUsage? {
        guard let extra = value as? [String: Any] else { return nil }
        func number(_ key: String) -> Double? { (extra[key] as? NSNumber)?.doubleValue }
        let currency = extra["currency"] as? String
        let units = ClaudeExtraUsage.smallestUnits(in: currency)
        return ClaudeExtraUsage(
            isEnabled: (extra["is_enabled"] as? NSNumber)?.boolValue ?? false,
            usedDollars: number("used_credits").map { $0 / units },
            limitDollars: number("monthly_limit").map { $0 / units },
            utilization: number("utilization").flatMap(UsageNumber.percentage),
            currency: currency
        )
    }

    /// ISO 8601 with up to microsecond fractions ("2026-12-06T03:20:00.711968+00:00").
    private static func date(_ value: Any?) -> Date? {
        if let number = value as? NSNumber { return UsageNumber.date(secondsSince1970: number.doubleValue) }
        guard var text = value as? String else { return nil }
        // ISO8601DateFormatter only takes up to 3 fraction digits: drop the fraction.
        if let dot = text.firstIndex(of: "."),
           let end = text[dot...].firstIndex(where: { $0 == "+" || $0 == "-" || $0 == "Z" }) {
            text.removeSubrange(dot..<end)
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}
