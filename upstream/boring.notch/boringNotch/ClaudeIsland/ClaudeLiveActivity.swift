//
//  ClaudeLiveActivity.swift
//  boringNotch
//
//  kxisland: small indicator shown on both sides of the closed notch while
//  Claude is running (or waiting for you).
//

import SwiftUI

enum ClaudeLiveActivityMode: Equatable {
    case attention(count: Int)
    case running(count: Int)
}

enum ClaudeLiveActivitySettings {
    static let enabledKey = "kxisland.claudeLiveActivityEnabled"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }
}

extension ClaudeIslandModel {
    /// What the closed notch should show for Claude, ignoring other activities.
    var closedActivityMode: ClaudeLiveActivityMode? {
        guard ClaudeLiveActivitySettings.isEnabled else { return nil }
        if attentionCount > 0 { return .attention(count: attentionCount) }
        let running = runningCount
        if running > 0 { return .running(count: running) }
        return nil
    }

    var closedActivityNeedsAttention: Bool {
        if case .attention = closedActivityMode { return true }
        return false
    }
}

enum ClaudeIslandStyle {
    static let accent = Color(red: 0.85, green: 0.47, blue: 0.34)   // Claude orange
    static let attention = Color(red: 1.0, green: 0.78, blue: 0.28)
}

struct ClaudeLiveActivity: View {
    @EnvironmentObject var vm: BoringViewModel
    let mode: ClaudeLiveActivityMode
    /// The notch buddy stands where the dots are; how many run is then on Claude's mark.
    var lendsLastPlace = false

    private var side: CGFloat { max(0, vm.effectiveClosedNotchHeight - 12) }

    var body: some View {
        HStack {
            ClaudeQuotaMirrorSpacer()

            ClaudeSparkIcon(isAttention: isAttention)
                .frame(width: side, height: side)
                .overlay(alignment: .bottomTrailing) {
                    if lendsLastPlace, case let .running(count) = mode, count > 1 { countBadge(count) }
                }

            ClaudeQuotaGaugeSlot(position: .left)

            Rectangle()
                .fill(.black)
                .frame(width: vm.closedNotchSize.width + -cornerRadiusInsets.closed.top)

            ClaudeQuotaGaugeSlot(position: .right)

            Group {
                switch mode {
                case .running where lendsLastPlace:
                    Color.clear
                case let .attention(count):
                    Image(systemName: count > 1 ? "\(min(count, 50)).circle.fill" : "exclamationmark.circle.fill")
                        .font(.system(size: max(10, side * 0.7), weight: .bold))
                        .foregroundStyle(ClaudeIslandStyle.attention)
                case let .running(count):
                    if count > 1 {
                        Text("\(count)")
                            .font(.system(size: max(9, side * 0.6), weight: .semibold, design: .rounded))
                            .foregroundStyle(ClaudeIslandStyle.accent)
                    } else {
                        ClaudeRunningDots()
                    }
                }
            }
            .frame(width: side, height: side)
        }
        .frame(height: vm.effectiveClosedNotchHeight, alignment: .center)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private func countBadge(_ count: Int) -> some View {
        Text("\(count)")
            .font(.system(size: max(8, side * 0.5), weight: .bold, design: .rounded))
            .foregroundStyle(ClaudeIslandStyle.accent)
            .padding(.horizontal, 2)
            .background(.black, in: Capsule())
            .offset(x: side * 0.25, y: side * 0.2)
    }

    private var isAttention: Bool {
        if case .attention = mode { return true }
        return false
    }

    private var accessibilityText: String {
        switch mode {
        case let .attention(count): return String(localized: "Claude needs you (\(count))")
        case let .running(count): return String(localized: "Claude running (\(count))")
        }
    }
}

/// kxisland: Claude's state on the corner of the album art while music plays
/// (the music row keeps its width and its audio bars): Claude's orange mark
/// while it runs, a yellow raised hand while it waits for you.
struct ClaudeAlbumBadge: View {
    @ObservedObject private var model = ClaudeIslandModel.shared
    /// Album art side; the badge scales with it.
    let artSide: CGFloat

    private var diameter: CGFloat { max(9, min(14, artSide * 0.58)) }

    var body: some View {
        if let mode = model.closedActivityMode {
            let attention: Bool = { if case .attention = mode { return true }; return false }()
            ZStack {
                Circle().fill(.black)
                ClaudeSparkIcon(isAttention: attention)
                    .frame(width: diameter * 0.68, height: diameter * 0.68)
            }
            .frame(width: diameter, height: diameter)
            .offset(x: diameter * 0.35, y: diameter * 0.35)
            .transition(.scale(scale: 0.5).combined(with: .opacity))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.accessibilityText(mode))
            .allowsHitTesting(false)
        }
    }

