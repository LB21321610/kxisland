//
//  PhoneCompanionModel.swift
//  boringNotch
//
//  kxisland: phone second screen, Mac side (first phase: clock, usage,
//  weather and music pages; default tier only). Off by default; while off
//  nothing listens. Settings > Phone.
//
//  - Pairing: "Add phone" makes a one-time 15-byte secret (5 minutes, single
//    use) shown as a QR code (`http://<name>.local:<port>/#p=<secret>`) and a
//    24-letter code. The phone proves it, then the Mac asks (a small window
//    with a 4-digit check code); only after "Allow", and once the phone was
//    sent its new random key, is the device kept.
//  - Device keys in one Keychain item (`kxisland.phoneCompanion` /
//    `deviceKeys`); names and times in UserDefaults. Unused for 30 days: removed.
//    A Keychain that cannot be read (still locked after login, access
//    refused) removes nothing: the list is kept, nothing is written, and
//    phones are asked to try again later.
//  - Snapshot (PhoneSnapshot) built from the existing models, at most once a
//    second, only sent when it changed (music position changes alone are not
//    sent: the phone counts on by itself). Cover: 600 × 600 JPEG, ID = first
//    16 hex digits of its SHA-256.
//  - Commands: music previous / play-pause / next call MusicManager; quota
//    refresh calls the usage model's reload (not "user initiated", so its own
//    limits still apply and no Keychain prompt can appear while nobody is at
//    the Mac).
//

import AppKit
import Combine
import CoreImage
import CryptoKit
import Foundation
import SwiftUI

enum PhoneCompanionSettings {
    static let enabledKey = "kxisland.phone.enabled"
    static let portKey = "kxisland.phone.port"
    static let pagesKey = "kxisland.phone.pages"
    static let fixedPageKey = "kxisland.phone.fixedPage"
    static let rotateSecondsKey = "kxisland.phone.rotateSeconds"
    static let devicesKey = "kxisland.phone.devices"
    static let quotaValueKey = "kxisland.phone.quotaValue"

    static let defaultPort = 52830
    static let rotateChoices = [0, 10, 15, 30, 60]
    static let pairingLifetime: TimeInterval = 5 * 60
    static let deviceExpiry: TimeInterval = 30 * 24 * 3600

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    static var port: Int {
        let value = UserDefaults.standard.integer(forKey: portKey)
        return (1024...65535).contains(value) ? value : defaultPort
    }

    /// Shown pages in order; every known page at most once, never empty.
    static var pages: [String] {
        guard let text = UserDefaults.standard.string(forKey: pagesKey) else { return PhoneSnapshot.allPages }
        var seen = Set<String>()
        let pages = text.split(separator: ",").map(String.init).filter { PhoneSnapshot.allPages.contains($0) && seen.insert($0).inserted }
        return pages.isEmpty ? PhoneSnapshot.allPages : pages
    }

    /// Every page, shown ones first (in their order), then hidden ones.
    static var pageOrder: [String] {
        let shown = pages
        return shown + PhoneSnapshot.allPages.filter { !shown.contains($0) }
    }

    static var fixedPage: String {
        let value = UserDefaults.standard.string(forKey: fixedPageKey) ?? "clock"
        return pages.contains(value) ? value : pages[0]
    }

    static var rotateSeconds: Int {
        let value = UserDefaults.standard.integer(forKey: rotateSecondsKey)
        return rotateChoices.contains(value) ? value : 0
    }

    /// Used or remaining on the phone (its own choice; default like the notch's).
    static var quotaValue: ClaudeQuotaValueChoice {
        UserDefaults.standard.string(forKey: quotaValueKey).flatMap(ClaudeQuotaValueChoice.init(rawValue:)) ?? .used
    }

    static let allKeys = [enabledKey, portKey, pagesKey, fixedPageKey, rotateSecondsKey, quotaValueKey]
}

struct PhoneCompanionDevice: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var pairedAt: Date
    var lastSeen: Date?

    func isExpired(now: Date) -> Bool {
        now.timeIntervalSince(lastSeen ?? pairedAt) > PhoneCompanionSettings.deviceExpiry
    }
}

/// Device keys: one generic-password item holding `{deviceID: base64 key}`.
enum PhoneCompanionKeychain {
    static let service = "kxisland.phoneCompanion"
    static let account = "deviceKeys"

    /// Every read and write runs here, in order: macOS may ask the user about
    /// the item, and the call does not return until they answer.
    static let queue = DispatchQueue(label: "kxisland.phone-keychain", qos: .userInitiated)

