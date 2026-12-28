//
//  FantasyKeychain.swift
//  boringNotch
//
//  kxisland: the ESPN session, in one Keychain item of its own and nowhere
//  else. Stays on this Mac (never iCloud).
//

import Foundation
import Security

enum FantasyKeychain {
    enum Stored: Sendable {
        case nothing
        case session(FantasyCredentials)
        /// The item is there but could not be read. Never deleted for that.
        case unreadable
    }

    /// A build that never shows Keychain dialogs has its own item (see QuotaSourceKeychain).
    static let service = KeychainPrompts.areAllowed ? "kxisland.fantasy.espn" : "kxisland.fantasy.espn.adhoc"
    /// What Keychain Access lists it as; the settings name it when it could not be removed.
    static let label = "kxisland ESPN Fantasy"

    /// Every call runs here, in order: macOS may ask the user, and the call
    /// does not return until they answer.
    private static let queue = DispatchQueue(label: "kxisland.fantasy-keychain", qos: .userInitiated)

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "session",
         kSecAttrSynchronizable as String: false]
    }

    static func load(allowPrompt: Bool) async -> Stored {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: read(allowPrompt: allowPrompt)) }
        }
    }

    /// True only when the next launch can read it, silently: macOS also reports
    /// success for changing an item of another build that this one may not read.
    static func save(_ credentials: FantasyCredentials) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                var isSaved = write(credentials) && isReadable(credentials)
                // An item of this build's own takes the place of the other one, where macOS allows it.
                if !isSaved, ClaudeQuotaAccountFetcher.withKeychainInteraction(allowed: true, remove) == errSecSuccess {
                    isSaved = write(credentials) && isReadable(credentials)
                }
                continuation.resume(returning: isSaved)
            }
        }
    }

    private static func isReadable(_ credentials: FantasyCredentials) -> Bool {
        if case let .session(stored) = read(allowPrompt: false) { return stored == credentials }
        return false
    }

    static func delete() async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                let status = ClaudeQuotaAccountFetcher.withKeychainInteraction(allowed: true, remove)
                if status != errSecSuccess {
                    ClaudeIslandModel.logger.error("fantasy: keychain delete status \(status, privacy: .public)")
                }
                continuation.resume(returning: status == errSecSuccess)
            }
        }
    }

    private static func read(allowPrompt: Bool) -> Stored {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = ClaudeQuotaAccountFetcher.withKeychainInteraction(allowed: allowPrompt) {
            SecItemCopyMatching(search as CFDictionary, &result)
        }
        if status == errSecItemNotFound { return .nothing }
        guard status == errSecSuccess, let data = result as? Data,
              let credentials = try? JSONDecoder().decode(FantasyCredentials.self, from: data) else {
            ClaudeIslandModel.logger.notice("fantasy: keychain read status \(status, privacy: .public)")
            return .unreadable
        }
        return .session(credentials)
    }

    private static func write(_ credentials: FantasyCredentials) -> Bool {
        guard let data = try? JSONEncoder().encode(credentials) else { return false }
        let status: OSStatus = ClaudeQuotaAccountFetcher.withKeychainInteraction(allowed: true) {
            let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            guard status == errSecItemNotFound else { return status }
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = label
            return SecItemAdd(item as CFDictionary, nil)
        }
        if status != errSecSuccess {
            ClaudeIslandModel.logger.error("fantasy: keychain write status \(status, privacy: .public)")
        }
        return status == errSecSuccess
    }

    /// Success also when there was nothing to remove.
    private static func remove() -> OSStatus {
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecItemNotFound ? errSecSuccess : status
    }
}
