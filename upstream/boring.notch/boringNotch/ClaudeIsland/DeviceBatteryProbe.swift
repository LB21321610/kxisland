//
//  DeviceBatteryProbe.swift
//  boringNotch
//
//  kxisland: Debug-only API probe for the device battery feature (step 0 of
//  docs/archive/plans/device-battery-plan.md). "devices:dump" logs what IORegistry and
//  IOBluetooth report on this Mac; "devices:watch" logs connect / disconnect
//  of paired devices with whatever battery values can be read then.
//  Model test commands: "devices:fake <name> <level>" or "<name> <L>/<R>/<case>"
//  (trailing + = charging), "devices:connect <name>", "devices:disconnect <name>",
//  "devices:clear" (remove fakes), "devices:state" (log the model),
//  "devices:add <part of name>" (add a paired device, like "Add Device…"),
//  "devices:remove <name>". iPhone: "devices:phonematch" (start the 30 s match
//  scan), "devices:phonestate" (log candidates), "devices:phonepick" (pick the
//  strongest), "devices:phonecancel", "devices:phoneread" (read the added iPhone now).
//  Nothing here scans or connects: it only reads what the system already has.
//  Logs device names and values only, never Bluetooth addresses.
//

#if DEBUG
import Foundation
@preconcurrency import IOBluetooth
import IOKit
import ObjectiveC
import os

