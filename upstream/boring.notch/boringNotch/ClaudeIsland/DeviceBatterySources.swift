//
//  DeviceBatterySources.swift
//  boringNotch
//
//  kxisland: reads the battery of Bluetooth devices the user added in
//  Settings > Devices. Only already-paired devices are looked at, by their
//  saved address; nothing here scans, connects or listens to broadcasts.
//
//  Two places hold a level:
//  - IOBluetoothDevice private properties (batteryPercentSingle / Left /
//    Right / Case), checked with responds(to:) first. Works for AirPods and
//    other headsets while connected. 0 means "no value".
//  - IORegistry HID services (Magic Keyboard / Mouse / Trackpad and some
//    third-party HID devices) with BatteryPercent and DeviceAddress.
//
//  Any IOBluetooth call asks macOS for Bluetooth permission the first time,
//  so callers only touch this when at least one device has been added (or
//  the user opened "Add device").
//

@preconcurrency import IOBluetooth
import Foundation
import IOKit

enum DeviceKind: String, Codable, CaseIterable {
    case keyboard, mouse, trackpad, headphones, speaker, gamepad, phone, other

    var symbol: String {
        switch self {
        case .keyboard: return "keyboard.fill"
        case .mouse: return "magicmouse.fill"
        case .trackpad: return "rectangle.and.hand.point.up.left.filled"
        case .headphones: return "headphones"
        case .speaker: return "hifispeaker.fill"
        case .gamepad: return "gamecontroller.fill"
        case .phone: return "iphone"
        case .other: return "dot.radiowaves.left.and.right"
        }
    }
}

enum DeviceSource: String, Codable {
    case ioBluetooth
    case ble
    case debug
}

/// One read of a device. Each level is nil when the system had no value.
struct DeviceReading: Codable, Equatable {
    var single: Int?
    var left: Int?
    var right: Int?
    var caseLevel: Int?
    var charging: Bool?

    var isEmpty: Bool { single == nil && left == nil && right == nil && caseLevel == nil }
    var isEarbuds: Bool { left != nil || right != nil }

    /// The level used for "low battery": the lowest of single / left / right.
    /// The case is left out: it is usually charged separately.
    var lowestLevel: Int? {
        [single, left, right].compactMap { $0 }.min()
    }
}

/// A paired device as shown in the "Add device" list.
struct PairedDeviceInfo: Identifiable, Equatable {
    let id: String // normalised Bluetooth address
    let name: String
    let kind: DeviceKind
    let isConnected: Bool
}

@MainActor
enum ClassicBluetoothReader {
    /// "AA:BB:..." / "aa-bb-..." -> "aa-bb-..." (IOBluetooth's own spelling).
    nonisolated static func normalise(_ address: String) -> String {
        address.lowercased().replacingOccurrences(of: ":", with: "-")
    }

    /// The Mac's own paired list (from the system, no scanning). Asks for
    /// Bluetooth permission the first time; only call from "Add device".
    static func pairedDevices() -> [PairedDeviceInfo] {
        let devices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        let registry = RegistryBatteryReader.readAll()
        return devices.compactMap { device in
            guard let address = device.addressString else { return nil }
            let id = normalise(address)
            return PairedDeviceInfo(
                id: id,
                name: displayName(of: device),
                kind: kind(of: device, registryProduct: registry[id]?.product),
                isConnected: device.isConnected()
            )
        }
        .sorted { ($0.isConnected ? 0 : 1, $0.name) < ($1.isConnected ? 0 : 1, $1.name) }
    }

    static func device(for id: String) -> IOBluetoothDevice? {
        IOBluetoothDevice(addressString: id)
    }

    /// Whether the device is connected now, and what can be read from it.
    /// IOBluetooth keeps the last levels of a device that has gone, so they
    /// only count while it is connected; the registry lists what is there now
    /// (also a keyboard on its cable).
    static func read(id: String) -> (connected: Bool, reading: DeviceReading?) {
        guard let device = device(for: id), device.isConnected() else {
            let entry = RegistryBatteryReader.readAll()[id]
            return (false, entry.map { DeviceReading(single: $0.percent, charging: $0.charging) })
        }
        return (true, reading(of: device, id: id))
    }

    static func reading(of device: IOBluetoothDevice, id: String) -> DeviceReading? {
        var reading = DeviceReading(
            single: level(device, "batteryPercentSingle"),
            left: level(device, "batteryPercentLeft"),
            right: level(device, "batteryPercentRight"),
            caseLevel: level(device, "batteryPercentCase")
        )
        if reading.single == nil, !reading.isEarbuds {
            reading.single = level(device, "batteryPercentCombined") ?? level(device, "headsetBattery")
        }
        if let registry = RegistryBatteryReader.readAll()[id] {
            if reading.single == nil, !reading.isEarbuds { reading.single = registry.percent }
            reading.charging = registry.charging
        }
        return reading.isEmpty ? nil : reading
    }

