//
//  DeviceBatteryModel.swift
//  boringNotch
//
//  kxisland: battery of the devices the user added in Settings > Devices.
//
//  - Only added ("matched") devices are read. With none added, nothing is
//    registered or read, so macOS never asks for Bluetooth permission.
//  - Read when a matched device connects (and again a few seconds later,
//    when the values have settled), every 5 minutes while connected, after
//    the Mac wakes, and once when it disconnects (that is when AirPods report
//    the case level), and when the refresh button on the Devices page is
//    clicked. Disconnected devices keep their last reading.
//  - Low battery: one closed-notch banner when a device drops to the
//    threshold or below; re-armed at threshold + 5 or when charging. It counts
//    as given only once the banner has shown: a banner dropped (notch open or
//    hidden, waited too long) is tried again at the next reading.
//  - The closed-notch banner sits on the row under the camera (the first row
//    with the Claude gauges is never replaced). It waits while a HUD or the
//    Mac's charging notice is showing; at most 2 wait, older than 10 s are dropped.
//

import AppKit
import Combine
import Foundation
import os

struct MatchedDevice: Codable, Identifiable, Equatable {
    let id: String // Bluetooth address (classic) or CoreBluetooth identifier
    var name: String
    var kind: DeviceKind
    var source: DeviceSource
    var reading: DeviceReading?
    var readAt: Date?
    var caseReadAt: Date?
    var lowNotified: Bool?
    /// iPhone only: macOS no longer knows it or pairing was removed; the user
    /// has to add it again (it is never re-paired automatically).
    var needsRematch: Bool?
}

struct DeviceBanner: Identifiable, Equatable {
    enum Reason: Equatable { case connected, low }
    let id = UUID()
    let deviceID: String
    let name: String
    let kind: DeviceKind
    var reading: DeviceReading? // kept current while the banner shows
    let reason: Reason
    let createdAt: Date
}

enum DeviceBatterySettings {
    static let matchedKey = "kxisland.devices.matched"
    static let lowThresholdKey = "kxisland.devices.lowThreshold"
    static let popOnConnectKey = "kxisland.devices.popOnConnect"
    static let showInHeaderKey = "kxisland.devices.showInHeader"

    static let defaultLowThreshold = 20
    static let thresholdChoices = [10, 15, 20, 25, 30]
    static let rearmMargin = 5

    static var lowThreshold: Int {
        let value = UserDefaults.standard.integer(forKey: lowThresholdKey)
        return value > 0 ? value : defaultLowThreshold
    }

    static var popOnConnect: Bool {
        UserDefaults.standard.object(forKey: popOnConnectKey) as? Bool ?? true
    }
}

