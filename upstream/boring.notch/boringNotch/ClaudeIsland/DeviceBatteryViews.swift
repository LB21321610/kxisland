//
//  DeviceBatteryViews.swift
//  boringNotch
//
//  kxisland: device battery in the notch.
//  - DeviceHeaderStrip: right side of the open notch's top row (left of the
//    gear and the Mac battery). Up to 3 devices, then "+N". Tap = Devices page.
//  - DevicesTabView: the Devices page (not in the tab row); one row of cards,
//    scrolling sideways past 4 so the notch never grows.
//  - DeviceClosedBanner: the row under the camera when a device connects or
//    runs low. The first row (music / Claude / gauges) is not touched.
//

import AppKit
import SwiftUI

enum DeviceBatteryStyle {
    static let lowColor = Color(red: 1.0, green: 0.36, blue: 0.33)

    static func symbol(for device: MatchedDevice) -> String {
        let name = device.name.lowercased()
        if device.kind == .headphones, name.contains("airpods") {
            let preferred = name.contains("max") ? "airpodsmax" : (name.contains("pro") ? "airpodspro" : "airpods")
            if NSImage(systemSymbolName: preferred, accessibilityDescription: nil) != nil { return preferred }
        }
        return device.kind.symbol
    }

    static func color(level: Int?, isLow: Bool) -> Color {
        guard level != nil else { return .gray }
        return isLow ? lowColor : .white
    }

    /// "Connected", "Needs matching again" (iPhone), or how long ago it was read.
    static func statusText(_ device: MatchedDevice, connected: Bool, now: Date) -> String {
        if device.needsRematch == true { return String(localized: "Needs matching again") }
        if connected { return String(localized: "Connected") }
        return ageText(device.readAt, now: now)
    }

    static func ageText(_ date: Date?, now: Date) -> String {
        guard let date else { return String(localized: "Not read yet") }
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return String(localized: "Just now") }
        if minutes < 60 { return String(format: String(localized: "%lld min ago"), minutes) }
        let hours = minutes / 60
        if hours < 24 { return String(format: String(localized: "%lld h ago"), hours) }
        return String(format: String(localized: "%lld d ago"), hours / 24)
    }
}

// MARK: - Header strip

struct DeviceHeaderStrip: View {
    @ObservedObject private var model = DeviceBatteryModel.shared
    @ObservedObject private var coordinator = BoringViewCoordinator.shared
    @AppStorage(DeviceBatterySettings.showInHeaderKey) private var showInHeader = true
    @AppStorage(DeviceBatterySettings.lowThresholdKey) private var lowThreshold = DeviceBatterySettings.defaultLowThreshold
    @State private var hovering = false

    static let maxShown = 3

    var body: some View {
        let devices = model.headerDevices
        if showInHeader, !devices.isEmpty {
            Button {
                withAnimation(.smooth) { coordinator.currentView = .devices }
            } label: {
                // The space between the camera and the gear depends on the screen,
                // so show as many devices as fit (up to 3), the rest as "+N".
                // Nothing fits (very wide camera block): show nothing rather than
                // squeezing the gear or the Mac battery.
                ViewThatFits(in: .horizontal) {
                    capsule(row(devices, count: 3))
                    capsule(row(devices, count: 2))
                    capsule(row(devices, count: 1))
                    capsule(row(devices, count: 0))
                    Color.clear.frame(width: 0, height: 0)
                }
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(Text("Device battery"))
            // The gear and the Mac battery get their room first.
            .layoutPriority(-1)
            .transition(.opacity)
        }
    }

    private func capsule(_ content: some View) -> some View {
        content
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(Capsule().fill(coordinator.currentView == .devices || hovering ? Color(nsColor: .secondarySystemFill) : .black))
            .contentShape(Capsule())
    }

    private func row(_ devices: [MatchedDevice], count: Int) -> some View {
        HStack(spacing: 7) {
            if count == 0 {
                // Narrowest: the lowest device's icon and how many there are.
                if let first = devices.first {
                    Image(systemName: DeviceBatteryStyle.symbol(for: first))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(DeviceBatteryStyle.color(level: first.reading?.lowestLevel, isLow: devices.contains { model.isLow($0) }))
                }
                if devices.count > 1 { extra(devices.count - 1) }
            } else {
                ForEach(devices.prefix(count)) { device in
                    item(device)
                }
                if devices.count > count { extra(devices.count - count) }
            }
        }
        .fixedSize()
    }

    private func extra(_ count: Int) -> some View {
        Text(verbatim: "+\(count)")
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .foregroundStyle(.gray)
    }

    private func item(_ device: MatchedDevice) -> some View {
        let level = device.reading?.lowestLevel
        let isLow = model.isLow(device)
        let connected = model.isConnected(device.id)
        return HStack(spacing: 3) {
            Image(systemName: DeviceBatteryStyle.symbol(for: device))
                .font(.system(size: 10, weight: .medium))
            Text(verbatim: level.map(String.init) ?? "–")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(level ?? 0)))
                .animation(.smooth, value: level)
        }
        .foregroundStyle(DeviceBatteryStyle.color(level: level, isLow: isLow))
        .opacity(connected ? 1 : 0.5)
    }
}

