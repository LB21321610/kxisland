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

    private var side: CGFloat { max(0, vm.effectiveClosedNotchHeight - 12) }

    var body: some View {
        HStack {
            ClaudeSparkIcon(isAttention: isAttention)
                .frame(width: side, height: side)

            Rectangle()
                .fill(.black)
                .frame(width: vm.closedNotchSize.width + -cornerRadiusInsets.closed.top)

            Group {
                switch mode {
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

/// Pulsing four-point spark used as the Claude glyph.
struct ClaudeSparkIcon: View {
    var isAttention: Bool = false
    @State private var pulse = false

    var body: some View {
        Image(systemName: isAttention ? "hand.raised.fill" : "sparkle")
            .resizable()
            .scaledToFit()
            .foregroundStyle(isAttention ? ClaudeIslandStyle.attention : ClaudeIslandStyle.accent)
            .scaleEffect(pulse ? 1.0 : 0.78)
            .opacity(pulse ? 1.0 : 0.7)
            .animation(.easeInOut(duration: isAttention ? 0.5 : 0.9).repeatForever(autoreverses: true), value: pulse)
            .onAppear { pulse = true }
    }
}

/// Three dots that light up in turn while Claude works.
struct ClaudeRunningDots: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.35)) { context in
            let step = Int(context.date.timeIntervalSinceReferenceDate / 0.35) % 3
            HStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(ClaudeIslandStyle.accent.opacity(index == step ? 1 : 0.3))
                        .frame(width: 4, height: 4)
                }
            }
        }
    }
}
