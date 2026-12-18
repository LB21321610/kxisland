//
//  PhoneCompanionProtocol.swift
//  boringNotch
//
//  kxisland: the phone second screen's pairing and encryption (default tier,
//  no certificates). Foundation + CryptoKit only, so it can be tested with
//  `swiftc` on its own; the page's JS (`phone-companion.js`) does the same
//  steps with the bundled noble library and must give the same bytes.
//
//  - Pairing secret S: 15 random bytes (120 bits). In the QR code as
//    base64url after `#p=` (the fragment never reaches the server); as a
//    24-letter base32 code for typing.
//  - Device key K: 32 random bytes made by the Mac when the user allows the
//    phone, sent once inside the encrypted 'paired' message. It is not
//    derived from S, so S (left in the Home Screen bookmark, Safari history
//    or a photo of the QR code) plus a recorded later hello does not give K.
//    Phones paired before 2026-12-18 keep K = HKDF-SHA256(S, salt "", info
//    "kxisland-phone-device-v1|" + deviceID) until they are added again.
//  - Every connection: hello {nonceC} → challenge {nonceS} → proof
//    HMAC(key, "c" + nonceC + nonceS) → server proof HMAC(key, "s" + ...).
//    key = S while pairing, K afterwards.
//  - Session keys: HKDF(key, salt nonceC + nonceS, info "...-c2s-v1" / "...-s2c-v1").
//    4-digit check code from the same HKDF ("...-check-v1").
//  - Messages: ChaCha20-Poly1305, nonce = 4 zero bytes + 8-byte big-endian
//    counter, one counter per direction, never sent: a replayed, dropped or
//    reordered message fails to open and the connection is closed.
//

import CryptoKit
import Foundation

enum PhoneCompanionCrypto {
    static let pairingSecretLength = 15
    static let nonceLength = 32
    static let deviceIDLength = 16

    static let c2sInfo = "kxisland-phone-c2s-v1"
    static let s2cInfo = "kxisland-phone-s2c-v1"
    static let checkInfo = "kxisland-phone-check-v1"

    static func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed")
        return Data(bytes)
    }

    static let deviceKeyLength = 32

    /// A new phone's long-term key (see the top of the file).
    static func newDeviceKey() -> Data {
        randomBytes(deviceKeyLength)
    }

    static func clientProof(key: Data, nonceC: Data, nonceS: Data) -> Data {
        hmac(key, Data("c".utf8) + nonceC + nonceS)
    }

    static func serverProof(key: Data, nonceC: Data, nonceS: Data) -> Data {
        hmac(key, Data("s".utf8) + nonceC + nonceS)
    }

    static func sessionKeys(key: Data, nonceC: Data, nonceS: Data) -> (c2s: Data, s2c: Data) {
        let salt = nonceC + nonceS
        return (hkdf(key, salt: salt, info: Data(c2sInfo.utf8), count: 32),
                hkdf(key, salt: salt, info: Data(s2cInfo.utf8), count: 32))
    }

    /// Four digits both sides show while the Mac asks to allow the phone.
    static func checkCode(key: Data, nonceC: Data, nonceS: Data) -> String {
        let bytes = [UInt8](hkdf(key, salt: nonceC + nonceS, info: Data(checkInfo.utf8), count: 4))
        let value = (UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3])) % 10_000
        return String(format: "%04u", value)
    }

    /// Constant-time comparison (proofs).
    static func equal(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for (x, y) in zip(a, b) { diff |= x ^ y }
        return diff == 0
    }

    static func hkdf(_ ikm: Data, salt: Data, info: Data, count: Int) -> Data {
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: ikm), salt: salt, info: info, outputByteCount: count)
        return key.withUnsafeBytes { Data($0) }
    }

    static func hmac(_ key: Data, _ message: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key)))
    }
}

/// One direction of an encrypted connection.
struct PhoneCompanionCipher {
    private let key: SymmetricKey
    private(set) var counter: UInt64 = 0

    init(key: Data) {
        self.key = SymmetricKey(data: key)
    }

    static func nonce(_ counter: UInt64) -> Data {
        var data = Data(repeating: 0, count: 4)
        withUnsafeBytes(of: counter.bigEndian) { data.append(contentsOf: $0) }
        return data
    }