// MARK: - Devices page

struct DevicesTabView: View {
    @ObservedObject private var model = DeviceBatteryModel.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Cards rise in one after another when the page opens.
    @State private var appeared = false
    @AppStorage(DeviceBatterySettings.lowThresholdKey) private var lowThreshold = DeviceBatterySettings.defaultLowThreshold

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            Group {
                if model.devices.isEmpty {
                    emptyState
                } else {
                    HStack(alignment: .top, spacing: 2) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 8) {
                                ForEach(Array(model.headerDevices.enumerated()), id: \.element.id) { index, device in
                                    DeviceCard(device: device,
                                               connected: model.isConnected(device.id),
                                               isLow: model.isLow(device),
                                               now: context.date)
                                        .opacity(appeared ? 1 : 0)
                                        .offset(y: appeared ? 0 : 10)
                                        .blur(radius: appeared ? 0 : 4)
                                        .animation(.spring(response: 0.5, dampingFraction: 0.82).delay(Double(min(index, 5)) * 0.05), value: appeared)
                                }
                            }
                            .padding(.horizontal, 6)
                        }
                        // Outside the scroll view, so it stays put however many cards there are.
                        DeviceRefreshButton()
                            .padding(.trailing, 6)
                            .opacity(appeared ? 1 : 0)
                            .animation(.easeOut(duration: 0.3).delay(0.15), value: appeared)
                    }
                }
            }
        }
        .padding(.top, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .transition(.opacity)
        .onAppear {
            if reduceMotion {
                appeared = true
            } else {
                // Next runloop, so the hidden state is drawn first.
                DispatchQueue.main.async { appeared = true }
            }
        }
        .onDisappear { appeared = false }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Spacer(minLength: 0)
            Text("No devices added yet")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
            Text("Add your Bluetooth devices in Settings to see their battery here.")
                .font(.system(size: 12))
                .foregroundStyle(.gray)
                .fixedSize(horizontal: false, vertical: true)
            DeviceTextButton(title: String(localized: "Open Settings"), symbol: "arrow.up.forward") {
                DeviceBatteryModel.openSettings()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DeviceCard: View {
    let device: MatchedDevice
    let connected: Bool
    let isLow: Bool
    let now: Date

    /// Four cards plus the refresh button fit the open notch (the scroll area is about 544 pt).
    static let width: CGFloat = 126

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: DeviceBatteryStyle.symbol(for: device))
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 18)
                Text(verbatim: device.name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .foregroundStyle(.white)

            Text(statusText)
                .font(.system(size: 10))
                .foregroundStyle(.gray)
                .lineLimit(1)

            Spacer(minLength: 0)

            if let reading = device.reading {
                if reading.isEarbuds {
                    VStack(alignment: .leading, spacing: 4) {
                        LevelRow(label: String(localized: "Left"), level: reading.left, isLow: isLow && reading.left == reading.lowestLevel)
                        LevelRow(label: String(localized: "Right"), level: reading.right, isLow: isLow && reading.right == reading.lowestLevel)
                        LevelRow(label: String(localized: "Case"), level: reading.caseLevel, isLow: false,
                                 note: caseNote(reading))
                    }
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(verbatim: reading.single.map(String.init) ?? "–")
                                .font(.system(size: 26, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .contentTransition(.numericText(value: Double(reading.single ?? 0)))
                                .animation(.smooth, value: reading.single)
                            Text(verbatim: "%")
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .foregroundStyle(.gray)
                            if reading.charging == true {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.green)
                            }
                        }
                        .foregroundStyle(DeviceBatteryStyle.color(level: reading.single, isLow: isLow))
                        LevelBar(level: reading.single, isLow: isLow)
                    }
                }
            } else {
                Text("No battery value yet")
                    .font(.system(size: 11))
                    .foregroundStyle(.gray)
            }
        }
        .padding(10)
        .frame(width: Self.width, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.07)))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isLow ? DeviceBatteryStyle.lowColor.opacity(0.6) : .clear, lineWidth: 1)
        )
        .opacity(dimmed ? 0.55 : 1)
    }

    private var statusText: String {
        DeviceBatteryStyle.statusText(device, connected: connected, now: now)
    }

    /// An iPhone is never kept connected; dim it only when its reading is old.
    private var dimmed: Bool {
        if device.source == .ble {
            return device.needsRematch == true || now.timeIntervalSince(device.readAt ?? .distantPast) > 30 * 60
        }
        return !connected
    }

    /// The case is only reported while the earbuds are in it, so it is often older.
    private func caseNote(_ reading: DeviceReading) -> String? {
        guard reading.caseLevel != nil, let caseReadAt = device.caseReadAt,
              let readAt = device.readAt, readAt.timeIntervalSince(caseReadAt) > 60 else { return nil }
        return DeviceBatteryStyle.ageText(caseReadAt, now: now)
    }
}

