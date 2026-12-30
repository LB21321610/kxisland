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
    static let barHeight: CGFloat = 4
    static let rowSpacing: CGFloat = 4
}

/// The closed notch's gauges and the room they take: half of them left of the
/// camera, half right of it (the odd one right). Both sides are equally wide,
/// so the camera gap stays centred. From three gauges on each one is smaller.
struct QuotaClosedLayout: Equatable {
    /// Default spacing of the HStacks the gauges are inserted into.
    static let stackSpacing: CGFloat = 8
    /// The mark beside a number, with the space after it.
    static let markWidth: CGFloat = 14
    static let narrowBarWidth: CGFloat = 48

    let left: [ClaudeQuotaReading]
    let right: [ClaudeQuotaReading]
    /// Several AIs are chosen: each number says whose it is.
    let showsMarks: Bool

    init(_ readings: [ClaudeQuotaReading], showsMarks: Bool = false) {
        left = Array(readings.prefix(readings.count / 2))
        right = Array(readings.dropFirst(readings.count / 2))
        self.showsMarks = showsMarks
    }

    var isEmpty: Bool { right.isEmpty }
    /// Between two gauges on one side.
    static func itemSpacing(_ style: ClaudeQuotaGaugeStyle) -> CGFloat { style == .number ? 6 : 8 }
    var count: Int { left.count + right.count }
    var isCompact: Bool { count > 2 }

    /// The size of a number with its line (`side`: the album art's), nil for bars.
    func numberSize(_ side: CGFloat, style: ClaudeQuotaGaugeStyle) -> CGSize? {
        guard style == .number else { return nil }
        let height = isCompact ? (side * 0.9).rounded() : side
        return CGSize(width: (height * 1.3).rounded(), height: height)
    }

    /// 46 pt; 60 pt when the bars carry a mark, less without the window's name.
    var barWidth: CGFloat {
        right.first?.showsProvider != true ? 46 : isCompact ? Self.narrowBarWidth : 60
    }

    func sideWidth(side: CGFloat, style: ClaudeQuotaGaugeStyle) -> CGFloat {
        guard !isEmpty else { return 0 }
        let gauge = numberSize(side, style: style).map { $0.width + (showsMarks ? Self.markWidth : 0) } ?? barWidth
        return CGFloat(right.count) * (gauge + Self.itemSpacing(style)) - Self.itemSpacing(style)
    }

    /// Width the notch grows by on each side.
    func slotWidth(side: CGFloat, style: ClaudeQuotaGaugeStyle) -> CGFloat {
        isEmpty ? 0 : sideWidth(side: side, style: style) + Self.stackSpacing
    }

    /// Room for the gauges and their spacing in a closed row of three other
    /// pieces that are `content` wide together: the notch's window has a fixed width.
    static func room(beside content: CGFloat) -> CGFloat {
        windowSize.width - 2 * cornerRadiusInsets.closed.bottom - 2 * stackSpacing - content
    }

    /// As many of the gauges, the first chosen ones, as fit in `room`.
    func fitting(_ room: CGFloat, side: CGFloat, style: ClaudeQuotaGaugeStyle) -> Self {
        var layout = self
        while !layout.isEmpty, 2 * layout.slotWidth(side: side, style: style) > room {
            layout = Self((layout.left + layout.right).dropLast(), showsMarks: showsMarks)
        }
        return layout
    }

    /// Empty space at the far left that makes up for the missing gauge there; nil when there is none missing.
    func spacerWidth(side: CGFloat, style: ClaudeQuotaGaugeStyle) -> CGFloat? {
        guard left.count < right.count else { return nil }
        let width = sideWidth(side: side, style: style)
        // Beside other gauges, the spacer's own stack spacing counts too.
        return left.isEmpty ? width : (width + Self.itemSpacing(style)) / CGFloat(right.count) - Self.stackSpacing
    }
}

/// Whose gauge it is: the AI's icon in one colour, or the first letter of the
/// name for a source without one.
struct QuotaMark: View {
    @ObservedObject private var quota = ClaudeQuotaModel.shared
    @ObservedObject private var sources = QuotaSourceModel.shared
    let provider: ClaudeQuotaReading.Provider
    var size: CGFloat = 12
    /// No name beside it: the letter stands in for an icon that another AI in the closed notch has too.
    var isAlone = false

