//
//  ClaudeQuotaNumber.swift
//  boringNotch
//
//  kxisland: the closed-notch usage gauge drawn as a large number over a thin
//  line. Same colours, greying and breathing as the bar (ClaudeQuotaGauge
//  picks one or the other).
//

import SwiftUI

struct ClaudeQuotaNumberFace: View, Animatable {
    let width: CGFloat
    /// The album art's height.
    let height: CGFloat
    var heat: Double
    var paletteMix: Double
    let paletteA: ClaudeQuotaPalette
    let paletteB: ClaudeQuotaPalette
    /// Number shown; nil means "—" (reset time passed or no data).
    let valueText: String?
    /// Off for a balance: its number is an amount.
    let showsPercent: Bool
    let percentValue: Double
    let fraction: Double
    /// Little is left: the number takes the line's colour.
    let isLow: Bool
    let breath: GaugeBreath
    let reduceMotion: Bool
    /// Stale data: 0 = full colour, 1 = grey.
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

    private var fontSize: CGFloat { height * 0.62 }
    private var lineHeight: CGFloat { max(2, height * 0.125) }

    var body: some View {
        let colours = colours
        let fillAnimation: Animation = reduceMotion
            ? .linear(duration: 0.2)
            : .spring(response: 0.6, dampingFraction: 0.85)

        VStack(spacing: height * 0.2) {
            numberText
                .foregroundStyle(isLow ? colours.bright : .white)
                // A whole line's height, or the text shrinks; laid out as high as the digits.
                .frame(width: width, height: fontSize * 1.4)
                .frame(height: fontSize * 0.72)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.2))

                GaugeBreathing(breath, .glow(NSColor(colours.bright))) {
                    Capsule()
                        .fill(LinearGradient(colors: [colours.dark, colours.bright], startPoint: .leading, endPoint: .trailing))
                        // Never shorter than a dot, unless nothing is left.
                        .frame(width: fraction > 0 ? max(lineHeight, width * fraction) : 0)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .animation(fillAnimation, value: fraction)
                }
            }
            .frame(width: width, height: lineHeight)
        }
        .frame(width: width, height: height)
    }

    private var numberText: some View {
        let isPercent = showsPercent && valueText?.allSatisfy(\.isNumber) == true
        return (Text(valueText ?? "—")
            .font(.system(size: fontSize, weight: .bold, design: .rounded).monospacedDigit())
            + Text(isPercent ? "%" : "")
            .font(.system(size: fontSize * 0.6, weight: .bold, design: .rounded)))
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            .contentTransition(.numericText(value: percentValue))
            .animation(.snappy, value: valueText)
    }
}

#Preview("Quota number") {
    let percentages: [Double] = [12, 62, 82, 95, 100]
    HStack(spacing: 14) {
        ForEach(percentages, id: \.self) { percentage in
            ClaudeQuotaGauge(
                reading: ClaudeQuotaReading(
                    kind: .fiveHour,
                    usedPercentage: percentage,
                    resetsAt: Date().addingTimeInterval(102 * 60)
                ),
                cachedAt: Date(),
                palette: .neon,
                numberSize: CGSize(width: 26, height: 20)
            )
        }
    }
    .padding(20)
    .background(.black)
}