    /// `save` on `queue`; `then` gets the result on the main thread.
    @MainActor
    static func saveInBackground(_ keys: [String: Data], then: (@MainActor @Sendable (Bool) -> Void)? = nil) {
        queue.async {
            let saved = save(keys)
            guard let then else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { then(saved) } }
        }
    }

    /// The stored keys ([:] when there is no item yet), or nil with the
    /// status when the Keychain could not be read. Only "no item" means no keys.
    static func load() -> (keys: [String: Data]?, status: OSStatus) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return ([:], status) }
        guard status == errSecSuccess, let data = result as? Data,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
            ClaudeIslandModel.logger.error("phone: keychain read status \(status, privacy: .public)")
            return (nil, status)
        }
        return (object.compactMapValues { Data(base64Encoded: $0) }, status)
    }

    @discardableResult
    static func save(_ keys: [String: Data]) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if keys.isEmpty {
            let status = SecItemDelete(base as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        guard let data = try? JSONSerialization.data(withJSONObject: keys.mapValues { $0.base64EncodedString() }) else { return false }
        var status = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = base
            add[kSecValueData as String] = data
            add[kSecAttrLabel as String] = "kxisland phone second screen"
            status = SecItemAdd(add as CFDictionary, nil)
        }
        if status != errSecSuccess {
            ClaudeIslandModel.logger.error("phone: keychain write status \(status, privacy: .public)")
        }
        return status == errSecSuccess
    }
}

@MainActor
final class PhoneCompanionModel: ObservableObject {
    static let shared = PhoneCompanionModel()

    struct Pairing: Equatable {
        let secret: Data
        let expiresAt: Date
        let url: String
        let code: String
    }

    struct Confirmation: Identifiable, Equatable {
        let id = UUID()
        let name: String
        let code: String
        let peer: String
        let expiresAt: Date
    }

    @Published private(set) var isEnabled = PhoneCompanionSettings.isEnabled
    @Published private(set) var listeningPort: UInt16?
    @Published private(set) var listenError: String?
    @Published private(set) var connectionCount = 0
    @Published private(set) var devices: [PhoneCompanionDevice] = []
    @Published private(set) var pairing: Pairing?
    /// Why the last pairing code ended early (shown in the add sheet).
    @Published private(set) var pairingNote: String?
    @Published private(set) var confirmation: Confirmation?
    /// The Keychain could not be read: the phones are kept but cannot connect
    /// and none can be added until it can (Settings says so).
    @Published private(set) var keysUnavailable = false
    /// The Keychain is being read (macOS may be asking the user about it).
    @Published private(set) var isReadingKeys = false

    private var server: PhoneCompanionServer?
    private var deviceKeys: [String: Data] = [:]
    /// `deviceKeys` holds what the Keychain has. Until then phones that
    /// connect are told to try again later, and nothing is written.
    private var keysLoaded = false
    /// "Add Phone" is waiting for the keys.
    private var pairingWaitsForKeys = false
    private var settingsObserver: NSObjectProtocol?
    private var sourceCancellables = Set<AnyCancellable>()
    private var pairingTimer: Timer?
    private var buildScheduled = false
    private var lastBuild = Date.distantPast
    private var lastSnapshot: PhoneSnapshot?
    private var lastSentData: Data?
    private var coverWork: Task<Void, Never>?
    private var lastCoverImage: NSImage?
    private var coverID: String?
    private var coverTint: String?
    private var decide: ((Bool) -> Void)?
    private var confirmTimer: Timer?
    private var lastSeenSaved: [String: Date] = [:]
    private var settingsSignature = ""
    private var keysRetryTask: Task<Void, Never>?

    private init() {}

    // MARK: - Lifecycle

