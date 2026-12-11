//
//  ClaudeQuotaGauge.swift
//  boringNotch
//
//  kxisland: precision-instrument style Claude usage gauge shown between the
//  camera and the music bars in the closed notch.
//

import SwiftUI

// MARK: - Metrics

enum ClaudeQuotaGaugeMetrics {
    /// 46 pt; 56 pt when the gauges carry a tool glyph (Codex or both tools
    /// chosen), so the glyph, the window and the number still fit.
    static var width: CGFloat {
        ClaudeQuotaSettings.closedProvider == .claude ? 46 : 56
    }
    static let barHeight: CGFloat = 4
    static let rowSpacing: CGFloat = 4
    /// Default spacing of the music HStack the gauge is inserted into.
    static let stackSpacing: CGFloat = 8
    /// Width the notch grows by on each side when the gauge is shown.
    static var slotWidth: CGFloat { width + stackSpacing }
}

// MARK: - Tiers

enum ClaudeQuotaTier: Int, Comparable {
    case plenty
    case watch
    case high
    case critical
    case exhausted

    static let watchThreshold = 50.0
    static let highThreshold = 75.0
    static let criticalThreshold = 90.0
    static let exhaustedThreshold = 100.0

    init(percentage: Double) {
        switch percentage {
        case ..<Self.watchThreshold: self = .plenty
        case ..<Self.highThreshold: self = .watch
        case ..<Self.criticalThreshold: self = .high
        case ..<Self.exhaustedThreshold: self = .critical
        default: self = .exhausted
        }
    }

    /// Colour index 0...3 (critical and exhausted share colours).
    var heat: Double { Double(min(rawValue, 3)) }

    var breathes: Bool { self >= .critical }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

// MARK: - Palettes

struct ClaudeQuotaRGB: Equatable {
    var r: Double
    var g: Double
    var b: Double

    init(hex: UInt32) {
        r = Double((hex >> 16) & 0xFF) / 255
        g = Double((hex >> 8) & 0xFF) / 255
        b = Double(hex & 0xFF) / 255
    }

    init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    func mixed(with other: Self, _ t: Double) -> Self {
        Self(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t)
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }

    /// Blend towards the colour's own grey (Rec. 709 luma), 1 = fully grey.
    func desaturated(_ amount: Double) -> Self {
        let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return mixed(with: Self(r: luma, g: luma, b: luma), amount)
    }
}

struct ClaudeQuotaPalette {
    /// Dark (gradient start) and bright (gradient end) colour for each of the
    /// four colour tiers: plenty, watch, high, critical/exhausted.
    let dark: [ClaudeQuotaRGB]
    let bright: [ClaudeQuotaRGB]

    static func of(_ choice: ClaudeQuotaPaletteChoice) -> Self {
        switch choice {
        case .neon: return neon
        case .signal: return signal
        case .aurora: return aurora
        }
    }

    static let neon = Self(
        dark: [0x00B4FF, 0xFFB800, 0xFF5A00, 0xFF0A54].map(ClaudeQuotaRGB.init(hex:)),
        bright: [0x3DF5FF, 0xFFE53D, 0xFF9A2E, 0xFF4D8D].map(ClaudeQuotaRGB.init(hex:))
    )
    static let signal = Self(
        dark: [0x1FA347, 0xE0B000, 0xE07800, 0xD92A20].map(ClaudeQuotaRGB.init(hex:)),
        bright: [0x30D158, 0xFFD60A, 0xFF9F0A, 0xFF453A].map(ClaudeQuotaRGB.init(hex:))
    )
    static let aurora = Self(
        dark: [0x00E0B0, 0x7B5CFF, 0xE040FB, 0xFF1F5A].map(ClaudeQuotaRGB.init(hex:)),
        bright: [0x3DFFC8, 0xA98BFF, 0xFF6BFF, 0xFF5C85].map(ClaudeQuotaRGB.init(hex:))
    )

    /// Colours at a fractional heat (0...3), interpolated between tiers.
    func colours(heat: Double) -> (dark: ClaudeQuotaRGB, bright: ClaudeQuotaRGB) {
        let clamped = min(max(heat, 0), 3)
        let lower = Int(clamped.rounded(.down))
        let upper = min(lower + 1, 3)
        let t = clamped - Double(lower)
        return (dark[lower].mixed(with: dark[upper], t), bright[lower].mixed(with: bright[upper], t))
    }
}

// MARK: - Gauge

struct ClaudeQuotaGauge: View {
    let reading: ClaudeQuotaReading
    let cachedAt: Date?
    let palette: ClaudeQuotaPaletteChoice
    /// Show what is left (100 - used) instead of what is used, number and bar.
    let showsRemaining: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var alerts = ClaudeQuotaAlertModel.shared

