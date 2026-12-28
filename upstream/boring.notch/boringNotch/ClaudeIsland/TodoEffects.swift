//
//  TodoEffects.swift
//  boringNotch
//
//  kxisland: the to-do list's small effects. Each one runs once, for something
//  the user just did, and then stops: nothing here loops, and nothing is drawn
//  while the list is idle. The ideas come from web component libraries (React
//  Bits' click spark, Aceternity's vanishing input, Motion Primitives' border
//  trail, Animate UI's playful to-do list); the code is our own.
//

import SwiftUI

enum TodoMotion {
    /// Rows coming, going and moving up.
    static let list = Animation.spring(response: 0.42, dampingFraction: 0.84)
    /// The calendar and the list changing places, the field growing.
    static let mode = Animation.spring(response: 0.4, dampingFraction: 0.82)
    static let highlight = Animation.spring(response: 0.26, dampingFraction: 0.86)
    static let check = Animation.spring(response: 0.3, dampingFraction: 0.58)
    static let reduced = Animation.easeInOut(duration: 0.18)
}

extension TodoItem.Colour {
    var color: Color { Color(red: red, green: green, blue: blue) }
}

// MARK: - Blur in and out

private struct TodoBlurModifier: ViewModifier {
    let radius: CGFloat
    let opacity: Double
    let offset: CGSize
    let scale: CGFloat

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale)
            .blur(radius: radius)
            .opacity(opacity)
            .offset(offset)
    }
}

extension AnyTransition {
    /// Out of focus and a little off its place, to sharp and in place.
    static func todoBlur(x: CGFloat = 0, y: CGFloat = 0, scale: CGFloat = 1) -> AnyTransition {
        .modifier(
            active: TodoBlurModifier(radius: 6, opacity: 0, offset: CGSize(width: x, height: y), scale: scale),
            identity: TodoBlurModifier(radius: 0, opacity: 1, offset: .zero, scale: 1)
        )
    }
}

// MARK: - Sparks around a tick

/// Eight short lines flying off a circle. Invisible at both ends of `progress`.
struct TodoSparks: Shape {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard progress > 0, progress < 1 else { return path }
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        let start = rect.width / 2 + 1.5
        let far = start + 6.5 * progress
        let length = 4.5 * (1 - progress)
        for index in 0..<8 {
            let angle = CGFloat(index) * .pi / 4 + .pi / 8
            let direction = CGPoint(x: cos(angle), y: sin(angle))
            path.move(to: CGPoint(x: centre.x + direction.x * far, y: centre.y + direction.y * far))
            path.addLine(to: CGPoint(x: centre.x + direction.x * (far + length), y: centre.y + direction.y * (far + length)))
        }
        return path
    }
}

struct TodoCheckMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.27, y: rect.minY + rect.height * 0.53))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.44, y: rect.minY + rect.height * 0.69))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.74, y: rect.minY + rect.height * 0.34))
        return path
    }
}

// MARK: - Strike-through by hand

/// One pen stroke through the title. `seed` keeps two rows from looking alike.
struct TodoScribble: Shape {
    let seed: Int

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard rect.width > 4 else { return path }
        let phase = CGFloat(abs(seed % 628)) / 100
        let steps = max(6, Int(rect.width / 5))
        for step in 0...steps {
            let t = CGFloat(step) / CGFloat(steps)
            // Two slow waves over each other and a slight climb, as a hand does.
            let wave = sin(t * .pi * 2.6 + phase) * 1.1 + sin(t * .pi * 6.3 + phase * 2) * 0.5
            let point = CGPoint(x: rect.minX - 2 + t * (rect.width + 4), y: rect.midY + 0.5 + wave + (0.5 - t) * 1.6)
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}

// MARK: - Light around the field

/// A light that runs once around the edge. `progress` 0 to 1.
struct TodoTrail: View, Animatable {
    var progress: CGFloat
    let color: Color
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        // Fades in and out at the ends of the round.
        let strength = min(1, min(progress, 1 - progress) * 5)
        let head = progress * 1.25
        ZStack {
            // The longer and fainter pieces make the tail.
            ForEach(0..<4, id: \.self) { piece in
                let length = 0.06 + 0.055 * CGFloat(piece)
                Capsule()
                    .trim(from: min(1, max(0, head - length)), to: min(1, head))
                    .stroke(color.opacity(0.5 - 0.1 * Double(piece)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            }
        }
        .opacity(Double(max(0, strength)))
    }
}

// MARK: - A shine across text

/// A band of light that crosses its text once when it appears.
struct TodoShine: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var passed = false

    func body(content: Content) -> some View {
        content.overlay {
            if !reduceMotion {
                GeometryReader { space in
                    LinearGradient(colors: [.clear, .white, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 44)
                        .offset(x: passed ? space.size.width + 10 : -54)
                }
                .mask(content)
                .allowsHitTesting(false)
                .onAppear { withAnimation(.easeInOut(duration: 1.1).delay(0.35)) { passed = true } }
            }
        }
    }
}

// MARK: - Text that falls apart

/// The typed text as dots, for the moment after Return.
struct TodoDust: Equatable {
    struct Dot: Equatable {
        let x, y: CGFloat
        let alpha: Double
        let delay: Double
        let drift: CGVector
    }

    let dots: [Dot]
    let start: Date

    static let life = 0.45
    static let sweep = 0.3
    static var duration: Double { life + sweep }

    /// Draws `text` once at 2 pixels a point and keeps its lit pixels, cut to
    /// `width`. The right end goes first.
    init?(text: String, font: NSFont, width: CGFloat, start: Date = Date()) {
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
        let size = string.size()
        let pixelsWide = Int(min(ceil(size.width), width) * 2), pixelsHigh = Int(ceil(size.height) * 2)
        guard pixelsWide > 0, pixelsHigh > 0,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixelsWide, pixelsHigh: pixelsHigh,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        bitmap.size = NSSize(width: CGFloat(pixelsWide) / 2, height: CGFloat(pixelsHigh) / 2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap) ?? context
        string.draw(at: .zero)
        NSGraphicsContext.restoreGraphicsState()
        guard let data = bitmap.bitmapData else { return nil }

        var dots: [Dot] = []
        for row in 0..<pixelsHigh {
            for column in 0..<pixelsWide {
                let alpha = Double(data[row * bitmap.bytesPerRow + column * 4 + 3]) / 255
                guard alpha > 0.35 else { continue }
                let fromRight = 1 - Double(column) / Double(pixelsWide)
                dots.append(Dot(x: CGFloat(column) / 2, y: CGFloat(row) / 2, alpha: alpha,
                                delay: fromRight * Self.sweep + .random(in: 0...0.05),
                                drift: CGVector(dx: .random(in: -4...16), dy: .random(in: -9...7))))
            }
        }
        guard !dots.isEmpty else { return nil }
        self.dots = dots
        self.start = start
    }
}

struct TodoDustView: View {
    let dust: TodoDust

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, _ in
                let elapsed = timeline.date.timeIntervalSince(dust.start)
                for dot in dust.dots {
                    let t = min(1, max(0, (elapsed - dot.delay) / TodoDust.life))
                    guard t < 1 else { continue }
                    let eased = 1 - (1 - t) * (1 - t)
                    let side = 0.5 + 0.5 * CGFloat(eased) * CGFloat(1 - t)
                    context.fill(
                        Path(CGRect(x: dot.x + dot.drift.dx * eased, y: dot.y + dot.drift.dy * eased, width: side, height: side)),
                        with: .color(.white.opacity(dot.alpha * (1 - t)))
                    )
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