    /// The name the user gave the device in System Settings when available
    /// (private getDisplayName), else the device's own name.
    static func displayName(of device: IOBluetoothDevice) -> String {
        let selector = NSSelectorFromString("getDisplayName")
        if device.responds(to: selector),
           let value = device.perform(selector)?.takeUnretainedValue() as? String,
           !value.isEmpty {
            return value
        }
        return device.name ?? device.addressString ?? "Bluetooth device"
    }

    static func kind(of device: IOBluetoothDevice, registryProduct: String?) -> DeviceKind {
        if let product = registryProduct?.lowercased() {
            if product.contains("trackpad") { return .trackpad }
            if product.contains("mouse") { return .mouse }
            if product.contains("keyboard") { return .keyboard }
        }
        let name = (device.name ?? "").lowercased()
        if name.contains("trackpad") { return .trackpad }
        // Major device classes (Bluetooth assigned numbers): 2 phone, 4 audio, 5 peripheral.
        switch Int(device.deviceClassMajor) {
        case 2:
            return .phone
        case 4:
            // Minor 5 = loudspeaker (Bluetooth assigned numbers, audio/video class).
            return Int(device.deviceClassMinor) == 5 ? .speaker : .headphones
        case 5:
            let minor = Int(device.deviceClassMinor)
            if minor & 0x10 != 0 { return .keyboard }
            if minor & 0x20 != 0 { return name.contains("trackpad") ? .trackpad : .mouse }
            if minor & 0x0F == 1 || minor & 0x0F == 2 { return .gamepad }
            return .other
        default:
            return .other
        }
    }

    private static func level(_ device: IOBluetoothDevice, _ key: String) -> Int? {
        guard device.responds(to: NSSelectorFromString(key)),
              let number = device.value(forKey: key) as? NSNumber else { return nil }
        let value = number.intValue
        return (1...100).contains(value) ? value : nil
    }
}

/// HID services in IORegistry that carry a battery level, keyed by address.
enum RegistryBatteryReader {
    struct Entry {
        let percent: Int
        let charging: Bool?
        let product: String?
    }

    private static let classNames = [
        "AppleDeviceManagementHIDEventService",
        "AppleBluetoothHIDKeyboard",
        "BNBTrackpadDevice",
        "BNBMouseDevice",
    ]

    static func readAll() -> [String: Entry] {
        var result: [String: Entry] = [:]
        for className in classNames {
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(iterator) }
            var service = IOIteratorNext(iterator)
            while service != 0 {
                defer { IOObjectRelease(service); service = IOIteratorNext(iterator) }
                guard let address = property(service, "DeviceAddress") as? String,
                      let percent = (property(service, "BatteryPercent") as? NSNumber)?.intValue,
                      (1...100).contains(percent) else { continue }
                let product = property(service, "Product") as? String
                if product?.contains("Internal") == true { continue }
                // BatteryStatusFlags: 4 = on battery; other non-zero values = charging.
                let flags = (property(service, "BatteryStatusFlags") as? NSNumber)?.intValue
                let charging = flags.map { $0 != 0 && $0 != 4 }
                result[ClassicBluetoothReader.normalise(address)] = Entry(percent: percent, charging: charging, product: product)
            }
        }
        return result
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}

/// Connect / disconnect callbacks for paired devices. IOBluetooth may call
/// these off the main thread and more than once for one connection, so they
/// are moved to the main queue here and de-duplicated by the model.
final class BluetoothConnectionWatcher: NSObject, @unchecked Sendable {
    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]
    private let onConnect: @MainActor (String) -> Void
    private let onDisconnect: @MainActor (String) -> Void

    init(onConnect: @escaping @MainActor (String) -> Void, onDisconnect: @escaping @MainActor (String) -> Void) {
        self.onConnect = onConnect
        self.onDisconnect = onDisconnect
    }

    var isRunning: Bool { connectNotification != nil }

    /// Registering also reports every device that is already connected.
    @MainActor func start() {
        guard connectNotification == nil else { return }
        connectNotification = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(connected(_:device:)))
    }

    @MainActor func stop() {
        connectNotification?.unregister()
        connectNotification = nil
        disconnectNotifications.values.forEach { $0.unregister() }
        disconnectNotifications.removeAll()
    }

    /// Ask for one disconnect callback for this device (only matched ones).
    @MainActor func watchDisconnect(of device: IOBluetoothDevice, id: String) {
        guard disconnectNotifications[id] == nil,
              let note = device.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:))) else { return }
        disconnectNotifications[id] = note
    }

    @objc private func connected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard let address = device.addressString else { return }
        let id = ClassicBluetoothReader.normalise(address)
        DispatchQueue.main.async { [onConnect] in
            MainActor.assumeIsolated { onConnect(id) }
        }
    }

    @objc private func disconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard let address = device.addressString else { return }
        let id = ClassicBluetoothReader.normalise(address)
        DispatchQueue.main.async { [weak self, onDisconnect] in
            MainActor.assumeIsolated {
                if let self, let saved = self.disconnectNotifications.removeValue(forKey: id) { saved.unregister() }
                onDisconnect(id)
            }
        }
    }
}
