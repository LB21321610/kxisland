//
//  SportsExtras.swift
//  boringNotch
//
//  kxisland: whether the sealed rules (SportsLinkPack.swift) are open on this
//  Mac. The password is typed into the search field of Settings; typed again,
//  it closes them. It is kept in the Keychain, never in iCloud, so an update
//  that brings newer rules under the same password opens them by itself. The
//  Keychain can take long to answer (a dialog of another read holds it up), so
//  what is typed never waits for it.
//

import Foundation
import Security

@MainActor
final class SportsExtras: ObservableObject {
    static let shared = SportsExtras()

    @Published private(set) var pack: SportsLinkPack?
    /// The password could not be kept: the rules are closed again after a restart.
    @Published private(set) var isNotKept = false
    /// A password is being tried: Return pressed twice must not open and close.
    private var isBusy = false
    /// The user opened or closed them by hand: a stored password read later has no say.
    private var isDecided = false

    private init() {}

    /// Shorter searches are never tried as a password.
    nonisolated static let shortest = 12
    /// Closed by hand. They stay closed even when the Keychain kept the password.
    private static let closedKey = "kxisland.sports.extraClosed"

    func start() {
        Task {
            guard !UserDefaults.standard.bool(forKey: Self.closedKey) else {
                await SportsExtrasKeychain.delete()
                return
            }
            guard let password = await SportsExtrasKeychain.load(), let opened = await Self.open(password), !isDecided else { return }
            pack = opened
        }
    }

    func text(_ key: String) -> String { pack?.text(key, language: AppLanguage.current.rawValue) ?? "" }

    /// True when the text was the password. Anything else does nothing at all.
    func submit(_ text: String) async -> Bool {
        let password = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard password.count >= Self.shortest, !isBusy else { return false }
        isBusy = true
        defer { isBusy = false }
        // As the user saw it on pressing Return: the stored password may open them meanwhile.
        let closes = pack != nil
        guard let opened = await Self.open(password) else { return false }
        isDecided = true
        isNotKept = false
        pack = closes ? nil : opened
        UserDefaults.standard.set(closes, forKey: Self.closedKey)
        Task {
            if closes {
                await SportsExtrasKeychain.delete()
            } else {
                let isKept = await SportsExtrasKeychain.save(password)
                isNotKept = !isKept && pack != nil
            }
        }
        return true
    }

    nonisolated private static func open(_ password: String) async -> SportsLinkPack? {
        await Task.detached(priority: .userInitiated) {
            guard let url = Bundle.main.url(forResource: "sports-extra", withExtension: "dat"),
                  let sealed = try? Data(contentsOf: url) else { return nil }
            return SportsLinkPack.open(sealed, password: password)
        }.value
    }
}

/// One Keychain item of its own. Never asks the user anything.
private enum SportsExtrasKeychain {
    /// Every call runs here, in order: it may have to wait for a dialog of
    /// another read (see `withKeychainInteraction`).
    private static let queue = DispatchQueue(label: "kxisland.sports-keychain", qos: .userInitiated)

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         // A build that never shows Keychain dialogs has its own item (see QuotaSourceKeychain).
         kSecAttrService as String: KeychainPrompts.areAllowed ? "kxisland.sports.extra" : "kxisland.sports.extra.adhoc",
         kSecAttrAccount as String: "extra",
         kSecAttrSynchronizable as String: false]
    }

    static func load() async -> String? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: read()) }
        }
    }

    /// True only when the next launch can read it.
    static func save(_ password: String) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                remove()
                var item = query
                item[kSecValueData as String] = Data(password.utf8)
                let status = ClaudeQuotaAccountFetcher.withKeychainInteraction(allowed: false) { SecItemAdd(item as CFDictionary, nil) }
                if status != errSecSuccess { ClaudeIslandModel.logger.error("sports: keychain write status \(status, privacy: .public)") }
                continuation.resume(returning: read() == password)
            }
        }
    }

    static func delete() async {
        await withCheckedContinuation { continuation in
            queue.async {
                remove()
                continuation.resume()
            }
        }
    }

    private static func read() -> String? {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = ClaudeQuotaAccountFetcher.withKeychainInteraction(allowed: false) {
            SecItemCopyMatching(search as CFDictionary, &result)
        }
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func remove() {
        let status = ClaudeQuotaAccountFetcher.withKeychainInteraction(allowed: false) { SecItemDelete(query as CFDictionary) }
        if status != errSecSuccess, status != errSecItemNotFound {
            ClaudeIslandModel.logger.error("sports: keychain delete status \(status, privacy: .public)")
        }
    }
}