    @State private var heat: Double
    /// Palette crossfade: two slots and a 0 (slot A) ... 1 (slot B) mix.
    @State private var paletteA: ClaudeQuotaPaletteChoice
    @State private var paletteB: ClaudeQuotaPaletteChoice
    @State private var paletteMix: Double = 0
    /// Bumped on every tier increase; each value plays one sweep.
    @State private var sweepID = 0
    /// Bumped when this window's usage alert shows; each value plays one flash.
    @State private var alertFlash = 0
    @State private var alertTint = ClaudeQuotaAlertStyle.low

    init(reading: ClaudeQuotaReading, cachedAt: Date?, palette: ClaudeQuotaPaletteChoice, showsRemaining: Bool = false) {
        self.reading = reading
        self.cachedAt = cachedAt
        self.palette = palette
        self.showsRemaining = showsRemaining
        _heat = State(initialValue: ClaudeQuotaTier(percentage: reading.usedPercentage).heat)
        _paletteA = State(initialValue: palette)
        _paletteB = State(initialValue: palette)
    }

    private var tier: ClaudeQuotaTier { ClaudeQuotaTier(percentage: reading.usedPercentage) }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            let pastReset = reading.isMissing || reading.isPastReset(now: now)
            let stale = pastReset || (reading.cachedAt ?? cachedAt).map { now.timeIntervalSince($0) > ClaudeQuotaSettings.staleAfter } ?? false
            let breathing = tier.breathes && !pastReset && !reduceMotion

            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !breathing)) { frame in
                ClaudeQuotaGaugeFace(
                    heat: heat,
                    paletteMix: paletteMix,
                    paletteA: ClaudeQuotaPalette.of(paletteA),
                    paletteB: ClaudeQuotaPalette.of(paletteB),
                    label: reading.label,
                    labelTint: isLowAlerting(pastReset: pastReset) ? ClaudeQuotaAlertStyle.low : nil,
                    providerGlyph: reading.showsProvider ? Self.glyph(for: reading.provider) : nil,
                    valueText: pastReset ? nil : valueText(now: now),
                    percentValue: shownPercentage,
                    fraction: pastReset ? 0 : min(max(shownPercentage / 100, 0), 1),
                    tickPositions: showsRemaining
                        ? [100 - ClaudeQuotaTier.highThreshold, 100 - ClaudeQuotaTier.criticalThreshold]
                        : [ClaudeQuotaTier.highThreshold, ClaudeQuotaTier.criticalThreshold],
                    numberGlows: tier >= .high && !pastReset,
                    breath: breathPhase(at: frame.date, breathing: breathing, critical: tier.breathes && !pastReset),
                    sweepID: sweepID,
                    reduceMotion: reduceMotion,
                    greyness: stale ? 1 : 0
                )
            }
            .opacity(stale ? 0.4 : 1)
            .animation(.easeInOut(duration: 0.5), value: stale)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText(now: now, pastReset: pastReset))
        }
        .frame(width: ClaudeQuotaGaugeMetrics.width)
        .modifier(ClaudeQuotaAlertFlash(trigger: alertFlash, tint: alertTint))
        .onAppear { flashIfAlerting() }
        .onChange(of: alerts.current?.id) { _, _ in flashIfAlerting() }
        .onChange(of: tier) { oldTier, newTier in
            withAnimation(reduceMotion ? .linear(duration: 0.2) : .easeInOut(duration: 0.6)) {
                heat = newTier.heat
            }
            if newTier > oldTier && !reduceMotion {
                sweepID += 1
            }
        }
        .onChange(of: palette) { _, newPalette in
            let animation: Animation = reduceMotion ? .linear(duration: 0.2) : .easeInOut(duration: 0.6)
            if paletteMix < 0.5 {
                paletteB = newPalette
                withAnimation(animation) { paletteMix = 1 }
            } else {
                paletteA = newPalette
                withAnimation(animation) { paletteMix = 0 }
            }
        }
    }

    /// 20% or less left and the low alert is on: the window label stays tinted.
    private func isLowAlerting(pastReset: Bool) -> Bool {
        alerts.isLowEnabled && !pastReset
            && reading.usedPercentage >= ClaudeQuotaAlertSettings.lowThreshold
    }

    /// This window's alert is showing: flash once (no flash with reduce motion).
    private func flashIfAlerting() {
        guard let alert = alerts.current, alert.matches(reading), !reduceMotion else { return }
        alertTint = alert.isUsedUp ? ClaudeQuotaAlertStyle.usedUp : ClaudeQuotaAlertStyle.low
        alertFlash += 1
        sweepID += 1
    }

    /// Breathing glow strength: nil when not critical; fixed 0.5 with reduce motion;
    /// otherwise 0...1 easing back and forth, 1.2 s each way.
    private func breathPhase(at date: Date, breathing: Bool, critical: Bool) -> Double? {
        guard critical else { return nil }
        guard breathing else { return 0.5 }
        let t = date.timeIntervalSinceReferenceDate / 1.2 * .pi
        return (1 - cos(t)) / 2
    }

    /// Used or remaining percentage, per the setting (tiers always use "used").
    private var shownPercentage: Double {
        showsRemaining ? max(0, 100 - reading.usedPercentage) : reading.usedPercentage
    }

    private var roundedUsed: Int { min(Int(reading.usedPercentage.rounded()), 99) }

    private func valueText(now: Date) -> String {
        guard tier == .exhausted else {
            return "\(showsRemaining ? 100 - roundedUsed : roundedUsed)"
        }
        guard let resetsAt = reading.resetsAt else { return "100" }
        return Self.countdown(until: resetsAt, now: now)
    }

    static func countdown(until resetsAt: Date, now: Date) -> String {
        let remaining = max(0, Int(resetsAt.timeIntervalSince(now)))
        let minutes = (remaining + 59) / 60
        if minutes >= 24 * 60 {
            return "\(minutes / (24 * 60))d"
        }
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    /// SF Symbol drawn before the label when gauges of both tools are shown.
    static func glyph(for provider: ClaudeQuotaReading.Provider) -> String {
        provider == .codex ? "chevron.left.forwardslash.chevron.right" : "sparkle"
    }

    private func accessibilityText(now: Date, pastReset: Bool) -> String {
        let window = reading.spokenWindow
        let tool = reading.providerName
        if reading.isMissing {
            return String(localized: "\(tool) \(window) usage not available")
        }
        if pastReset {
            return String(localized: "\(tool) \(window) usage unknown, waiting for new data")
        }
        let percent = showsRemaining
            ? String(localized: "\(Int(shownPercentage.rounded()))% left")
            : "\(Int(reading.usedPercentage.rounded()))%"
        guard tier == .exhausted, let resetsAt = reading.resetsAt else {
            return String(localized: "\(tool) \(window) usage \(percent)")
        }
        let minutes = max(0, Int(resetsAt.timeIntervalSince(now)) + 59) / 60
        let hours = minutes / 60
        let rest = minutes % 60
        return String(localized: "\(tool) \(window) usage \(percent), resets in \(hours) h \(rest) min")
    }
}

