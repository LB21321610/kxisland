//
//  DeviceBatterySettingsView.swift
//  boringNotch
//
//  kxisland: Settings > Battery and devices. Lists the added devices (remove
//  with the minus button), "Add Device…" picks from the Mac's own paired
//  list (no searching), plus the low-battery threshold and two switches.
//

import SwiftUI

struct DeviceBatterySettingsView: View {
    @ObservedObject private var model = DeviceBatteryModel.shared
    @AppStorage(DeviceBatterySettings.lowThresholdKey) private var lowThreshold = DeviceBatterySettings.defaultLowThreshold
    @AppStorage(DeviceBatterySettings.popOnConnectKey) private var popOnConnect = true
    @AppStorage(DeviceBatterySettings.showInHeaderKey) private var showInHeader = true
    @State private var showingAdd = false
    @State private var showingAddPhone = false

    var body: some View {
        SettingsSection("Your devices", info: "Battery is read only from devices you add. Other devices are never connected to, and nearby devices are searched for only while the Add iPhone window is open (up to 30 s). macOS asks for Bluetooth permission the first time, and may ask again after the app is updated.") {
            if model.devices.isEmpty {
                SettingsNote("Add your iPhone, AirPods or mouse to see its battery in the notch.")
            }
            ForEach(model.devices) { device in
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    DeviceSettingsRow(
                        device: device,
                        connected: model.isConnected(device.id),
                        isLow: model.isLow(device),
                        now: context.date,
                        onRemove: { withAnimation(SettingsMotion.reveal) { model.remove(device.id) } }
                    )
                }
            }
            HStack {
                Spacer()
                Button("Add iPhone…") { showingAddPhone = true }
                Button("Add Device…") { showingAdd = true }
            }
            .padding(.vertical, 9)
        }
        .sheet(isPresented: $showingAdd) {
            AddDeviceSheet(isPresented: $showingAdd)
        }
        .sheet(isPresented: $showingAddPhone) {
            AddPhoneSheet(isPresented: $showingAddPhone)
        }

        SettingsSection("In the notch", info: "A short line appears under the camera; the Claude usage gauges stay in place. Click the battery in the open notch to see all devices.") {
            SettingsToggle("Show when a device connects", isOn: $popOnConnect)
            SettingsRow("Low battery warning at") {
                SettingsChoice(selection: $lowThreshold, options: DeviceBatterySettings.thresholdChoices) { Text(verbatim: "\($0)%") }
            }
            SettingsToggle("Show battery in the open notch", isOn: $showInHeader)
        }
    }
}

private struct DeviceSettingsRow: View {
    let device: MatchedDevice
    let connected: Bool
    let isLow: Bool
    let now: Date
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: DeviceBatteryStyle.symbol(for: device))
                .frame(width: 22)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: device.name)
                    .lineLimit(1)
                Text(DeviceBatteryStyle.statusText(device, connected: connected, now: now))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(verbatim: summary)
                .monospacedDigit()
                .foregroundStyle(isLow ? DeviceBatteryStyle.lowColor : .secondary)
            Button(action: onRemove) {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(Text("Remove"))
        }
        .padding(.vertical, 8)
    }

    private var summary: String {
        guard let reading = device.reading else { return "–" }
        if reading.isEarbuds {
            var parts: [String] = []
            if let v = reading.left { parts.append(String(localized: "L") + " \(v)%") }
            if let v = reading.right { parts.append(String(localized: "R") + " \(v)%") }
            if let v = reading.caseLevel { parts.append(String(localized: "Case") + " \(v)%") }
            return parts.joined(separator: "  ")
        }
        return reading.single.map { "\($0)%" } ?? "–"
    }
}