private struct LevelRow: View {
    let label: String
    let level: Int?
    let isLow: Bool
    var note: String?

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.gray)
                .frame(width: 30, alignment: .leading)
                .lineLimit(1)
            LevelBar(level: level, isLow: isLow)
            Text(verbatim: level.map { "\($0)" } ?? "–")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(DeviceBatteryStyle.color(level: level, isLow: isLow))
                .frame(width: 24, alignment: .trailing)
        }
        .help(note.map { Text($0) } ?? Text(verbatim: ""))
        .opacity(note == nil ? 1 : 0.7)
    }
}

private struct LevelBar: View {
    let level: Int?
    let isLow: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                if let level {
                    Capsule()
                        .fill(isLow ? DeviceBatteryStyle.lowColor : Color.green.opacity(0.85))
                        .frame(width: max(4, geo.size.width * CGFloat(level) / 100))
                }
            }
        }
        .frame(height: 5)
        .animation(.smooth(duration: 0.5), value: level)
    }
}

/// Reads every added device now. Spins while the iPhone's short read is in
/// progress (about 1–2 s; it gives up after 20 s), and at least briefly so a
/// click on Bluetooth-only devices, which read at once, still shows.
private struct DeviceRefreshButton: View {
    @ObservedObject private var phone = PhoneBatteryReader.shared
    @State private var clicked = false
    @State private var hovering = false

    private var busy: Bool { clicked || phone.isReading }

    var body: some View {
        Button {
            guard !busy else { return }
            DeviceBatteryModel.shared.refreshNow()
            clicked = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { clicked = false }
        } label: {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(hovering && !busy ? 0.16 : 0.08))
                if busy {
                    ProgressView()
                        .controlSize(.mini)
                        .environment(\.colorScheme, .dark)
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(hovering ? 1 : 0.7))
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                }
            }
            .frame(width: 26, height: 26)
            .contentShape(Circle())
            .animation(.easeInOut(duration: 0.2), value: busy)
            .animation(.easeOut(duration: 0.15), value: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(Text("Refresh"))
        .accessibilityLabel(Text("Refresh"))
    }
}

private struct DeviceTextButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(.white.opacity(hovering ? 1 : 0.75))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .overlay(Capsule().strokeBorder(Color.white.opacity(hovering ? 0.3 : 0.18), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Closed notch: row under the camera

/// Motion for the row under the camera: the notch grows on a soft spring, the
/// row slides down out of a blur once there is room, and on the way out it
/// blurs away quickly before the notch shrinks back.
enum DeviceBannerMotion {
    static let resize = Animation.spring(response: 0.5, dampingFraction: 0.8)

    static var transition: AnyTransition {
        .asymmetric(
            insertion: .modifier(active: Fx(progress: 0), identity: Fx(progress: 1))
                .animation(.spring(response: 0.45, dampingFraction: 0.78).delay(0.08)),
            removal: .modifier(active: Fx(progress: 0), identity: Fx(progress: 1))
                .animation(.easeIn(duration: 0.18))
        )
    }

    struct Fx: ViewModifier {
        let progress: CGFloat
        func body(content: Content) -> some View {
            content
                .opacity(progress)
                .blur(radius: (1 - progress) * 6)
                .scaleEffect(0.94 + 0.06 * progress, anchor: .top)
                .offset(y: (1 - progress) * -8)
        }
    }
}

struct DeviceClosedBanner: View {
    let banner: DeviceBanner
    @State private var bounce = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .symbolEffect(.bounce, value: bounce)
            Text(verbatim: banner.name)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(0)
            Spacer(minLength: 4)
            levels
                .layoutPriority(1)
                .animation(.smooth, value: banner.reading)
        }
        .foregroundStyle(.gray)
        .padding(.horizontal, 6)
        // Ideal width 0: the row takes the width of the first row instead of widening the notch.
        .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
        .frame(height: 18)
        .padding(.bottom, 10)
        .onAppear {
            guard !reduceMotion else { return }
            // After the row has slid in.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { bounce += 1 }
        }
    }

    private var symbol: String {
        let device = MatchedDevice(id: banner.deviceID, name: banner.name, kind: banner.kind, source: .debug)
        return DeviceBatteryStyle.symbol(for: device)
    }

    private var isLow: Bool { banner.reason == .low }

    @ViewBuilder
    private var levels: some View {
        if let reading = banner.reading, !reading.isEmpty {
            HStack(spacing: 6) {
                if reading.isEarbuds {
                    if let left = reading.left { level(String(localized: "L"), left) }
                    if let right = reading.right { level(String(localized: "R"), right) }
                    if let caseLevel = reading.caseLevel, banner.reason == .connected { level(String(localized: "Case"), caseLevel, highlight: false) }
                } else if let single = reading.single {
                    level(nil, single)
                }
            }
        } else {
            Text("Connected")
                .font(.system(size: 11, weight: .medium))
        }
    }

    private func level(_ label: String?, _ value: Int, highlight: Bool = true) -> some View {
        HStack(spacing: 2) {
            if let label {
                Text(label).font(.system(size: 10))
            }
            Text(verbatim: "\(value)%")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isLow && highlight && value <= DeviceBatterySettings.lowThreshold ? DeviceBatteryStyle.lowColor : .white)
        }
    }
}
