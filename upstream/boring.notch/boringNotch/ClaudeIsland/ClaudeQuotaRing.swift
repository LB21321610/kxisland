//
//  ClaudeQuotaRing.swift
//  boringNotch
//
//  kxisland: the closed-notch usage gauge drawn as a small ring, as wide as
//  the album art, with the number inside. Same colours, greying and
//  breathing as the bar (ClaudeQuotaGauge picks one or the other).
//

import SwiftUI

struct ClaudeQuotaRingFace: View, Animatable {
    let side: CGFloat
    var heat: Double
    var paletteMix: Double
    let paletteA: ClaudeQuotaPalette
    let paletteB: ClaudeQuotaPalette
    /// Number shown; nil means "—" (reset time passed or no data).
    let valueText: String?
    let percentValue: Double
    let fraction: Double
    /// Low-usage alert colour for the number, or nil.
    let numberTint: Color?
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

    private var lineWidth: CGFloat { max(2, side * 0.12) }

    var body: some View {
        let colours = colours
        let fillAnimation: Animation = reduceMotion
            ? .linear(duration: 0.2)
            : .spring(response: 0.6, dampingFraction: 0.85)
        let inset = lineWidth / 2

        ZStack {
            Circle()
                .inset(by: inset)
                .stroke(.white.opacity(0.14), lineWidth: lineWidth)

            GaugeBreathing(breath, .glow(NSColor(colours.bright))) {
                Circle()
                    .inset(by: inset)
                    .trim(from: 0, to: fraction)
                    .stroke(
                        AngularGradient(
                            colors: [colours.dark, colours.bright],
                            center: .center,
                            startAngle: .degrees(0),
                            endAngle: .degrees(max(1, 360 * fraction))
                        ),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(fillAnimation, value: fraction)
                    .frame(width: side, height: side)
            }
            .frame(width: side, height: side)

            numberText
                .foregroundStyle(numberTint ?? colours.bright)
                .frame(width: side - 2 * lineWidth)
        }
        .frame(width: side, height: side)
    }

    @ViewBuilder
    private var numberText: some View {
        Text(valueText ?? "—")
            .font(.system(size: max(7, side * 0.42), weight: .bold, design: .rounded).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            .contentTransition(.numericText(value: percentValue))
            .animation(.snappy, value: valueText)
    }
}

#Preview("Quota ring") {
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
                ringSide: 20
            )
        }
    }
    .padding(20)
    .background(.black)
}