@MainActor
enum DeviceBatteryProbe {
    static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "kxisland", category: "ClaudeIsland")

    static let batteryKeys = [
        "batteryPercentSingle", "batteryPercentLeft", "batteryPercentRight",
        "batteryPercentCase", "batteryPercentCombined", "headsetBattery",
    ]

    private static var connectNotification: IOBluetoothUserNotification?
    private static var disconnectNotifications: [IOBluetoothUserNotification] = []
    private static let target = Target()

    static func handle(_ command: String) {
        let model = DeviceBatteryModel.shared
        if command.hasPrefix("fake ") {
            model.debugFake(String(command.dropFirst("fake ".count)))
        } else if command.hasPrefix("connect ") {
            model.debugConnect(String(command.dropFirst("connect ".count)))
        } else if command.hasPrefix("add ") {
            // Same as picking it in "Add Device…": match a paired device by name.
            let name = String(command.dropFirst("add ".count)).lowercased()
            if let device = ClassicBluetoothReader.pairedDevices().first(where: { $0.name.lowercased().contains(name) }) {
                model.add(device)
            } else {
                logger.notice("devices: add: no paired device matches")
            }
        } else if command.hasPrefix("remove ") {
            let name = String(command.dropFirst("remove ".count))
            if let device = model.devices.first(where: { $0.name == name }) { model.remove(device.id) }
        } else if command.hasPrefix("phone") {
            let phone = PhoneBatteryReader.shared
            switch command {
            case "phonematch": phone.startMatching()
            case "phonepick": phone.debugPickStrongest()
            case "phonecancel": phone.cancelMatching()
            case "phoneread": phone.readAll(reason: "debug")
            default: phone.debugState()
            }
        } else if command.hasPrefix("disconnect ") {
            model.debugDisconnect(String(command.dropFirst("disconnect ".count)))
        } else {
            switch command {
            case "dump": dump()
            case "watch": watch()
            case "clear": model.debugClear()
            case "state": model.debugState()
            default: logger.notice("devices: unknown command \(command, privacy: .public)")
            }
        }
    }

    static func dump() {
        let started = Date()
        dumpRegistry()
        logBatterySelectors()
        let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        logger.notice("devices: paired count=\(paired.count, privacy: .public)")
        for device in paired { logDevice(device, prefix: "paired") }
        logger.notice("devices: dump done in \(Date().timeIntervalSince(started), privacy: .public)s")
    }

    /// Every IOService in the registry that carries BatteryPercent.
    private static func dumpRegistry() {
        var iterator: io_iterator_t = 0
        guard IORegistryCreateIterator(kIOMainPortDefault, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else {
            logger.notice("devices: registry iterator failed")
            return
        }
        defer { IOObjectRelease(iterator) }
        var found = 0
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            defer { IOObjectRelease(entry); entry = IOIteratorNext(iterator) }
            guard let percent = property(entry, "BatteryPercent") else { continue }
            found += 1
            var className = [CChar](repeating: 0, count: 128)
            IOObjectGetClass(entry, &className)
            let product = property(entry, "Product") ?? "-"
            let flags = property(entry, "BatteryStatusFlags") ?? "-"
            let hasAddress = property(entry, "DeviceAddress") != nil
            let transport = property(entry, "Transport") ?? "-"
            logger.notice("devices: registry class=\(String(cString: className), privacy: .public) product=\(String(describing: product), privacy: .public) percent=\(String(describing: percent), privacy: .public) flags=\(String(describing: flags), privacy: .public) transport=\(String(describing: transport), privacy: .public) hasAddress=\(hasAddress, privacy: .public)")
        }
        logger.notice("devices: registry services with BatteryPercent=\(found, privacy: .public)")
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    /// Names of IOBluetoothDevice methods with "battery" in them, to see what this macOS has.
    private static func logBatterySelectors() {
        var count: UInt32 = 0
        guard let methods = class_copyMethodList(IOBluetoothDevice.self, &count) else { return }
        defer { free(methods) }
        let names = (0..<Int(count))
            .map { NSStringFromSelector(method_getName(methods[$0])) }
            .filter { $0.lowercased().contains("battery") || $0.lowercased().contains("name") || $0.lowercased().contains("alias") }
            .sorted()
        for start in stride(from: 0, to: names.count, by: 6) {
            let chunk = names[start..<min(start + 6, names.count)].joined(separator: ",")
            logger.notice("devices: IOBluetoothDevice selectors=\(chunk, privacy: .public)")
        }
    }

    private static func logDevice(_ device: IOBluetoothDevice, prefix: String) {
        var values: [String] = []
        for key in batteryKeys where device.responds(to: NSSelectorFromString(key)) {
            values.append("\(key)=\(String(describing: device.value(forKey: key) ?? "nil"))")
        }
        for key in ["nameOrAddress", "alias", "displayName", "userFriendlyName", "isMultiBatteryDevice"] where device.responds(to: NSSelectorFromString(key)) {
            values.append("\(key)=\(String(describing: device.value(forKey: key) ?? "nil"))")
        }
        if device.responds(to: NSSelectorFromString("getDisplayName")),
           let display = device.perform(NSSelectorFromString("getDisplayName"))?.takeUnretainedValue() {
            values.append("displayName=\(String(describing: display))")
        }
        logger.notice("devices: \(prefix, privacy: .public) name=\(device.name ?? "-", privacy: .public) connected=\(device.isConnected(), privacy: .public) major=\(device.deviceClassMajor, privacy: .public) minor=\(device.deviceClassMinor, privacy: .public) \(values.joined(separator: " "), privacy: .public)")
    }

    private static func watch() {
        guard connectNotification == nil else {
            logger.notice("devices: watch already on")
            return
        }
        connectNotification = IOBluetoothDevice.register(forConnectNotifications: target, selector: #selector(Target.connected(_:device:)))
        logger.notice("devices: watch on (registered=\(connectNotification != nil, privacy: .public))")
    }

    fileprivate static func connected(_ device: IOBluetoothDevice) {
        logDevice(device, prefix: "connected")
        if let note = device.register(forDisconnectNotification: target, selector: #selector(Target.disconnected(_:device:))) {
            disconnectNotifications.append(note)
        }
        // Battery values often arrive a moment after the link comes up.
        for delay in [2.0, 6.0, 15.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                logDevice(device, prefix: "connected+\(Int(delay))s")
                dumpRegistry()
            }
        }
    }

    fileprivate static func disconnected(_ note: IOBluetoothUserNotification, _ device: IOBluetoothDevice) {
        note.unregister()
        disconnectNotifications.removeAll { $0 === note }
        logDevice(device, prefix: "disconnected")
    }

    private final class Target: NSObject, @unchecked Sendable {
        @objc func connected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
            // IOBluetooth may deliver this off the main thread (crashed here with assumeIsolated).
            let onMain = Thread.isMainThread
            DispatchQueue.main.async {
                DeviceBatteryProbe.logger.notice("devices: connect callback onMain=\(onMain, privacy: .public)")
                DeviceBatteryProbe.connected(device)
            }
        }

        @objc func disconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
            let onMain = Thread.isMainThread
            DispatchQueue.main.async {
                DeviceBatteryProbe.logger.notice("devices: disconnect callback onMain=\(onMain, privacy: .public)")
                DeviceBatteryProbe.disconnected(note, device)
            }
        }
    }
}
#endif