    func start() {
        guard settingsObserver == nil else { return }
        settingsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { PhoneCompanionModel.shared.settingsDidChange() }
        }
        settingsSignature = currentSettingsSignature()
        if isEnabled { turnOn() } else {
            ClaudeIslandModel.logger.info("phone: off")
        }
    }

    private func currentSettingsSignature() -> String {
        [String(PhoneCompanionSettings.isEnabled), String(PhoneCompanionSettings.port),
         PhoneCompanionSettings.pages.joined(separator: ","), PhoneCompanionSettings.fixedPage,
         String(PhoneCompanionSettings.rotateSeconds), PhoneCompanionSettings.quotaValue.rawValue].joined(separator: "|")
    }

    private func settingsDidChange() {
        let signature = currentSettingsSignature()
        guard signature != settingsSignature else { return }
        let old = settingsSignature.split(separator: "|").map(String.init)
        settingsSignature = signature
        let enabled = PhoneCompanionSettings.isEnabled
        if enabled != isEnabled {
            isEnabled = enabled
            enabled ? turnOn() : turnOff()
        } else if enabled, old.count > 1, old[1] != String(PhoneCompanionSettings.port) {
            ClaudeIslandModel.logger.info("phone: port changed, restarting")
            turnOff()
            turnOn()
        } else if enabled {
            scheduleBuild()
        }
    }

    private func turnOn() {
        loadDevices()
        loadKeys()
        let server = PhoneCompanionServer(events: makeEvents())
        self.server = server
        pushDevices()
        server.start(port: UInt16(PhoneCompanionSettings.port), resources: Self.loadResources())
        subscribeSources()
        scheduleBuild()
        ClaudeIslandModel.logger.info("phone: on, port \(PhoneCompanionSettings.port, privacy: .public), devices \(self.devices.count, privacy: .public)")
    }

    private func turnOff() {
        keysRetryTask?.cancel()
        keysRetryTask = nil
        server?.stop()
        server = nil
        sourceCancellables.removeAll()
        cancelPairing()
        resolveConfirmation(false)
        listeningPort = nil
        listenError = nil
        connectionCount = 0
        lastSnapshot = nil
        lastSentData = nil
        coverID = nil
        lastCoverImage = nil
        ClaudeIslandModel.logger.info("phone: off")
    }

    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: PhoneCompanionSettings.enabledKey)
    }

    private func makeEvents() -> PhoneCompanionServer.Events {
        var events = PhoneCompanionServer.Events()
        events.listening = { port, error in
            MainActor.assumeIsolated {
                let model = PhoneCompanionModel.shared
                model.listeningPort = port
                model.listenError = error
            }
        }
        events.pairingRequest = { request, decide in
            MainActor.assumeIsolated { PhoneCompanionModel.shared.askToPair(request, decide: decide) }
        }
        events.paired = { request, key in
            MainActor.assumeIsolated { PhoneCompanionModel.shared.addDevice(request, key: key) }
        }
        events.pairingAbandoned = {
            MainActor.assumeIsolated { PhoneCompanionModel.shared.pairingAbandoned() }
        }
        events.pairingUsed = {
            MainActor.assumeIsolated {
                let model = PhoneCompanionModel.shared
                model.pairing = nil
                model.pairingTimer?.invalidate()
                model.pairingNote = nil
            }
        }
        events.deviceConnected = { id in
            MainActor.assumeIsolated { PhoneCompanionModel.shared.deviceConnected(id) }
        }
        events.deviceExpired = { id in
            MainActor.assumeIsolated {
                ClaudeIslandModel.logger.info("phone: device not used for 30 days, removed")
                PhoneCompanionModel.shared.removeDevice(id)
            }
        }
        events.command = { id, command in
            MainActor.assumeIsolated { PhoneCompanionModel.shared.run(command, from: id) }
        }
        events.connectionCount = { count in
            MainActor.assumeIsolated {
                let model = PhoneCompanionModel.shared
                let grew = count > model.connectionCount
                model.connectionCount = count
                if grew { model.scheduleBuild() }
            }
        }
        return events
    }

    // MARK: - Resources

    static let resourceFiles: [(name: String, type: String)] = [
        ("phone-companion.html", "text/html; charset=utf-8"),
        ("phone-companion.css", "text/css; charset=utf-8"),
        ("phone-companion.js", "text/javascript; charset=utf-8"),
        ("phone-proto.js", "text/javascript; charset=utf-8"),
        ("phone-noble.js", "text/javascript; charset=utf-8"),
    ]

    private static func loadResources() -> [String: PhoneCompanionServer.Resource] {
        var resources: [String: PhoneCompanionServer.Resource] = [:]
        for file in resourceFiles {
            let parts = file.name.split(separator: ".", maxSplits: 1).map(String.init)
            guard let url = Bundle.main.url(forResource: parts[0], withExtension: parts[1]),
                  let data = try? Data(contentsOf: url) else {
                ClaudeIslandModel.logger.error("phone: missing resource \(file.name, privacy: .public)")
                continue
            }
            resources["/" + file.name] = .init(data: data, contentType: file.type)
        }
        if let icon = appIconPNG() {
            resources["/apple-touch-icon.png"] = .init(data: icon, contentType: "image/png")
        }
        return resources
    }

    private static func appIconPNG() -> Data? {
        let size = 180
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.black.setFill()
        NSRect(x: 0, y: 0, width: size, height: size).fill()
        NSApp.applicationIconImage.draw(in: NSRect(x: 10, y: 10, width: size - 20, height: size - 20))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    // MARK: - Devices

    private func loadDevices() {
        guard !keysLoaded else { return } // the list in memory is the current one
        guard let data = UserDefaults.standard.data(forKey: PhoneCompanionSettings.devicesKey) else {
            devices = []
            return
        }
        devices = (try? JSONDecoder().decode([PhoneCompanionDevice].self, from: data)) ?? []
    }

    /// Reads the keys in the background (once at a time), unless they are in memory.
    private func loadKeys() {
        if keysLoaded { return useKeys(deviceKeys) }
        guard !isReadingKeys else { return }
        isReadingKeys = true
        PhoneCompanionKeychain.queue.async {
            let (keys, status) = PhoneCompanionKeychain.load()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { PhoneCompanionModel.shared.keysRead(keys, status: status) }
            }
        }
    }

    private func keysRead(_ keys: [String: Data]?, status: OSStatus) {
        isReadingKeys = false
        if keysLoaded {
            // Every phone was removed meanwhile: what is in memory is newer.
        } else if let keys {
            let wasUnavailable = keysUnavailable
            useKeys(keys)
            if wasUnavailable { ClaudeIslandModel.logger.info("phone: keychain readable again, \(self.devices.count, privacy: .public) devices") }
        } else {
            // Locked or refused says nothing about the phones: keep the list,
            // write nothing (a write would replace the keys with a partial set).
            keysUnavailable = true
            ClaudeIslandModel.logger.error("phone: keychain not readable (\(status, privacy: .public)), \(self.devices.count, privacy: .public) devices kept")
            if server != nil { scheduleKeysRetry(status: status) }
        }
        pushDevices()
        if pairingWaitsForKeys {
            pairingWaitsForKeys = false
            if keysLoaded { openPairing() } else { pairingNote = Self.keysUnavailableNote }
        }
    }

    /// The Keychain's keys, matched with the phones in the list (some may have
    /// been removed while it was read).
    private func useKeys(_ keys: [String: Data]) {
        keysLoaded = true
        keysUnavailable = false
        keysRetryTask?.cancel()
        keysRetryTask = nil
        let now = Date()
        let kept = devices.filter { keys[$0.id] != nil && !$0.isExpired(now: now) }
        let keptKeys = keys.filter { key, _ in kept.contains { $0.id == key } }
        if kept.count != devices.count || keptKeys.count != keys.count {
            ClaudeIslandModel.logger.info("phone: dropped \(self.devices.count - kept.count, privacy: .public) expired or keyless devices, \(keys.count - keptKeys.count, privacy: .public) orphan keys")
            PhoneCompanionKeychain.saveInBackground(keptKeys)
        }
        devices = kept
        deviceKeys = keptKeys
        saveDeviceList()
    }

    private static var keysUnavailableNote: String {
        String(localized: "kxisland cannot read its phone keys in the Keychain. Allow it when macOS asks, then add the phone again.")
    }

    /// A Keychain still locked after login is tried again every 30 s. One
    /// that refused access is not (each try could ask again): it is tried
    /// when the feature is turned on or a phone is added.
    private func scheduleKeysRetry(status: OSStatus) {
        keysRetryTask?.cancel()
        keysRetryTask = nil
        guard status == errSecInteractionNotAllowed else { return }
        keysRetryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard let self, !Task.isCancelled, self.server != nil, self.keysUnavailable else { return }
            self.keysRetryTask = nil
            self.loadKeys()
        }
    }

    /// Keys and expiry times to the server.
    private func pushDevices() {
        let expiry = Dictionary(uniqueKeysWithValues: devices.map {
            ($0.id, ($0.lastSeen ?? $0.pairedAt).addingTimeInterval(PhoneCompanionSettings.deviceExpiry))
        })
        server?.setDevices(keys: deviceKeys, expiry: expiry, keysUnavailable: !keysLoaded)
    }

    private func saveDeviceList() {
        if let data = try? JSONEncoder().encode(devices) {
            UserDefaults.standard.set(data, forKey: PhoneCompanionSettings.devicesKey)
        }
    }

    func removeDevice(_ id: String) {
        devices.removeAll { $0.id == id }
        deviceKeys[id] = nil
        // Keys not read: its key is dropped as an orphan at the next good read.
        if keysLoaded { PhoneCompanionKeychain.saveInBackground(deviceKeys) }
        saveDeviceList()
        pushDevices()
        server?.disconnect(deviceID: id)
        ClaudeIslandModel.logger.info("phone: removed device")
    }

    /// Every device and any open pairing code.
    func removeAllDevices() {
        cancelPairing()
        devices = []
        deviceKeys = [:]
        PhoneCompanionKeychain.saveInBackground([:]) { saved in
            let model = PhoneCompanionModel.shared
            guard saved, !model.keysLoaded else { return }
            model.useKeys([:])
            model.pushDevices()
        }
        saveDeviceList()
        pushDevices()
        server?.disconnect(deviceID: nil)
        ClaudeIslandModel.logger.info("phone: removed all devices")
    }

    private func deviceConnected(_ id: String) {
        let now = Date()
        guard let index = devices.firstIndex(where: { $0.id == id }) else { return }
        devices[index].lastSeen = now
        pushDevices()
        // Written at most every 10 minutes per device.
        if now.timeIntervalSince(lastSeenSaved[id] ?? .distantPast) > 600 {
            lastSeenSaved[id] = now
            saveDeviceList()
        }
        ClaudeIslandModel.logger.info("phone: \(self.devices[index].name, privacy: .public) connected")
    }

    // MARK: - Pairing

    var address: String? {
        guard let host = PhoneCompanionServer.localHostName() else { return nil }
        return "http://\(host):\(PhoneCompanionSettings.port)/"
    }

    func startPairing() {
        guard address != nil else { return }
        guard keysLoaded else {
            pairing = nil
            pairingNote = nil
            pairingWaitsForKeys = true
            loadKeys()
            return
        }
        openPairing()
    }

    private func openPairing() {
        guard let address else { return }
        let secret = PhoneCompanionCrypto.randomBytes(PhoneCompanionCrypto.pairingSecretLength)
        let expiresAt = Date().addingTimeInterval(PhoneCompanionSettings.pairingLifetime)
        pairing = Pairing(secret: secret, expiresAt: expiresAt,
                          url: address + "#p=" + PhoneCompanionEncoding.base64url(secret),
                          code: PhoneCompanionEncoding.grouped(PhoneCompanionEncoding.base32(secret)))
        pairingNote = nil
        server?.setPairing(secret: secret, expiresAt: expiresAt)
        pairingTimer?.invalidate()
        pairingTimer = Timer.scheduledTimer(withTimeInterval: PhoneCompanionSettings.pairingLifetime, repeats: false) { _ in
            MainActor.assumeIsolated {
                let model = PhoneCompanionModel.shared
                guard model.pairing?.expiresAt == expiresAt else { return }
                model.cancelPairing()
                model.pairingNote = String(localized: "The code expired. Add the phone again.")
            }
        }
        ClaudeIslandModel.logger.info("phone: pairing code open for 5 minutes")
    }

    func cancelPairing() {
        pairingWaitsForKeys = false
        pairingTimer?.invalidate()
        pairingTimer = nil
        pairing = nil
        server?.setPairing(secret: nil, expiresAt: nil)
    }

    private func askToPair(_ request: PhoneCompanionServer.PairingRequest, decide: @escaping (Bool) -> Void) {
        // One question at a time: a second phone is refused.
        guard self.decide == nil else {
            decide(false)
            return
        }
        pairing = nil
        pairingTimer?.invalidate()
        // The device is stored when the server reports 'paired' sent (addDevice).
        self.decide = { allowed in
            let model = PhoneCompanionModel.shared
            if allowed, !model.keysLoaded {
                model.pairingNote = Self.keysUnavailableNote
                model.loadKeys()
                decide(false)
                return
            }
            decide(allowed)
        }
        let expiresAt = Date().addingTimeInterval(PhoneCompanionServer.confirmTimeout)
        confirmation = Confirmation(name: request.name, code: request.code, peer: request.peer, expiresAt: expiresAt)
        confirmTimer?.invalidate()
        confirmTimer = Timer.scheduledTimer(withTimeInterval: PhoneCompanionServer.confirmTimeout, repeats: false) { _ in
            MainActor.assumeIsolated {
                ClaudeIslandModel.logger.info("phone: pairing not answered in 60 s, refused")
                PhoneCompanionModel.shared.resolveConfirmation(false)
            }
        }
        PhoneCompanionConfirmPanel.show()
    }

    func resolveConfirmation(_ allowed: Bool) {
        confirmTimer?.invalidate()
        confirmTimer = nil
        let decide = self.decide
        self.decide = nil
        confirmation = nil
        PhoneCompanionConfirmPanel.hide()
        decide?(allowed)
    }

    /// The phone waiting for "Allow" left (or was gone when it was allowed).
    private func pairingAbandoned() {
        if confirmation != nil {
            confirmTimer?.invalidate()
            confirmTimer = nil
            decide = nil
            confirmation = nil
            PhoneCompanionConfirmPanel.hide()
        }
        pairingNote = String(localized: "The phone disconnected before it was allowed. Add the phone again.")
    }

    private func addDevice(_ request: PhoneCompanionServer.PairingRequest, key: Data) {
        let now = Date()
        devices.removeAll { $0.id == request.deviceID }
        devices.append(PhoneCompanionDevice(id: request.deviceID, name: request.name, pairedAt: now, lastSeen: now))
        deviceKeys[request.deviceID] = key
        PhoneCompanionKeychain.saveInBackground(deviceKeys)
        saveDeviceList()
        pushDevices()
    }

    // MARK: - Commands

    private func run(_ command: PhoneCompanionCommand, from id: String) {
        let name = devices.first { $0.id == id }?.name ?? "?"
        ClaudeIslandModel.logger.info("phone: \(name, privacy: .public) → \(command.rawValue, privacy: .public)")
        #if DEBUG
        // Tests count the commands without changing the music.
        if UserDefaults.standard.bool(forKey: Self.debugDryRunKey) { return }
        #endif
        switch command {
        case .musicPrevious: MusicManager.shared.previousTrack()
        case .musicPlayPause: MusicManager.shared.playPause()
        case .musicNext: MusicManager.shared.nextTrack()
        case .quotaRefresh: ClaudeQuotaModel.shared.reloadNow(reason: "phone", userInitiated: false)
        }
    }

    // MARK: - Snapshot

    private func subscribeSources() {
        sourceCancellables.removeAll()
        let publishers: [AnyPublisher<Void, Never>] = [
            ClaudeQuotaModel.shared.objectWillChange.map { _ in }.eraseToAnyPublisher(),
            ClaudeQuotaAlertModel.shared.objectWillChange.map { _ in }.eraseToAnyPublisher(),
            WeatherModel.shared.objectWillChange.map { _ in }.eraseToAnyPublisher(),
            DeviceBatteryModel.shared.objectWillChange.map { _ in }.eraseToAnyPublisher(),
            MusicManager.shared.objectWillChange.map { _ in }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(publishers)
            .sink { _ in MainActor.assumeIsolated { PhoneCompanionModel.shared.scheduleBuild() } }
            .store(in: &sourceCancellables)
        MusicManager.shared.$albumArt
            .sink { image in MainActor.assumeIsolated { PhoneCompanionModel.shared.coverChanged(image) } }
            .store(in: &sourceCancellables)
    }

    /// Coalesces changes; at most one build a second. objectWillChange fires
    /// before the value changes, so the build always runs on a later turn.
    private func scheduleBuild() {
        guard server != nil, !buildScheduled else { return }
        buildScheduled = true
        let wait = max(0.05, 1 - Date().timeIntervalSince(lastBuild))
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            MainActor.assumeIsolated {
                let model = PhoneCompanionModel.shared
                model.buildScheduled = false
                model.buildAndSend()
            }
        }
    }

    private func buildAndSend() {
        guard let server, connectionCount > 0 || lastSentData == nil else { return }
        lastBuild = Date()
        var snapshot = makeSnapshot(now: lastBuild)
        // Keep the old position while it still predicts the new one.
        if var music = snapshot.music, let old = lastSnapshot?.music, old.title == music.title, old.playing == music.playing,
           old.rate == music.rate, abs(Self.predicted(old, at: music.elapsedAt) - music.elapsed) < 1.5 {
            music.elapsed = old.elapsed
            music.elapsedAt = old.elapsedAt
            snapshot.music = music
        }
        var comparable = snapshot
        comparable.at = lastSnapshot?.at ?? 0
        if comparable == lastSnapshot { return }
        lastSnapshot = snapshot
        guard let data = try? snapshot.encoded() else { return }
        lastSentData = data
        server.updateSnapshot(data)
    }

    private static func predicted(_ music: PhoneSnapshot.Music, at time: Double) -> Double {
        guard music.playing else { return music.elapsed }
        return music.elapsed + (time - music.elapsedAt) / 1000 * music.rate
    }

    func makeSnapshot(now: Date) -> PhoneSnapshot {
        PhoneSnapshot(
            at: PhoneSnapshot.ms(now),
            cfg: .init(pages: PhoneCompanionSettings.pages, fixed: PhoneCompanionSettings.fixedPage, rotate: PhoneCompanionSettings.rotateSeconds,
                       value: PhoneCompanionSettings.quotaValue.rawValue),
            quota: quotaPart(now: now),
            alert: alertPart(),
            weather: weatherPart(now: now),
            music: musicPart(),
            battery: batteryPart())
    }

    private func quotaPart(now: Date) -> PhoneSnapshot.Quota? {
        let model = ClaudeQuotaModel.shared
        var claude: PhoneSnapshot.Provider?
        if let snapshot = model.snapshot {
            var windows: [PhoneSnapshot.Window] = []
            if let five = snapshot.fiveHour {
                windows.append(.init(label: "5H", minutes: 300, used: five.usedPercentage, resetsAt: PhoneSnapshot.ms(five.resetsAt)))
            }
            if let seven = snapshot.sevenDay {
                windows.append(.init(label: "7D", minutes: 10_080, used: seven.usedPercentage, resetsAt: PhoneSnapshot.ms(seven.resetsAt)))
            }
            claude = provider(windows, at: snapshot.cachedAt, forecast: model.claudeForecast(now: now), samples: model.claudeFiveHourSamples, stale: model.isStale(now: now))
        }
        var codex: PhoneSnapshot.Provider?
        if let snapshot = model.codexSnapshot, !snapshot.isEmpty {
            let windows = snapshot.windows.map { window in
                PhoneSnapshot.Window(label: ClaudeQuotaReading(kind: .init(windowMinutes: window.windowMinutes), usedPercentage: 0, resetsAt: nil).label,
                                     minutes: window.windowMinutes, used: window.usedPercentage, resetsAt: PhoneSnapshot.ms(window.resetsAt))
            }
            codex = provider(windows, at: snapshot.cachedAt, forecast: model.codexForecast(now: now), samples: model.codexFiveHourSamples, stale: model.isCodexStale(now: now))
        }
        guard claude != nil || codex != nil else { return nil }
        return .init(claude: claude, codex: codex)
    }

    private func provider(_ windows: [PhoneSnapshot.Window], at: Date?, forecast: ClaudeQuotaForecast?, samples: [ClaudeQuotaSample], stale: Bool) -> PhoneSnapshot.Provider {
        var runOut: Double?
        var lasts = false
        switch forecast {
        case let .runsOut(date)?: runOut = PhoneSnapshot.ms(date)
        case .lastsUntilReset?: lasts = true
        case nil: break
        }
        return .init(windows: windows, at: PhoneSnapshot.ms(at), runOutAt: runOut, lastsUntilReset: lasts,
                     samples: PhoneSnapshot.thin(samples.map { ($0.time, $0.used) }), stale: stale)
    }

    private func alertPart() -> PhoneSnapshot.Alert? {
        guard let alert = ClaudeQuotaAlertModel.shared.current else { return nil }
        // The phone page only knows Claude and Codex.
        if case .source = alert.provider { return nil }
        switch alert.level {
        case .low, .critical, .exhausted:
            return .init(kind: alert.level.rawValue, provider: alert.provider == .codex ? "codex" : "claude", at: PhoneSnapshot.ms(alert.createdAt))
        case .reset, .plan:
            return nil
        }
    }

    private func weatherPart(now: Date) -> PhoneSnapshot.Weather? {
        let model = WeatherModel.shared
        guard let forecast = model.forecast else { return nil }
        let hours = forecast.hours(from: now, count: 8).map {
            PhoneSnapshot.Weather.Hour(time: PhoneSnapshot.ms($0.time), temp: $0.temperature, code: $0.code, isDay: $0.isDay, pop: $0.precipitationProbability)
        }
        let days = forecast.days(from: now, count: 5).map {
            PhoneSnapshot.Weather.Day(date: PhoneSnapshot.ms($0.date), code: $0.code, hi: $0.high, lo: $0.low, pop: $0.precipitationProbability)
        }
        return .init(place: model.placeName.map { PhoneSnapshot.clean($0, limit: 60) }, tz: forecast.timeZoneID, fetchedAt: PhoneSnapshot.ms(model.fetchedAt),
                     now: .init(temp: forecast.current.temperature, code: forecast.current.code, isDay: forecast.current.isDay),
                     hours: hours, days: days)
    }

    private func musicPart() -> PhoneSnapshot.Music? {
        let music = MusicManager.shared
        guard !music.isPlayerIdle || music.isPlaying, !music.songTitle.isEmpty else { return nil }
        return .init(title: PhoneSnapshot.clean(music.songTitle), artist: PhoneSnapshot.clean(music.artistName),
                     album: PhoneSnapshot.clean(music.album), playing: music.isPlaying,
                     duration: music.songDuration.isFinite ? music.songDuration : 0,
                     elapsed: music.elapsedTime.isFinite ? music.elapsedTime : 0,
                     elapsedAt: PhoneSnapshot.ms(music.timestampDate), rate: music.playbackRate,
                     coverID: coverID, tint: coverTint)
    }

    private func batteryPart() -> [PhoneSnapshot.Battery] {
        let model = DeviceBatteryModel.shared
        return model.devices.compactMap { device in
            guard let reading = device.reading, !reading.isEmpty,
                  model.isConnected(device.id) || device.kind == .phone else { return nil }
            return .init(name: PhoneSnapshot.clean(device.name, limit: 40), kind: device.kind.rawValue,
                         percent: reading.lowestLevel ?? reading.caseLevel, charging: reading.charging ?? false)
        }
    }

    // MARK: - Cover

    private func coverChanged(_ image: NSImage) {
        guard server != nil, image !== lastCoverImage else { return }
        lastCoverImage = image
        coverWork?.cancel()
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        coverWork = Task.detached(priority: .utility) {
            guard let encoded = Self.encodeCover(cgImage), !Task.isCancelled else { return }
            await MainActor.run {
                let model = PhoneCompanionModel.shared
                guard model.lastCoverImage === image else { return }
                model.coverID = encoded.id
                model.coverTint = encoded.tint
                model.server?.updateCover(id: encoded.id, jpeg: encoded.jpeg)
                model.scheduleBuild()
            }
        }
    }

    /// 600 × 600 (aspect fill), JPEG 0.8; average colour from a 1 × 1 draw.
    nonisolated static func encodeCover(_ image: CGImage) -> (id: String, jpeg: Data, tint: String)? {
        let side = 600
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        let scale = max(CGFloat(side) / CGFloat(image.width), CGFloat(side) / CGFloat(image.height))
        let width = CGFloat(image.width) * scale, height = CGFloat(image.height) * scale
        context.draw(image, in: CGRect(x: (CGFloat(side) - width) / 2, y: (CGFloat(side) - height) / 2, width: width, height: height))
        guard let scaled = context.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: scaled)
        guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { return nil }
        let id = SHA256.hash(data: jpeg).prefix(8).map { String(format: "%02x", $0) }.joined()

        var pixel = [UInt8](repeating: 0, count: 4)
        var tint = "#808080"
        if let tiny = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
            tiny.interpolationQuality = .medium
            tiny.draw(scaled, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            tint = String(format: "#%02x%02x%02x", pixel[0], pixel[1], pixel[2])
        }
        return (id, jpeg, tint)
    }

    // MARK: - Debug

    #if DEBUG
    static let debugDryRunKey = "kxisland.phone.debugDryRun"
    #endif

    func debugDump() {
        let snapshotText = lastSentData.flatMap { String(data: $0, encoding: .utf8) } ?? "-"
        ClaudeIslandModel.logger.notice("phone: enabled=\(self.isEnabled, privacy: .public) port=\(self.listeningPort.map(String.init) ?? "-", privacy: .public) error=\(self.listenError ?? "-", privacy: .public) connections=\(self.connectionCount, privacy: .public) devices=\(self.devices.map { "\($0.name)/\($0.lastSeen.map { String(Int(-$0.timeIntervalSinceNow)) } ?? "-")s" }.joined(separator: ","), privacy: .public) pairing=\(self.pairing != nil, privacy: .public) cover=\(self.coverID ?? "-", privacy: .public)")
        ClaudeIslandModel.logger.notice("phone: last snapshot \(snapshotText, privacy: .public)")
    }

    /// Opens a pairing code and logs the link (testing without the Settings window).
    func debugPair() {
        startPairing()
        ClaudeIslandModel.logger.notice("phone: pairing url \(self.pairing?.url ?? "-", privacy: .public) code \(self.pairing?.code ?? "-", privacy: .public)")
    }

    /// Moves every device's last-seen time `days` back (30-day expiry test).
    func debugAge(days: Int) {
        let shift = TimeInterval(days) * 24 * 3600
        devices = devices.map { device in
            var device = device
            device.lastSeen = (device.lastSeen ?? device.pairedAt).addingTimeInterval(-shift)
            device.pairedAt = device.pairedAt.addingTimeInterval(-shift)
            return device
        }
        saveDeviceList()
        pushDevices()
        ClaudeIslandModel.logger.notice("phone: devices aged \(days, privacy: .public) days")
    }

    func debugRemoveFirst() {
        guard let first = devices.first else { return }
        removeDevice(first.id)
    }

    func debugDecide(_ allowed: Bool) {
        resolveConfirmation(allowed)
    }
}