/// The drawn gauge. `Animatable` so heat and palette mix are interpolated
/// every frame (no `Color.mix` on macOS 14).
private struct ClaudeQuotaGaugeFace: View, Animatable {
    var heat: Double
    var paletteMix: Double
    let paletteA: ClaudeQuotaPalette
    let paletteB: ClaudeQuotaPalette
    let label: String
    /// Low-usage alert colour for the window label, or nil.
    let labelTint: Color?
    /// Provider glyph (SF Symbol) before the label, or nil.
    let providerGlyph: String?
    /// Number shown; nil means "—" (reset time passed).
    let valueText: String?
    let percentValue: Double
    let fraction: Double
    /// Threshold tick marks, in percent of the bar width.
    let tickPositions: [Double]
    let numberGlows: Bool
    /// Critical glow strength 0...1, nil when not critical.
    let breath: Double?
    let sweepID: Int
    let reduceMotion: Bool

    /// Stale data: 0 = full colour, 1 = grey. Animated with the stale opacity.
    var greyness: Double

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, Double> {
        get { AnimatablePair(AnimatablePair(heat, paletteMix), greyness) }
        set {
            heat = newValue.first.first
            paletteMix = newValue.first.second
            greyness = newValue.second
        }
    }

    private var colours: (dark: Color, bright: Color) {
        let a = paletteA.colours(heat: heat)
        let b = paletteB.colours(heat: heat)
        return (
            a.dark.mixed(with: b.dark, paletteMix).desaturated(greyness).color,
            a.bright.mixed(with: b.bright, paletteMix).desaturated(greyness).color
        )
    }

    /// 0 below high, rising to 1 at high: number glow fades in with the colour.
    private var numberGlowStrength: Double {
        numberGlows ? min(max(heat - 1, 0), 1) : 0
    }