/// Picks from the paired list. Reading that list is the moment macOS asks for
/// Bluetooth permission, so it only happens when this sheet opens.
private struct AddDeviceSheet: View {
    @Binding var isPresented: Bool
    @ObservedObject private var model = DeviceBatteryModel.shared
    @State private var paired: [PairedDeviceInfo] = []
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add Device")
                .font(.headline)
            Text("Devices already paired with this Mac. Pair new ones in System Settings > Bluetooth first.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Group {
                if !loaded {
                    ProgressView()
                        .frame(maxWidth: .infinity, alignment: .center)
                } else if paired.isEmpty {
                    Text("No paired Bluetooth devices")
                        .foregroundStyle(.secondary)
                } else {
                    List(paired) { device in
                        HStack(spacing: 10) {
                            Image(systemName: device.kind.symbol)
                                .frame(width: 22)
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: device.name)
                                    .lineLimit(1)
                                if device.isConnected {
                                    Text("Connected")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if model.isMatched(device.id) {
                                Text("Added")
                                    .foregroundStyle(.secondary)
                            } else {
                                Button("Add") { model.add(device) }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .listStyle(.inset)
                }
            }
            .frame(minHeight: 220)

            HStack {
                Spacer()
                Button("Done") { isPresented = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear {
            // Next runloop, so the sheet is on screen before macOS's permission prompt.
            DispatchQueue.main.async {
                paired = ClassicBluetoothReader.pairedDevices()
                loaded = true
            }
        }
    }
}

/// Finds the user's iPhone: a 30 s scan while this window is open, listing
/// only iPhone-like Apple adverts by signal strength. Closing it stops the scan.
private struct AddPhoneSheet: View {
    @Binding var isPresented: Bool
    @ObservedObject private var reader = PhoneBatteryReader.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add iPhone")
                .font(.headline)
            Text("Put your iPhone right next to the Mac and unlock it. The closest one is at the top. If the iPhone asks to pair, accept it.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            content
                .frame(maxWidth: .infinity, minHeight: 200, alignment: .top)

            HStack {
                if case .scanning = reader.matchState {
                    ProgressView().controlSize(.small)
                    Text("Searching (up to 30 s)…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if reader.matchState == .scanEnded || isFailed {
                    Button("Search Again") { reader.startMatching() }
                }
                Button(isDone ? String(localized: "Done") : String(localized: "Cancel")) { isPresented = false }
                    .keyboardShortcut(isDone ? .defaultAction : .cancelAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { reader.startMatching() }
        .onDisappear { reader.cancelMatching() }
    }

    private var isDone: Bool {
        if case .done = reader.matchState { return true }
        return false
    }

    private var isFailed: Bool {
        if case .failed = reader.matchState { return true }
        return false
    }

    @ViewBuilder
    private var content: some View {
        switch reader.matchState {
        case .idle, .waitingForBluetooth:
            ProgressView()
                .frame(maxWidth: .infinity)
        case .bluetoothUnavailable(let text), .failed(let text):
            Text(text)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .connecting(let name):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(String(format: String(localized: "Reading %@… If the iPhone asks to pair, accept it."), name))
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .done(let name):
            Label(String(format: String(localized: "Added %@."), name), systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .scanning, .scanEnded:
            let sorted = reader.candidates.sorted { $0.rssi > $1.rssi }
            if sorted.isEmpty {
                Text(reader.matchState == .scanning ? String(localized: "Looking for your iPhone…") : String(localized: "No iPhone found nearby."))
                    .foregroundStyle(.secondary)
            } else {
                List(sorted.prefix(8)) { candidate in
                    HStack(spacing: 10) {
                        Image(systemName: "iphone")
                            .frame(width: 22)
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: candidate.name ?? String(localized: "Apple device"))
                            Text(Self.distanceText(candidate.rssi))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("This One") { reader.choose(candidate) }
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.inset)
            }
        }
    }

    static func distanceText(_ rssi: Int) -> String {
        switch rssi {
        case (-50)...: return String(localized: "Very close")
        case (-65)...: return String(localized: "Close")
        default: return String(localized: "Farther away")
        }
    }
}
