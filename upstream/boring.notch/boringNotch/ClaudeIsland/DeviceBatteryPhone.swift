//
//  DeviceBatteryPhone.swift
//  boringNotch
//
//  kxisland: iPhone battery over Bluetooth LE (Battery Service 0x180F,
//  Battery Level 0x2A19).
//
//  - Matching (only while the "Add iPhone" window is open, at most 30 s):
//    scan, list only Apple "Nearby" adverts (manufacturer 0x004C, type 0x10)
//    by signal strength. The user picks one; it is connected and its battery
//    read once, which makes the iPhone ask to pair (once). Its CoreBluetooth
//    identifier is saved and the link closed.
//  - Afterwards: no scanning at all. Every 10 minutes (and after wake) the
//    saved iPhone is looked up by identifier, connected, read, disconnected.
//    If macOS no longer knows it, or pairing was removed, it is marked
//    "needs matching again"; it never pairs again on its own.
//  - The CBCentralManager (which triggers the Bluetooth permission prompt)
//    only exists while matching or when an iPhone has been added.
//

import AppKit
import CoreBluetooth
import Foundation
import os

struct PhoneCandidate: Identifiable, Equatable {
    let id: UUID
    var name: String?
    var rssi: Int
    var lastSeen: Date
}

@MainActor
final class PhoneBatteryReader: NSObject, ObservableObject {
    static let shared = PhoneBatteryReader()
    private static var logger: Logger { DeviceBatteryModel.logger }

    static let batteryService = CBUUID(string: "180F")
    static let batteryLevel = CBUUID(string: "2A19")
    static let matchScanSeconds: TimeInterval = 30
    /// Covers the pairing prompt on the iPhone during matching.
    static let matchReadTimeout: TimeInterval = 60
    static let readTimeout: TimeInterval = 20
    static let readInterval: TimeInterval = 10 * 60

    enum MatchState: Equatable {
        case idle
        case waitingForBluetooth
        case bluetoothUnavailable(String)
        case scanning
        case scanEnded
        case connecting(String)
        case done(String)
        case failed(String)
    }

    @Published private(set) var matchState: MatchState = .idle
    @Published private(set) var candidates: [PhoneCandidate] = []
    /// A scheduled or manual read is in progress (the Devices page spins its refresh button).
    @Published private(set) var isReading = false
    private var discovered: [UUID: CBPeripheral] = [:]

    private var central: CBCentralManager?
    private var scanStopTask: Task<Void, Never>?
    private var readTimer: Timer?
    private var wakeObserver: NSObjectProtocol?

    /// The one link in progress (match or scheduled read).
    private enum Purpose { case match, read }
    private var active: (peripheral: CBPeripheral, purpose: Purpose)?
    /// The active link reached didConnect. A disconnect callback before that
    /// belongs to the previous link (e.g. the match that just closed).
    private var activeConnected = false
    private var activeTimeout: Task<Void, Never>?
    private var pendingAfterPowerOn: [() -> Void] = []

    private override init() { super.init() }

    // MARK: - Central

    private func ensureCentral() -> CBCentralManager {
        if let central { return central }
        let manager = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
        central = manager
        Self.logger.notice("phone: Bluetooth central created")
        return manager
    }

    private func whenPoweredOn(_ action: @escaping () -> Void) {
        let central = ensureCentral()
        if central.state == .poweredOn {
            action()
        } else {
            pendingAfterPowerOn.append(action)
        }
    }

    private func releaseCentralIfUnused() {
        guard active == nil, matchState == .idle || isMatchFinished,
              !DeviceBatteryModel.shared.devices.contains(where: { $0.source == .ble }) else { return }
        central?.stopScan()
        central = nil
        pendingAfterPowerOn.removeAll()
        Self.logger.notice("phone: Bluetooth central released")
    }

    private var isMatchFinished: Bool {
        switch matchState {
        case .done, .failed, .scanEnded, .bluetoothUnavailable: return true
        default: return false
        }
    }

    // MARK: - Matching