    static func accessibilityText(_ mode: ClaudeLiveActivityMode) -> String {
        switch mode {
        case let .attention(count): return String(localized: "Claude needs you (\(count))")
        case let .running(count): return String(localized: "Claude running (\(count))")
        }
    }
}

/// kxisland: the closed notch with nothing else to show (no music, no Claude
/// indicator): just the usage gauges either side of the camera, and room for
/// the notch buddy if that is turned on (ContentView draws it over the notch).
/// Across from the buddy stands the mark of the AI the gauges are for.
struct ClaudeQuotaIdleActivity: View {
    @ObservedObject private var quota = ClaudeQuotaModel.shared
    @EnvironmentObject var vm: BoringViewModel
    let hasBuddy: Bool

    private var side: CGFloat { max(0, vm.effectiveClosedNotchHeight - 12) }

    var body: some View {
        HStack {
            ClaudeQuotaMirrorSpacer()

            if hasBuddy {
                ZStack {
                    if let provider = markedProvider {
                        QuotaMark(provider: provider, size: side * 0.8)
                            .foregroundStyle(provider == .claude ? ClaudeIslandStyle.accent : .white.opacity(0.85))
                    }
                }
                .frame(width: side, height: side)
            }

            ClaudeQuotaGaugeSlot(position: .left)

            Rectangle()
                .fill(.black)
                .frame(width: vm.closedNotchSize.width + -cornerRadiusInsets.closed.top)

            ClaudeQuotaGaugeSlot(position: .right)

            if hasBuddy {
                Color.clear.frame(width: side, height: side)
            }
        }
        .frame(height: vm.effectiveClosedNotchHeight, alignment: .center)
    }

    /// The only AI shown; nil when the gauges say themselves whose they are.
    private var markedProvider: ClaudeQuotaReading.Provider? {
        let layout = quota.closedLayout
        guard !layout.showsMarks, let reading = layout.right.first,
              quota.style == .number || !reading.showsProvider else { return nil }
        return reading.provider
    }
}

/// The gauges on one side of the camera, in a row.
struct QuotaGaugeRow: View {
    enum Position { case left, right }

    let layout: QuotaClosedLayout
    let position: Position
    /// The album art's width.
    let side: CGFloat
    @ObservedObject private var quota = ClaudeQuotaModel.shared

    var body: some View {
        let readings = position == .left ? layout.left : layout.right
        HStack(spacing: QuotaClosedLayout.itemSpacing(quota.style)) {
            ForEach(readings, id: \.provider.storageKey) { reading in
                ClaudeQuotaGauge(
                    reading: reading,
                    cachedAt: quota.snapshot?.cachedAt,
                    palette: quota.palette,
                    showsRemaining: quota.value == .remaining,
                    numberSize: layout.numberSize(side, style: quota.style),
                    barWidth: layout.barWidth,
                    showsMark: layout.showsMarks
                )
                .transition(
                    .opacity.combined(with: .scale(scale: 0.9, anchor: position == .left ? .trailing : .leading))
                        .animation(.easeInOut(duration: 0.35))
                )
            }
        }
    }
}

/// The usage gauges beside the camera in the closed notch; empty when that side has none.
struct ClaudeQuotaGaugeSlot: View {
    @ObservedObject private var quota = ClaudeQuotaModel.shared
    @EnvironmentObject var vm: BoringViewModel
    let position: QuotaGaugeRow.Position
    /// See QuotaClosedLayout.room; the slots and the spacer of a row get the same.
    var room: CGFloat = .infinity

    var body: some View {
        let side = max(0, vm.effectiveClosedNotchHeight - 12)
        let layout = quota.closedLayout.fitting(room, side: side, style: quota.style)
        if !(position == .left ? layout.left : layout.right).isEmpty {
            QuotaGaugeRow(layout: layout, position: position, side: side)
        }
    }
}

/// With an odd number of gauges, makes up for the missing one with empty space
/// on the far left so the camera gap stays centred under the notch.
struct ClaudeQuotaMirrorSpacer: View {
    @ObservedObject private var quota = ClaudeQuotaModel.shared
    @EnvironmentObject var vm: BoringViewModel
    var room: CGFloat = .infinity

    var body: some View {
        let side = max(0, vm.effectiveClosedNotchHeight - 12)
        if let width = quota.closedLayout.fitting(room, side: side, style: quota.style).spacerWidth(side: side, style: quota.style) {
            Color.clear.frame(width: width, height: 1)
        }
    }
}