@MainActor
final class DeviceBatteryModel: ObservableObject {
    static let shared = DeviceBatteryModel()
    nonisolated static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "kxisland", category: "ClaudeIsland")

    static let refreshInterval: TimeInterval = 5 * 60
    static let bannerSeconds: TimeInterval = 2.5
    static let bannerMaxWait: TimeInterval = 10
    static let bannerQueueLimit = 2
    /// Values right after a connect are often incomplete (one earbud reads 0;
    /// seen: right earbud missing at 2 s, there at 8 s). Read at these times;
    /// announce once the reading is complete, or at `announceBy` at the latest.
    static let settleDelays: [TimeInterval] = [2, 4, 8]
    static let announceBy: TimeInterval = 4

    @Published private(set) var devices: [MatchedDevice] = []
    @Published private(set) var connectedIDs: Set<String> = []
    @Published private(set) var banner: DeviceBanner?

    private var queue: [DeviceBanner] = []
    private var watcher: BluetoothConnectionWatcher?
    private var refreshTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var bannerHideTask: Task<Void, Never>?
    private var bannerRetryScheduled = false
    private var settleTasks: [String: Task<Void, Never>] = [:]
    private var cancellables: Set<AnyCancellable> = []
    private var isStarted = false

    private init() {}

    // MARK: - Lifecycle

    func start() {
        guard !isStarted else { return }
        isStarted = true
        devices = Self.loadMatched()
        let coordinator = BoringViewCoordinator.shared
        coordinator.$sneakPeek
            .combineLatest(coordinator.$expandingView, coordinator.$helloAnimationRunning)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _ in self?.pumpBanner() }
            .store(in: &cancellables)
        updateActivation(reason: "launch")
        if devices.contains(where: { $0.source == .ble }) { PhoneBatteryReader.shared.updateSchedule() }
    }

    /// Bluetooth is used only while at least one real (non-debug) device is matched.
    private var hasRealDevices: Bool {
        devices.contains { $0.source == .ioBluetooth }
    }

    private func updateActivation(reason: String) {
        if hasRealDevices {
            activate(reason: reason)
        } else if watcher != nil || refreshTimer != nil {
            deactivate()
        } else {
            Self.logger.notice("devices: none matched, idle (\(reason, privacy: .public))")
        }
    }

    private func activate(reason: String) {
        // Read first so devices that are already connected are known; the
        // watcher's initial callbacks for them are then ignored (no banner at launch).
        readAll(reason: reason, popOnNewConnection: false)
        if watcher == nil {
            let watcher = BluetoothConnectionWatcher(
                onConnect: { id in DeviceBatteryModel.shared.deviceConnected(id) },
                onDisconnect: { id in DeviceBatteryModel.shared.deviceDisconnected(id) }
            )
            self.watcher = watcher
            watcher.start()
            for id in connectedIDs { watchDisconnect(id) }
        }
        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                        DeviceBatteryModel.shared.readAll(reason: "wake", popOnNewConnection: false)
                    }
                }
            }
        }
        updateTimer()
        Self.logger.notice("devices: active (\(reason, privacy: .public)) matched=\(self.devices.count, privacy: .public) connected=\(self.connectedIDs.count, privacy: .public)")
    }

    private func deactivate() {
        watcher?.stop()
        watcher = nil
        refreshTimer?.invalidate()
        refreshTimer = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        settleTasks.values.forEach { $0.cancel() }
        settleTasks.removeAll()
        connectedIDs = connectedIDs.filter { id in devices.contains { $0.id == id && $0.source == .debug } }
        Self.logger.notice("devices: no matched devices, stopped")
    }

    /// The 5-minute timer runs only while a matched device is connected.
    private func updateTimer() {
        let needed = hasRealDevices && connectedIDs.contains { id in devices.contains { $0.id == id && $0.source == .ioBluetooth } }
        if needed, refreshTimer == nil {
            refreshTimer = Timer.scheduledTimer(withTimeInterval: Self.refreshInterval, repeats: true) { _ in
                MainActor.assumeIsolated { DeviceBatteryModel.shared.readAll(reason: "timer", popOnNewConnection: false) }
            }
        } else if !needed, let timer = refreshTimer {
            timer.invalidate()
            refreshTimer = nil
        }
    }

    // MARK: - Reading

    private func readAll(reason: String, popOnNewConnection: Bool) {
        for device in devices where device.source == .ioBluetooth {
            readNow(device.id, reason: reason)
        }
        updateTimer()
    }

    private func readNow(_ id: String, reason: String) {
        guard devices.contains(where: { $0.id == id && $0.source == .ioBluetooth }) else { return }
        let result = ClassicBluetoothReader.read(id: id)
        if result.connected {
            connectedIDs.insert(id)
        } else {
            connectedIDs.remove(id)
        }
        if let reading = result.reading { apply(reading, to: id) }
        if let device = devices.first(where: { $0.id == id }) {
            Self.logger.notice("devices: read \(device.name, privacy: .public) (\(reason, privacy: .public)) connected=\(result.connected, privacy: .public) \(Self.describe(result.reading), privacy: .public)")
        }
    }

    private func deviceConnected(_ id: String) {
        guard let device = devices.first(where: { $0.id == id && $0.source == .ioBluetooth }) else { return }
        watchDisconnect(id)
        guard !connectedIDs.contains(id) else { return } // repeat callback, or already known
        connectedIDs.insert(id)
        Self.logger.notice("devices: connected \(device.name, privacy: .public)")
        updateTimer()
        settleTasks[id]?.cancel()
        settleTasks[id] = Task { [weak self] in
            var announced = false
            var elapsed: TimeInterval = 0
            for delay in Self.settleDelays {
                try? await Task.sleep(for: .seconds(delay - elapsed))
                elapsed = delay
                guard !Task.isCancelled, let self, self.connectedIDs.contains(id) else { return }
                self.readNow(id, reason: "connect")
                guard !announced, let device = self.devices.first(where: { $0.id == id }) else { continue }
                if Self.isComplete(device.reading) || delay >= Self.announceBy {
                    announced = true
                    if DeviceBatterySettings.popOnConnect {
                        self.enqueue(.init(deviceID: id, name: device.name, kind: device.kind, reading: device.reading, reason: .connected, createdAt: Date()))
                    }
                }
            }
            self?.settleTasks[id] = nil
        }
    }

    /// Earbuds: both sides read. Anything else: some value.
    private static func isComplete(_ reading: DeviceReading?) -> Bool {
        guard let reading else { return false }
        if reading.isEarbuds { return reading.left != nil && reading.right != nil }
        return !reading.isEmpty
    }

    private func deviceDisconnected(_ id: String) {
        guard devices.contains(where: { $0.id == id && $0.source == .ioBluetooth }), connectedIDs.contains(id) else { return }
        settleTasks[id]?.cancel()
        settleTasks[id] = nil
        // AirPods report the case level right as they go back into the case.
        if let device = ClassicBluetoothReader.device(for: id),
           let reading = ClassicBluetoothReader.reading(of: device, id: id) {
            apply(reading, to: id)
        }
        connectedIDs.remove(id)
        updateTimer()
        if let device = devices.first(where: { $0.id == id }) {
            Self.logger.notice("devices: disconnected \(device.name, privacy: .public) \(Self.describe(device.reading), privacy: .public)")
        }
    }

    private func watchDisconnect(_ id: String) {
        guard let watcher, let device = ClassicBluetoothReader.device(for: id) else { return }
        watcher.watchDisconnect(of: device, id: id)
    }

    /// Merge a reading in and run the low-battery check.
    private func apply(_ reading: DeviceReading, to id: String) {
        guard let index = devices.firstIndex(where: { $0.id == id }) else { return }
        var device = devices[index]
        let now = Date()
        var merged = reading
        if merged.caseLevel == nil {
            merged.caseLevel = device.reading?.caseLevel // keep the last case level and its time
        } else {
            device.caseReadAt = now
        }
        device.reading = merged
        device.readAt = now
        if banner?.deviceID == id, banner?.reason == .connected { banner?.reading = merged }
        if let index = queue.firstIndex(where: { $0.deviceID == id && $0.reason == .connected }) { queue[index].reading = merged }

        let threshold = DeviceBatterySettings.lowThreshold
        var lowBanner: DeviceBanner?
        if let lowest = merged.lowestLevel {
            if device.lowNotified == true {
                if lowest >= threshold + DeviceBatterySettings.rearmMargin || merged.charging == true {
                    device.lowNotified = false
                }
            } else if lowest <= threshold, merged.charging != true {
                // lowNotified is set in pumpBanner once the banner shows.
                lowBanner = .init(deviceID: id, name: device.name, kind: device.kind, reading: merged, reason: .low, createdAt: now)
            } else {
                queue.removeAll { $0.deviceID == id && $0.reason == .low } // no longer low
            }
        }
        devices[index] = device
        save()
        // After the device is stored: the banner may show at once, and showing
        // it sets lowNotified on the stored device.
        if let lowBanner { enqueue(lowBanner) }
    }

    // MARK: - Matched list

    func isMatched(_ id: String) -> Bool { devices.contains { $0.id == id } }

    func add(_ info: PairedDeviceInfo) {
        guard !isMatched(info.id) else { return }
        devices.append(MatchedDevice(id: info.id, name: info.name, kind: info.kind, source: .ioBluetooth))
        save()
        Self.logger.notice("devices: added \(info.name, privacy: .public) kind=\(info.kind.rawValue, privacy: .public)")
        updateActivation(reason: "added")
    }

    func remove(_ id: String) {
        guard let device = devices.first(where: { $0.id == id }) else { return }
        devices.removeAll { $0.id == id }
        connectedIDs.remove(id)
        settleTasks[id]?.cancel()
        settleTasks[id] = nil
        queue.removeAll { $0.deviceID == id }
        save()
        Self.logger.notice("devices: removed \(device.name, privacy: .public)")
        if device.source == .ble {
            PhoneBatteryReader.shared.updateSchedule()
        } else {
            updateActivation(reason: "removed")
        }
    }

    func isConnected(_ id: String) -> Bool { connectedIDs.contains(id) }

    // MARK: - iPhone (PhoneBatteryReader)

    /// Matching finished: one iPhone at a time, so a new match replaces the old one.
    func addPhone(id: String, name: String, level: Int) {
        let old = devices.filter { $0.source == .ble && $0.id != id }
        devices.removeAll { $0.source == .ble && $0.id != id }
        if let index = devices.firstIndex(where: { $0.id == id }) {
            devices[index].name = name
            devices[index].needsRematch = nil
        } else {
            devices.append(MatchedDevice(id: id, name: name, kind: .phone, source: .ble))
        }
        Self.logger.notice("devices: added iPhone \(name, privacy: .public)\(old.isEmpty ? "" : " (replaced the previous one)", privacy: .public)")
        apply(DeviceReading(single: level), to: id)
        PhoneBatteryReader.shared.updateSchedule()
    }

    /// The refresh button on the Devices page: read every added device now.
    /// Classic devices are read from macOS's cache (no connection); the iPhone
    /// gets one short link, as on the 10-minute schedule.
    func refreshNow() {
        Self.logger.notice("devices: refresh (manual)")
        readAll(reason: "manual", popOnNewConnection: false)
        PhoneBatteryReader.shared.readAll(reason: "manual")
    }

    func applyPhone(id: String, level: Int) {
        guard let index = devices.firstIndex(where: { $0.id == id }) else { return }
        devices[index].needsRematch = nil
        apply(DeviceReading(single: level), to: id)
        Self.logger.notice("devices: read \(self.devices[index].name, privacy: .public) level=\(level, privacy: .public)")
    }

    func markNeedsRematch(_ id: String) {
        guard let index = devices.firstIndex(where: { $0.id == id }), devices[index].needsRematch != true else { return }
        devices[index].needsRematch = true
        save()
    }

    func isLow(_ device: MatchedDevice) -> Bool {
        guard let lowest = device.reading?.lowestLevel else { return false }
        return lowest <= DeviceBatterySettings.lowThreshold && device.reading?.charging != true
    }

    /// Header order: the iPhone first (the user's main device), then
    /// connected devices, then lowest battery first.
    var headerDevices: [MatchedDevice] {
        devices.sorted { a, b in
            let pa = a.kind == .phone, pb = b.kind == .phone
            if pa != pb { return pa }
            let ca = isConnected(a.id), cb = isConnected(b.id)
            if ca != cb { return ca }
            return (a.reading?.lowestLevel ?? 101) < (b.reading?.lowestLevel ?? 101)
        }
    }

    // MARK: - Closed-notch banner

    private func enqueue(_ banner: DeviceBanner) {
        if let vm = ClaudeNotchRegistry.shared.selectedViewModel, vm.hideOnClosed || vm.notchState == .open {
            Self.logger.notice("devices: banner dropped (\(vm.hideOnClosed ? "hidden" : "notch open", privacy: .public)) \(banner.name, privacy: .public)")
            return
        }
        queue.removeAll { $0.deviceID == banner.deviceID && $0.reason == banner.reason }
        queue.append(banner)
        if queue.count > Self.bannerQueueLimit { queue.removeFirst(queue.count - Self.bannerQueueLimit) }
        pumpBanner()
    }

    /// kxisland: a device line is waiting (it waits 10 s at most, so the
    /// weather line lets it go first).
    var hasWaitingBanner: Bool { !queue.isEmpty }

    /// Something else is using the row under the camera (HUD, song title) or
    /// the whole first row (the Mac's charging notice), or the line would not
    /// be drawn (notch open or hidden, first-launch animation: ContentView's
    /// conditions). A low line shown then would be marked with nobody seeing it.
    private var bannerBlocked: Bool {
        let coordinator = BoringViewCoordinator.shared
        if let vm = ClaudeNotchRegistry.shared.selectedViewModel, vm.hideOnClosed || vm.notchState == .open { return true }
        return coordinator.sneakPeek.show || (coordinator.expandingView.show && coordinator.expandingView.type == .battery)
            || coordinator.helloAnimationRunning
            || ClaudeQuotaAlertModel.shared.current != nil // usage alert line (or flash) showing
            || WeatherAlertModel.shared.current != nil // weather alert line showing
            || SportsAlertModel.shared.current != nil // score line showing
            // "Finished" line showing: not covered, unless it stays so long that this one would be dropped.
            || (ClaudeCompletionLineModel.shared.current != nil && ClaudePopoutSettings.completionSeconds < 8)
    }

    private func pumpBanner() {
        guard banner == nil, !queue.isEmpty else { return }
        let now = Date()
        queue.removeAll { now.timeIntervalSince($0.createdAt) > Self.bannerMaxWait }
        guard !queue.isEmpty else { return }
        if bannerBlocked {
            // Retried when the HUD / charging notice ends (coordinator change);
            // a timer covers the 10 s expiry if nothing else happens.
            guard !bannerRetryScheduled else { return }
            bannerRetryScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.bannerRetryScheduled = false
                self?.pumpBanner()
            }
            return
        }
        let next = queue.removeFirst()
        banner = next
        if next.reason == .low { markLowNotified(next.deviceID) }
        Self.logger.notice("devices: banner \(next.reason == .low ? "low" : "connected", privacy: .public) \(next.name, privacy: .public)")
        bannerHideTask?.cancel()
        bannerHideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.bannerSeconds))
            guard !Task.isCancelled, let self else { return }
            self.banner = nil
            try? await Task.sleep(for: .milliseconds(400))
            self.pumpBanner()
        }
    }

    /// The low banner has shown: no other one until the device is re-armed.
    private func markLowNotified(_ id: String) {
        guard let index = devices.firstIndex(where: { $0.id == id }), devices[index].lowNotified != true else { return }
        devices[index].lowNotified = true
        save()
    }

    // MARK: - Persistence

    private static func loadMatched() -> [MatchedDevice] {
        guard let data = UserDefaults.standard.data(forKey: DeviceBatterySettings.matchedKey),
              let devices = try? JSONDecoder().decode([MatchedDevice].self, from: data) else { return [] }
        return devices
    }

    /// Debug (fake) devices are never written: the installed app shares these preferences.
    private func save() {
        let real = devices.filter { $0.source != .debug }
        if let data = try? JSONEncoder().encode(real) {
            UserDefaults.standard.set(data, forKey: DeviceBatterySettings.matchedKey)
        }
    }

    nonisolated static func describe(_ reading: DeviceReading?) -> String {
        guard let reading else { return "no value" }
        var parts: [String] = []
        if let v = reading.single { parts.append("level=\(v)") }
        if let v = reading.left { parts.append("L=\(v)") }
        if let v = reading.right { parts.append("R=\(v)") }
        if let v = reading.caseLevel { parts.append("case=\(v)") }
        if let v = reading.charging { parts.append("charging=\(v)") }
        return parts.joined(separator: " ")
    }

    // MARK: - Settings

    static func openSettings() {
        SettingsWindowController.shared.showWindow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NotificationCenter.default.post(name: Notification.Name("kxisland.selectSettingsTab"), object: "Devices")
        }
    }

    #if DEBUG
    // MARK: - Debug commands (devices:fake / connect / disconnect / clear / state)

    private func debugDevice(named name: String) -> Int {
        if let index = devices.firstIndex(where: { $0.name == name }) { return index }
        let lower = name.lowercased()
        let kind: DeviceKind
        if lower.contains("airpods") || lower.contains("buds") || lower.contains("headphone") { kind = .headphones }
        else if lower.contains("keyboard") { kind = .keyboard }
        else if lower.contains("trackpad") { kind = .trackpad }
        else if lower.contains("mouse") { kind = .mouse }
        else if lower.contains("phone") { kind = .phone }
        else if lower.contains("controller") || lower.contains("pad") { kind = .gamepad }
        else { kind = .other }
        devices.append(MatchedDevice(id: "debug:\(name)", name: name, kind: kind, source: .debug))
        return devices.count - 1
    }

    /// `devices:fake <name> <level>` or `<name> <L>/<R>/<case>` (use - for none),
    /// optional trailing `+` = charging.
    func debugFake(_ argument: String) {
        guard let space = argument.lastIndex(of: " ") else { return }
        let name = String(argument[..<space])
        var value = String(argument[argument.index(after: space)...])
        let charging = value.hasSuffix("+")
        if charging { value.removeLast() }
        let parts = value.split(separator: "/", omittingEmptySubsequences: false).map { Int($0) }
        var reading = DeviceReading()
        if parts.count >= 2 {
            reading.left = parts[0]
            reading.right = parts[1]
            reading.caseLevel = parts.count > 2 ? parts[2] : nil
        } else {
            reading.single = parts.first ?? nil
        }
        reading.charging = charging ? true : nil
        let index = debugDevice(named: name)
        apply(reading, to: devices[index].id)
        Self.logger.notice("devices: fake \(name, privacy: .public) \(Self.describe(reading), privacy: .public)")
    }

    func debugConnect(_ name: String) {
        let index = debugDevice(named: name)
        let device = devices[index]
        connectedIDs.insert(device.id)
        if DeviceBatterySettings.popOnConnect {
            enqueue(.init(deviceID: device.id, name: device.name, kind: device.kind, reading: device.reading, reason: .connected, createdAt: Date()))
        }
    }

    func debugDisconnect(_ name: String) {
        guard let device = devices.first(where: { $0.name == name }) else { return }
        connectedIDs.remove(device.id)
    }

    func debugClear() {
        let fakes = devices.filter { $0.source == .debug }.map(\.id)
        devices.removeAll { $0.source == .debug }
        fakes.forEach { connectedIDs.remove($0) }
        queue.removeAll { fakes.contains($0.deviceID) }
    }

    func debugState() {
        Self.logger.notice("devices: state active=\(self.watcher != nil, privacy: .public) timer=\(self.refreshTimer != nil, privacy: .public) banner=\(self.banner?.name ?? "-", privacy: .public) queue=\(self.queue.count, privacy: .public)")
        for device in devices {
            Self.logger.notice("devices: state \(device.name, privacy: .public) source=\(device.source.rawValue, privacy: .public) kind=\(device.kind.rawValue, privacy: .public) connected=\(self.connectedIDs.contains(device.id), privacy: .public) low=\(self.isLow(device), privacy: .public) \(Self.describe(device.reading), privacy: .public)")
        }
    }
    #endif
}