    var body: some View {
        let colours = colours
        let width = ClaudeQuotaGaugeMetrics.width
        let barHeight = ClaudeQuotaGaugeMetrics.barHeight
        let fillWidth = width * fraction
        let fillAnimation: Animation = reduceMotion
            ? .linear(duration: 0.2)
            : .spring(response: 0.6, dampingFraction: 0.85)

        VStack(alignment: .trailing, spacing: ClaudeQuotaGaugeMetrics.rowSpacing) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 1.5) {
                    if let providerGlyph {
                        Image(systemName: providerGlyph)
                            .font(.system(size: 6.5, weight: .heavy))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    Text(label)
                        .font(.system(size: 8, weight: .bold))
                        .tracking(providerGlyph == nil ? 0.8 : 0.3)
                        .foregroundStyle(labelTint ?? .white.opacity(0.5))
                }
                .fixedSize()
                Spacer(minLength: 0)
                numberText
                    .foregroundStyle(colours.bright)
                    .shadow(color: colours.bright.opacity(numberGlowStrength), radius: 3)
                    .opacity(breath.map { 0.5 + 0.5 * $0 } ?? 1)
            }
            .frame(width: width)

            ZStack(alignment: .leading) {
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(.white.opacity(0.12))
                    Rectangle()
                        .fill(LinearGradient(colors: [colours.dark, colours.bright], startPoint: .leading, endPoint: .trailing))
                        .frame(width: fillWidth)
                        .animation(fillAnimation, value: fraction)
                    ForEach(tickPositions, id: \.self) { threshold in
                        Rectangle()
                            .fill(.white.opacity(0.3))
                            .frame(width: 1)
                            .offset(x: width * threshold / 100 - 0.5)
                    }
                    if sweepID > 0 {
                        ClaudeQuotaSweep(width: width)
                            .id(sweepID)
                    }
                }
                .frame(width: width, height: barHeight)
                .clipShape(RoundedRectangle(cornerRadius: barHeight / 2))
                .shadow(
                    color: colours.bright.opacity(breath.map { 0.15 + 0.85 * $0 } ?? 0),
                    radius: breath.map { 2 + 4 * $0 } ?? 3
                )

                Circle()
                    .fill(.white)
                    .frame(width: 6, height: 6)
                    .shadow(color: colours.bright, radius: 3)
                    .offset(x: fillWidth - 3)
                    .opacity(fraction > 0 ? 1 : 0)
                    .animation(fillAnimation, value: fraction)
            }
            .frame(width: width, height: barHeight)
        }
    }

    @ViewBuilder
    private var numberText: some View {
        if let valueText {
            let isPercent = valueText.allSatisfy(\.isNumber)
            (Text(valueText)
                .font(.system(size: 12, weight: .bold, design: .monospaced).monospacedDigit())
             + Text(isPercent ? "%" : "")
                .font(.system(size: 8, weight: .bold, design: .monospaced)))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText(value: percentValue))
                .animation(.snappy, value: valueText)
        } else {
            Text("—")
                .font(.system(size: 12, weight: .bold, design: .monospaced))
        }
    }
}

/// One left-to-right highlight pass, played when the view appears.
private struct ClaudeQuotaSweep: View {
    let width: CGFloat
    @State private var progress: CGFloat = 0

    var body: some View {
        let bandWidth = width * 0.4
        LinearGradient(
            colors: [.white.opacity(0), .white.opacity(0.95), .white.opacity(0)],
            startPoint: .leading, endPoint: .trailing
        )
        .frame(width: bandWidth)
        .offset(x: -bandWidth + (width + bandWidth) * progress)
        .onAppear {
            withAnimation(.easeOut(duration: 0.9)) { progress = 1 }
        }
    }
}

// MARK: - Preview

#Preview("Quota gauge") {
    let percentages: [Double] = [12, 62, 82, 95, 100]
    VStack(alignment: .leading, spacing: 14) {
        ForEach(ClaudeQuotaPaletteChoice.allCases) { palette in
            HStack(spacing: 18) {
                Text(palette.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 50, alignment: .leading)
                ForEach(percentages, id: \.self) { percentage in
                    ClaudeQuotaGauge(
                        reading: ClaudeQuotaReading(
                            kind: .fiveHour,
                            usedPercentage: percentage,
                            resetsAt: Date().addingTimeInterval(102 * 60)
                        ),
                        cachedAt: Date(),
                        palette: palette
                    )
                }
            }
        }
    }
    .padding(20)
    .background(.black)
}