    var body: some View {
        Group {
            if let icon {
                Image("AIIcons/" + icon).resizable().scaledToFit()
            } else {
                Text(verbatim: provider.name.prefix(1).uppercased())
                    .font(.system(size: size * 0.75, weight: .heavy, design: .rounded))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var icon: String? {
        switch provider {
        case .claude: return "claude"
        case .codex: return "codex"
        case let .source(id, _):
            // Models counted apart have ids of their own: "<source>.<pool>".
            guard let source = sources.sources.first(where: { id == $0.id || id.hasPrefix($0.id + ".") }),
                  let icon = source.kind.iconName(backend: source.backend) else { return nil }
            return isAlone && isLetterClearer(than: icon, for: source) ? nil : icon
        }
    }

    /// Another source in the closed notch has the same icon and a name with another first letter.
    private func isLetterClearer(than icon: String, for source: QuotaSource) -> Bool {
        sources.sources.contains { other in
            other.id != source.id && quota.closedShown.contains { $0.sourceID == other.id }
                && other.kind.iconName(backend: other.backend) == icon
                && other.name.prefix(1).uppercased() != source.name.prefix(1).uppercased()
        }
    }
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
    /// kxisland: draw a number with a line, this large, instead of the bar (nil: the bar).
    let numberSize: CGSize?
    let barWidth: CGFloat
    /// Whose gauge it is, beside the number.
    let showsMark: Bool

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

    init(reading: ClaudeQuotaReading, cachedAt: Date?, palette: ClaudeQuotaPaletteChoice, showsRemaining: Bool = false, numberSize: CGSize? = nil, barWidth: CGFloat = 46, showsMark: Bool = false) {
        self.reading = reading
        self.cachedAt = cachedAt
        self.palette = palette
        self.showsRemaining = showsRemaining
        self.numberSize = numberSize
        self.barWidth = barWidth
        self.showsMark = showsMark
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
            let breath: GaugeBreath = !tier.breathes || pastReset ? .none : reduceMotion ? .held : .moving

            Group {
            if let numberSize {
                HStack(spacing: 0) {
                if showsMark {
                    QuotaMark(provider: reading.provider, isAlone: true)
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: QuotaClosedLayout.markWidth, alignment: .leading)
                }
                ClaudeQuotaNumberFace(
                    width: numberSize.width,
                    height: numberSize.height,
                    heat: heat,
                    paletteMix: paletteMix,
                    paletteA: ClaudeQuotaPalette.of(paletteA),
                    paletteB: ClaudeQuotaPalette.of(paletteB),
                    valueText: pastReset ? nil : shortValueText(now: now),
                    showsPercent: reading.balance == nil,
                    percentValue: shownPercentage,
                    fraction: pastReset ? 0 : shownFraction,
                    isLow: isLowAlerting(pastReset: pastReset) || (tier >= .critical && !pastReset),
                    breath: breath,
                    reduceMotion: reduceMotion,
                    greyness: stale ? 1 : 0
                )
                }
            } else {
            ClaudeQuotaGaugeFace(
                width: barWidth,
                heat: heat,
                paletteMix: paletteMix,
                paletteA: ClaudeQuotaPalette.of(paletteA),
                paletteB: ClaudeQuotaPalette.of(paletteB),
                // The narrow bar has no room for the window's name.
                label: reading.balance?.symbol ?? (barWidth == QuotaClosedLayout.narrowBarWidth ? "" : reading.label),
                labelTint: isLowAlerting(pastReset: pastReset) ? ClaudeQuotaAlertStyle.low : nil,
                provider: reading.showsProvider ? reading.provider : nil,
                valueText: pastReset ? nil : valueText(now: now),
                showsPercent: reading.balance == nil,
                percentValue: shownPercentage,
                fraction: pastReset ? 0 : shownFraction,
                tickPositions: reading.balance != nil ? [] : showsRemaining
                    ? [100 - ClaudeQuotaTier.highThreshold, 100 - ClaudeQuotaTier.criticalThreshold]
                    : [ClaudeQuotaTier.highThreshold, ClaudeQuotaTier.criticalThreshold],
                numberGlows: tier >= .high && !pastReset,
                breath: breath,
                sweepID: sweepID,
                reduceMotion: reduceMotion,
                greyness: stale ? 1 : 0
            )
            }
            }
            .opacity(stale ? 0.4 : 1)
            .animation(.easeInOut(duration: 0.5), value: stale)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText(now: now, pastReset: pastReset))
        }
        .frame(width: numberSize.map { $0.width + (showsMark ? QuotaClosedLayout.markWidth : 0) } ?? barWidth, height: numberSize?.height)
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
        guard let alert = alerts.current, alert.isWarning, alert.matches(reading), !reduceMotion else { return }
        alertTint = alert.tint
        alertFlash += 1
        sweepID += 1
    }