    /// Ciphertext followed by the 16-byte tag.
    mutating func seal(_ plaintext: Data) throws -> Data {
        let nonce = try ChaChaPoly.Nonce(data: Self.nonce(counter))
        let box = try ChaChaPoly.seal(plaintext, using: key, nonce: nonce)
        counter += 1
        // A fresh Data: `ciphertext` is a slice of the combined box (index 12 up).
        var out = Data(box.ciphertext)
        out.append(box.tag)
        return out
    }

    /// Opens the next message; any failure means the connection must close.
    mutating func open(_ message: Data) throws -> Data {
        guard message.count >= 16 else { throw CryptoKitError.authenticationFailure }
        let nonce = try ChaChaPoly.Nonce(data: Self.nonce(counter))
        let box = try ChaChaPoly.SealedBox(nonce: nonce, ciphertext: message.dropLast(16), tag: message.suffix(16))
        let plaintext = try ChaChaPoly.open(box, using: key)
        counter += 1
        return plaintext
    }
}

/// Message kinds inside the encryption (first plaintext byte).
enum PhoneCompanionMessageKind: UInt8 {
    case json = 1
    /// 16 ASCII bytes of cover ID, then the JPEG.
    case cover = 2
}

// MARK: - Encodings

enum PhoneCompanionEncoding {
    static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func fromBase64url(_ text: String) -> Data? {
        guard text.unicodeScalars.allSatisfy({ ("A"..."Z").contains($0) || ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" || $0 == "_" }) else { return nil }
        var base = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base.count % 4 != 0 { base += "=" }
        return Data(base64Encoded: base)
    }

    private static let base32Alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    /// RFC 4648 base32 without padding (15 bytes → 24 letters).
    static func base32(_ data: Data) -> String {
        var output = ""
        var buffer: UInt32 = 0
        var bits = 0
        for byte in data {
            buffer = (buffer << 8) | UInt32(byte)
            bits += 8
            while bits >= 5 {
                output.append(base32Alphabet[Int((buffer >> UInt32(bits - 5)) & 31)])
                bits -= 5
            }
        }
        if bits > 0 { output.append(base32Alphabet[Int((buffer << UInt32(5 - bits)) & 31)]) }
        return output
    }

    /// Accepts lower case, spaces and dashes; 0/1/8 typed for O/I/B.
    static func fromBase32(_ text: String) -> Data? {
        var output = Data()
        var buffer: UInt32 = 0
        var bits = 0
        for char in text.uppercased() {
            if char == " " || char == "-" { continue }
            let fixed: Character = char == "0" ? "O" : char == "1" ? "I" : char == "8" ? "B" : char
            guard let index = base32Alphabet.firstIndex(of: fixed) else { return nil }
            buffer = (buffer << 5) | UInt32(index)
            bits += 5
            if bits >= 8 {
                output.append(UInt8((buffer >> UInt32(bits - 8)) & 0xFF))
                bits -= 8
            }
        }
        return output
    }

    /// "ABCD-EFGH-…" for showing.
    static func grouped(_ code: String) -> String {
        stride(from: 0, to: code.count, by: 4).map { start in
            let begin = code.index(code.startIndex, offsetBy: start)
            let end = code.index(begin, offsetBy: min(4, code.count - start))
            return String(code[begin..<end])
        }.joined(separator: "-")
    }
}

// MARK: - Who may connect

enum PhoneCompanionAccess {
    /// A local network the Mac is on (Wi-Fi / Ethernet interfaces only).
    struct Network: Equatable {
        let address: [UInt8]
        let mask: [UInt8]

        func contains(_ bytes: [UInt8]) -> Bool {
            guard bytes.count == address.count, mask.count == address.count else { return false }
            for i in 0..<bytes.count where bytes[i] & mask[i] != address[i] & mask[i] { return false }
            return true
        }
    }

    /// Loopback, private / link-local / ULA ranges, or an address on one of
    /// the Mac's own networks (a phone can come over a public IPv6 prefix).
    static func isAllowedPeer(_ raw: [UInt8], localNetworks: [Network]) -> Bool {
        var bytes = raw
        // IPv4-mapped IPv6 (::ffff:a.b.c.d).
        if bytes.count == 16, bytes[0..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xFF, bytes[11] == 0xFF {
            bytes = Array(bytes[12..<16])
        }
        if bytes.count == 4 {
            switch (bytes[0], bytes[1]) {
            case (127, _), (10, _), (192, 168), (169, 254): return true
            case (172, 16...31): return true
            default: break
            }
        } else if bytes.count == 16 {
            if bytes == [UInt8](repeating: 0, count: 15) + [1] { return true } // ::1
            if bytes[0] & 0xFE == 0xFC { return true } // fc00::/7
            if bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80 { return true } // fe80::/10
        } else {
            return false
        }
        return localNetworks.contains { $0.contains(bytes) }
    }

    /// The host part of a Host / Origin value, lower case, without port or brackets.
    static func hostAndPort(_ value: String) -> (host: String, port: Int?)? {
        let text = value.trimmingCharacters(in: .whitespaces).lowercased()
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("[") {
            guard let close = text.firstIndex(of: "]") else { return nil }
            let host = String(text[text.index(after: text.startIndex)..<close])
            let rest = text[text.index(after: close)...]
            if rest.isEmpty { return (host, nil) }
            guard rest.hasPrefix(":"), let port = Int(rest.dropFirst()) else { return nil }
            return (host, port)
        }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        switch parts.count {
        case 1: return (text, nil)
        case 2:
            guard let port = Int(parts[1]) else { return nil }
            return (String(parts[0]), port)
        default:
            return (text, nil) // bare IPv6 without brackets: not a valid Host, the name check rejects it
        }
    }

    /// DNS-rebinding guard: the Host header must name this Mac.
    static func isAllowedHost(_ header: String?, allowedHosts: Set<String>, port: Int) -> Bool {
        guard let header, let parsed = hostAndPort(header) else { return false }
        if let given = parsed.port, given != port { return false }
        return allowedHosts.contains(parsed.host)
    }

    /// The WebSocket's Origin must be our own page (http://<allowed host>:<port>).
    static func isAllowedOrigin(_ origin: String?, allowedHosts: Set<String>, port: Int) -> Bool {
        guard let origin, origin.lowercased().hasPrefix("http://") else { return false }
        return isAllowedHost(String(origin.dropFirst("http://".count)), allowedHosts: allowedHosts, port: port)
    }
}

// MARK: - Limits

/// Handshake failures: 5 in a row from one address locks it for 5 minutes;
/// 10 failures in all while a pairing code is open cancels the code.
struct PhoneCompanionFailureLimiter {
    static let perAddressLimit = 5
    static let lockDuration: TimeInterval = 5 * 60
    static let pairingLimit = 10

    private var failures: [String: (count: Int, lockedUntil: Date?)] = [:]
    private(set) var pairingFailures = 0

    func isLocked(_ address: String, now: Date) -> Bool {
        guard let until = failures[address]?.lockedUntil else { return false }
        return now < until
    }

    /// Returns true when the pairing code must be cancelled.
    mutating func recordFailure(_ address: String, pairing: Bool, now: Date) -> Bool {
        var entry = failures[address] ?? (0, nil)
        if let until = entry.lockedUntil, now >= until { entry = (0, nil) }
        entry.count += 1
        if entry.count >= Self.perAddressLimit {
            entry.lockedUntil = now.addingTimeInterval(Self.lockDuration)
            entry.count = 0
        }
        failures[address] = entry
        guard pairing else { return false }
        pairingFailures += 1
        return pairingFailures >= Self.pairingLimit
    }

    mutating func recordSuccess(_ address: String) {
        failures[address] = nil
    }

    mutating func resetPairing() {
        pairingFailures = 0
    }
}

/// Commands from the phone: a fixed list, at most 5 a second per connection,
/// quota refresh at most once a minute.
enum PhoneCompanionCommand: String, CaseIterable {
    case musicPrevious = "music.previous"
    case musicPlayPause = "music.playPause"
    case musicNext = "music.next"
    case quotaRefresh = "quota.refresh"
}

struct PhoneCompanionCommandLimiter {
    static let perSecond = 5
    static let quotaInterval: TimeInterval = 60

    private var recent: [Date] = []

    enum Verdict: Equatable { case run, dropped }

    mutating func check(_ command: PhoneCompanionCommand, now: Date, lastQuotaRefresh: inout Date?) -> Verdict {
        recent.removeAll { now.timeIntervalSince($0) >= 1 }
        guard recent.count < Self.perSecond else { return .dropped }
        recent.append(now)
        if command == .quotaRefresh {
            if let last = lastQuotaRefresh, now.timeIntervalSince(last) < Self.quotaInterval { return .dropped }
            lastQuotaRefresh = now
        }
        return .run
    }
}
