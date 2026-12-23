//
//  KeychainPrompts.swift
//  boringNotch
//
//  kxisland: a build without a certificate (ad-hoc signed or unsigned, such as
//  a test copy) never makes macOS ask about the Keychain. Each such build is a
//  new program to macOS, so it is asked about at every launch; test copies quit
//  with that dialog open left requests behind that the system's Keychain
//  service retried forever, and every Keychain read on the Mac took seconds
//  until a restart (2026-12-23).
//

import Foundation
import Security

enum KeychainPrompts {
    /// Whether macOS may show Keychain dialogs for this app. Decided once from
    /// the running app's own signature; true when that cannot be read, so a
    /// release never loses its dialogs.
    static let areAllowed: Bool = {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let info = info as? [String: Any] else { return true }
        let certificates = info[kSecCodeInfoCertificates as String] as? [Any] ?? []
        return !certificates.isEmpty
    }()

    /// Call at launch, before anything reads the Keychain. Reads and writes
    /// that would need a dialog then fail instead (process-wide switch, see
    /// `ClaudeQuotaAccountFetcher.withKeychainInteraction`).
    static func applyAtLaunch() {
        guard !areAllowed else { return }
        SecKeychainSetUserInteractionAllowed(false)
        ClaudeIslandModel.logger.notice("keychain: no signing certificate, dialogs are off")
    }
}