    func startMatching() {
        candidates = []
        discovered = [:]
        matchState = .waitingForBluetooth
        // With an iPhone already added the central exists, and it only reports
        // changes: Bluetooth being off already has to be read here.
        if let unavailable = Self.unavailableText(ensureCentral().state) {
            matchState = .bluetoothUnavailable(unavailable)
            return
        }
        whenPoweredOn { [weak self] in
            guard let self, self.matchState == .waitingForBluetooth else { return }
            self.matchState = .scanning
            self.central?.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            Self.logger.notice("phone: match scan started (max \(Int(Self.matchScanSeconds), privacy: .public)s)")
            self.scanStopTask?.cancel()
            self.scanStopTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.matchScanSeconds))
                guard !Task.isCancelled, let self, self.matchState == .scanning else { return }
                self.stopScan(reason: "time limit")
                self.matchState = .scanEnded
            }
        }
    }

    /// Why matching cannot start in this state; nil when it can, or when a
    /// state update is still to come.
    private static func unavailableText(_ state: CBManagerState) -> String? {
        switch state {
        case .unauthorized:
            return String(localized: "Bluetooth access is off for this app. Turn it on in System Settings > Privacy & Security > Bluetooth.")
        case .poweredOff, .unsupported:
            return String(localized: "Bluetooth is off.")
        default:
            return nil
        }
    }

    /// Closing the window (or picking a phone) stops the scan at once.
    func cancelMatching() {
        stopScan(reason: "window closed")
        if let active, active.purpose == .match {
            central?.cancelPeripheralConnection(active.peripheral)
            self.active = nil
            activeTimeout?.cancel()
        }
        matchState = .idle
        candidates = []
        discovered = [:]
        releaseCentralIfUnused()
    }

    private func stopScan(reason: String) {
        scanStopTask?.cancel()
        scanStopTask = nil
        if central?.isScanning == true {
            central?.stopScan()
            Self.logger.notice("phone: scan stopped (\(reason, privacy: .public))")
        }
    }

    func choose(_ candidate: PhoneCandidate) {
        stopScan(reason: "picked")
        guard central != nil, let peripheral = discovered[candidate.id] else {
            matchState = .failed(String(localized: "The iPhone is no longer nearby. Try again."))
            return
        }
        matchState = .connecting(candidate.name ?? "iPhone")
        begin(peripheral, purpose: .match, timeout: Self.matchReadTimeout)
    }

    // MARK: - Scheduled reads

    /// Called by the model when the set of added iPhones changes.
    func updateSchedule() {
        let phones = DeviceBatteryModel.shared.devices.filter { $0.source == .ble }
        if phones.isEmpty {
            readTimer?.invalidate()
            readTimer = nil
            if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
            wakeObserver = nil
            releaseCentralIfUnused()
            return
        }
        if readTimer == nil {
            readTimer = Timer.scheduledTimer(withTimeInterval: Self.readInterval, repeats: true) { _ in
                MainActor.assumeIsolated { PhoneBatteryReader.shared.readAll(reason: "timer") }
            }
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                        PhoneBatteryReader.shared.readAll(reason: "wake")
                    }
                }
            }
            // Right after matching the reading is fresh; otherwise read now.
            let fresh = phones.allSatisfy { Date().timeIntervalSince($0.readAt ?? .distantPast) < 60 }
            if !fresh { readAll(reason: "start") }
        }
    }

    func readAll(reason: String) {
        let phones = DeviceBatteryModel.shared.devices.filter { $0.source == .ble && $0.needsRematch != true }
        guard let phone = phones.first, let uuid = UUID(uuidString: phone.id) else { return }
        guard active == nil else {
            Self.logger.notice("phone: read skipped (\(reason, privacy: .public)), busy")
            return
        }
        whenPoweredOn { [weak self] in
            guard let self, self.active == nil, let central = self.central else { return }
            guard let peripheral = central.retrievePeripherals(withIdentifiers: [uuid]).first else {
                Self.logger.notice("phone: \(phone.name, privacy: .public) unknown to macOS, needs matching again")
                DeviceBatteryModel.shared.markNeedsRematch(phone.id)
                return
            }
            Self.logger.notice("phone: reading \(phone.name, privacy: .public) (\(reason, privacy: .public))")
            self.begin(peripheral, purpose: .read, timeout: Self.readTimeout)
        }
    }

    // MARK: - One connection

    private func begin(_ peripheral: CBPeripheral, purpose: Purpose, timeout: TimeInterval) {
        guard let central else { return }
        // A phone picked while another one is being read: that link is closed
        // here, nothing else would close it once it is no longer the active one.
        if let active, active.peripheral != peripheral {
            central.cancelPeripheralConnection(active.peripheral)
            Self.logger.notice("phone: link replaced")
        }
        active = (peripheral, purpose)
        activeConnected = false
        isReading = purpose == .read
        peripheral.delegate = self
        central.connect(peripheral, options: nil)
        activeTimeout?.cancel()
        activeTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled, let self, self.active?.peripheral == peripheral else { return }
            self.finish(peripheral, level: nil, error: "timed out")
        }
    }

    /// Always closes the link: the iPhone is never kept connected.
    private func finish(_ peripheral: CBPeripheral, level: Int?, error: String?, pairingLost: Bool = false) {
        guard let active, active.peripheral == peripheral else { return }
        self.active = nil
        isReading = false
        activeTimeout?.cancel()
        activeTimeout = nil
        central?.cancelPeripheralConnection(peripheral)
        let id = peripheral.identifier.uuidString
        let name = peripheral.name ?? "iPhone"

        switch active.purpose {
        case .match:
            if let level {
                DeviceBatteryModel.shared.addPhone(id: id, name: name, level: level)
                matchState = .done(name)
                candidates = []
                discovered = [:]
            } else {
                Self.logger.notice("phone: match failed (\(error ?? "-", privacy: .public))")
                matchState = .failed(Self.failureText(error))
            }
        case .read:
            if let level {
                DeviceBatteryModel.shared.applyPhone(id: id, level: level)
            } else {
                Self.logger.notice("phone: read failed (\(error ?? "-", privacy: .public))")
                if pairingLost { DeviceBatteryModel.shared.markNeedsRematch(id) }
            }
        }
    }

    private static func failureText(_ error: String?) -> String {
        if error == "timed out" {
            return String(localized: "No answer from the iPhone. Keep it unlocked next to the Mac (accept the pairing request if it asks), then try again.")
        }
        return String(localized: "Could not read the battery. Try again.")
    }

    private static func isPairingError(_ error: Error?) -> Bool {
        guard let error = error as NSError? else { return false }
        if error.domain == CBErrorDomain, error.code == CBError.peerRemovedPairingInformation.rawValue { return true }
        if error.domain == CBATTErrorDomain,
           [CBATTError.insufficientAuthentication.rawValue, CBATTError.insufficientEncryption.rawValue].contains(error.code) {
            return true
        }
        return false
    }

    // MARK: - Advert filter

    /// Apple manufacturer data whose first message is "Nearby Info" (0x10),
    /// which iPhones send all the time.
    nonisolated static func isAppleNearby(_ advertisement: [String: Any]) -> Bool {
        guard let data = advertisement[CBAdvertisementDataManufacturerDataKey] as? Data, data.count >= 3 else { return false }
        let bytes = [UInt8](data.prefix(3))
        return bytes[0] == 0x4C && bytes[1] == 0x00 && bytes[2] == 0x10
    }

    #if DEBUG
    func debugState() {
        Self.logger.notice("phone: state central=\(self.central != nil, privacy: .public) power=\(self.central.map { String(describing: $0.state.rawValue) } ?? "-", privacy: .public) scanning=\(self.central?.isScanning == true, privacy: .public) match=\(String(describing: self.matchState), privacy: .public) candidates=\(self.candidates.count, privacy: .public) timer=\(self.readTimer != nil, privacy: .public) busy=\(self.active != nil, privacy: .public)")
        for candidate in candidates.sorted(by: { $0.rssi > $1.rssi }) {
            Self.logger.notice("phone: candidate name=\(candidate.name ?? "-", privacy: .public) rssi=\(candidate.rssi, privacy: .public)")
        }
    }

    /// `devices:phonepick` = pick the strongest candidate (as if clicked).
    func debugPickStrongest() {
        if let best = candidates.max(by: { $0.rssi < $1.rssi }) { choose(best) }
    }
    #endif
}