    /// Used or remaining percentage, per the setting (tiers always use "used").
    private var shownPercentage: Double {
        showsRemaining ? max(0, 100 - reading.usedPercentage) : reading.usedPercentage
    }

    /// Length of the bar or line. A balance always draws what is left.
    private var shownFraction: Double {
        reading.balance?.fraction ?? min(max(shownPercentage / 100, 0), 1)
    }

    private var roundedUsed: Int { min(Int(reading.usedPercentage.rounded()), 99) }

    private func valueText(now: Date) -> String {
        if let balance = reading.balance { return balance.shortText }
        guard tier == .exhausted else {
            return "\(showsRemaining ? 100 - roundedUsed : roundedUsed)"
        }
        guard let resetsAt = reading.resetsAt else { return showsRemaining ? "0" : "100" }
        return Self.countdown(until: resetsAt, now: now)
    }

    /// The large number: the percentage, or when used up the time to the
    /// reset in one unit ("42m", "3h", "2d"), which fits over the line.
    private func shortValueText(now: Date) -> String {
        if let balance = reading.balance {
            // The sign tells money from a percentage; long amounts leave it out to stay readable.
            let text = balance.symbol + balance.shortText
            return text.count <= 4 ? text : balance.shortText
        }
        guard tier == .exhausted else {
            return "\(showsRemaining ? 100 - roundedUsed : roundedUsed)"
        }
        guard let resetsAt = reading.resetsAt else { return showsRemaining ? "0" : "100" }
        return Self.shortCountdown(until: resetsAt, now: now)
    }

    static func shortCountdown(until resetsAt: Date, now: Date) -> String {
        let minutes = (max(0, Int(resetsAt.timeIntervalSince(now))) + 59) / 60
        if minutes >= 24 * 60 { return "\(minutes / (24 * 60))d" }
        if minutes >= 60 { return "\((minutes + 30) / 60)h" }
        return "\(minutes)m"
    }

    static func countdown(until resetsAt: Date, now: Date) -> String {
        let remaining = max(0, Int(resetsAt.timeIntervalSince(now)))
        let minutes = (remaining + 59) / 60
        if minutes >= 24 * 60 {
            return "\(minutes / (24 * 60))d"
        }
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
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
        if let balance = reading.balance {
            return String(localized: "\(tool) balance \(balance.text)")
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
    let width: CGFloat
    var heat: Double
    var paletteMix: Double
    let paletteA: ClaudeQuotaPalette
    let paletteB: ClaudeQuotaPalette
    let label: String
    /// Low-usage alert colour for the window label, or nil.
    let labelTint: Color?
    /// Whose gauge it is, before the label, or nil.
    let provider: ClaudeQuotaReading.Provider?
    /// Number shown; nil means "—" (reset time passed).
    let valueText: String?
    /// Off for a balance: its number is an amount.
    let showsPercent: Bool
    let percentValue: Double
    let fraction: Double
    /// Threshold tick marks, in percent of the bar width.
    let tickPositions: [Double]
    let numberGlows: Bool
    let breath: GaugeBreath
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
        let barHeight = ClaudeQuotaGaugeMetrics.barHeight
        let fillWidth = width * fraction
        let fillAnimation: Animation = reduceMotion
            ? .linear(duration: 0.2)
            : .spring(response: 0.6, dampingFraction: 0.85)

        VStack(alignment: .trailing, spacing: ClaudeQuotaGaugeMetrics.rowSpacing) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 1.5) {
                    if let provider {
                        QuotaMark(provider: provider, size: 10, isAlone: true)
                            .foregroundStyle(.white.opacity(0.85))
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1.5 }
                    }
                    Text(label)
                        .font(.system(size: 8, weight: .bold))
                        .tracking(provider == nil ? 0.8 : 0.3)
                        .foregroundStyle(labelTint ?? .white.opacity(0.5))
                }
                .fixedSize()
                Spacer(minLength: 0)
                // Laid out here, drawn by the breathing layer on top.
                numberText
                    .hidden()
                    .overlay {
                        GaugeBreathing(breath, .fade) {
                            numberText
                                .foregroundStyle(colours.bright)
                                .shadow(color: colours.bright.opacity(numberGlowStrength), radius: 3)
                        }
                    }
            }
            .frame(width: width)

            ZStack(alignment: .leading) {
                GaugeBreathing(breath, .glow(NSColor(colours.bright))) {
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
                }
                .frame(width: width, height: barHeight)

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
            let isPercent = showsPercent && valueText.allSatisfy(\.isNumber)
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