extension PhoneBatteryReader: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            Self.logger.notice("phone: Bluetooth state \(central.state.rawValue, privacy: .public)")
            switch central.state {
            case .poweredOn:
                let actions = pendingAfterPowerOn
                pendingAfterPowerOn.removeAll()
                actions.forEach { $0() }
                // Turned on while the "Add iPhone" window says it is off: search now.
                if case .bluetoothUnavailable = matchState { startMatching() }
            case .unauthorized, .poweredOff, .unsupported:
                pendingAfterPowerOn.removeAll()
                if matchState == .waitingForBluetooth || matchState == .scanning, let text = Self.unavailableText(central.state) {
                    matchState = .bluetoothUnavailable(text)
                }
            default:
                break
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard Self.isAppleNearby(advertisementData),
              advertisementData[CBAdvertisementDataIsConnectable] as? Bool != false else { return }
        let rssi = RSSI.intValue
        guard rssi < 0, rssi > -100 else { return }
        let id = peripheral.identifier
        let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
        MainActor.assumeIsolated {
            guard matchState == .scanning else { return }
            let now = Date()
            if let index = candidates.firstIndex(where: { $0.id == id }) {
                // Smooth the signal a little so the list does not jump around.
                candidates[index].rssi = (candidates[index].rssi * 2 + rssi) / 3
                candidates[index].lastSeen = now
                if let name { candidates[index].name = name }
            } else {
                candidates.append(PhoneCandidate(id: id, name: name, rssi: rssi, lastSeen: now))
                discovered[id] = peripheral
            }
            // Drop phones not heard for 10 s (they walked away or rotated address).
            candidates.removeAll { now.timeIntervalSince($0.lastSeen) > 10 }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            guard active?.peripheral == peripheral else {
                central.cancelPeripheralConnection(peripheral)
                return
            }
            activeConnected = true
            peripheral.discoverServices([Self.batteryService])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            finish(peripheral, level: nil, error: "connect failed: \((error as NSError?)?.code ?? 0)", pairingLost: Self.isPairingError(error))
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            Self.logger.notice("phone: link closed")
            // Only matters when the iPhone dropped the link before we read.
            guard activeConnected else { return }
            finish(peripheral, level: nil, error: "disconnected: \((error as NSError?)?.code ?? 0)", pairingLost: Self.isPairingError(error))
        }
    }
}

extension PhoneBatteryReader: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard let service = peripheral.services?.first(where: { $0.uuid == Self.batteryService }) else {
                finish(peripheral, level: nil, error: "no battery service")
                return
            }
            peripheral.discoverCharacteristics([Self.batteryLevel], for: service)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            guard let characteristic = service.characteristics?.first(where: { $0.uuid == Self.batteryLevel }) else {
                finish(peripheral, level: nil, error: "no battery level")
                return
            }
            // Reading needs an encrypted link: the first time, the iPhone asks to pair.
            peripheral.readValue(for: characteristic)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard characteristic.uuid == Self.batteryLevel else { return }
            if let error {
                finish(peripheral, level: nil, error: "read error \((error as NSError).domain) \((error as NSError).code)", pairingLost: Self.isPairingError(error))
                return
            }
            // 0 is no real level: an iPhone that empty is off and cannot answer.
            guard let byte = characteristic.value?.first, (1...100).contains(byte) else {
                finish(peripheral, level: nil, error: "bad value")
                return
            }
            finish(peripheral, level: Int(byte), error: nil)
        }
    }
}
