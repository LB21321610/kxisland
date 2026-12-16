//
//  LoopingIndicators.swift
//  boringNotch
//
//  kxisland: the closed notch's endless animations, run by Core Animation. The
//  layers get one infinite animation and the render server plays it; a SwiftUI
//  `repeatForever` or `TimelineView` would lay out the whole notch window on
//  every frame instead (measured: 13% CPU for the pulsing icon alone).
//

import AppKit
import SwiftUI

/// Draws its content into sublayers once per size, scale and window.
class LoopingIndicatorView: NSView {
    private var builtSize: CGSize = .zero
    private var builtScale: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Clicks, hover and drops belong to the notch behind it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        rebuild()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if window?.backingScaleFactor != builtScale { rebuild() }
    }

    override func layout() {
        super.layout()
        if bounds.size != builtSize { rebuild() }
    }

    final func rebuild() {
        layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        builtSize = .zero
        builtScale = 0
        guard let window, let layer, bounds.width > 0, bounds.height > 0 else { return }
        builtSize = bounds.size
        builtScale = window.backingScaleFactor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        build(in: layer, scale: builtScale)
        CATransaction.commit()
    }

    /// Adds the sublayers and their animations.
    func build(in layer: CALayer, scale: CGFloat) {}
}

extension CAAnimation {
    /// Plays until the layer goes away.
    func loopingForever() -> Self {
        repeatCount = .infinity
        isRemovedOnCompletion = false
        return self
    }
}

/// Pulsing four-point spark used as the Claude glyph (a raised hand while
/// Claude needs you).
struct ClaudeSparkIcon: NSViewRepresentable {
    var isAttention: Bool = false

    func makeNSView(context: Context) -> PulseView {
        let view = PulseView()
        view.isAttention = isAttention
        return view
    }

    func updateNSView(_ view: PulseView, context: Context) {
        guard view.isAttention != isAttention else { return }
        view.isAttention = isAttention
        view.rebuild()
    }

    final class PulseView: LoopingIndicatorView {
        var isAttention = false

        override func build(in layer: CALayer, scale: CGFloat) {
            let renderer = ImageRenderer(content:
                Image(systemName: isAttention ? "hand.raised.fill" : "sparkle")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(isAttention ? ClaudeIslandStyle.attention : ClaudeIslandStyle.accent)
                    .frame(width: bounds.width, height: bounds.height)
            )
            renderer.scale = scale
            let icon = CALayer()
            icon.frame = bounds
            icon.contentsScale = scale
            icon.contents = renderer.cgImage
            layer.addSublayer(icon)

            let size = CABasicAnimation(keyPath: "transform.scale")
            size.fromValue = 0.78
            size.toValue = 1
            let opacity = CABasicAnimation(keyPath: "opacity")
            opacity.fromValue = 0.7
            opacity.toValue = 1
            let pulse = CAAnimationGroup()
            pulse.animations = [size, opacity]
            pulse.duration = isAttention ? 0.5 : 0.9
            pulse.autoreverses = true
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            icon.add(pulse.loopingForever(), forKey: "pulse")
        }
    }
}

/// Three dots that light up in turn while Claude works.
struct ClaudeRunningDots: View {
    private static let dot: CGFloat = 4
    private static let spacing: CGFloat = 2
    private static let step: TimeInterval = 0.35

    var body: some View {
        Dots().frame(width: 3 * Self.dot + 2 * Self.spacing, height: Self.dot)
    }

    private struct Dots: NSViewRepresentable {
        func makeNSView(context: Context) -> DotsView { DotsView() }
        func updateNSView(_ view: DotsView, context: Context) {}
    }

    private final class DotsView: LoopingIndicatorView {
        override func build(in layer: CALayer, scale: CGFloat) {
            for index in 0..<3 {
                let dot = CALayer()
                dot.frame = CGRect(x: CGFloat(index) * (ClaudeRunningDots.dot + ClaudeRunningDots.spacing), y: 0,
                                   width: ClaudeRunningDots.dot, height: ClaudeRunningDots.dot)
                dot.cornerRadius = ClaudeRunningDots.dot / 2
                dot.backgroundColor = NSColor(ClaudeIslandStyle.accent).cgColor
                layer.addSublayer(dot)

                let light = CAKeyframeAnimation(keyPath: "opacity")
                light.calculationMode = .discrete
                light.values = (0..<3).map { $0 == index ? 1 : 0.3 }
                light.keyTimes = [0, 1.0 / 3, 2.0 / 3, 1].map { NSNumber(value: $0) }
                light.duration = 3 * ClaudeRunningDots.step
                // The frame rate a discrete step needs, not the display's.
                light.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 30, preferred: 15)
                dot.add(light.loopingForever(), forKey: "light")
            }
        }
    }
}

/// The critical usage gauge's breathing: 0...1 and back, 1.2 s each way, on a
/// cosine, in step with the clock (so every gauge breathes together).
enum GaugeBreath: Equatable {
    /// Not critical: full strength, no glow.
    case none
    /// Critical with reduce motion on: held halfway, with no animation.
    case held
    case moving

    fileprivate static let cycle: TimeInterval = 2.4
    private static let steps = 48

    /// The endless breathing of `low`...`high` (at breath 0...1). `.moving` only:
    /// an endless animation keeps the render server drawing every frame, even
    /// when its values never change.
    fileprivate static func animation(_ keyPath: String, low: Double, high: Double) -> CAAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = (0...steps).map { step in
            let angle = 2 * Double.pi * Double(step) / Double(steps)
            return low + (high - low) * (1 - cos(angle)) / 2
        }
        animation.duration = cycle
        animation.timeOffset = Date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cycle)
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        return animation.loopingForever()
    }
}

/// Draws `content` with the breathing effect on its layer. The content itself
/// is only drawn again when it changes.
struct GaugeBreathing<Content: View>: NSViewRepresentable {
    enum Effect: Equatable {
        /// Opacity 0.5...1.
        case fade
        /// A glow around the content: opacity 0.15...1, radius 2...6.
        case glow(NSColor)
    }

    let breath: GaugeBreath
    let effect: Effect
    let content: Content

    init(_ breath: GaugeBreath, _ effect: Effect, @ViewBuilder content: () -> Content) {
        self.breath = breath
        self.effect = effect
        self.content = content()
    }

    func makeNSView(context: Context) -> BreathingView<Content> {
        BreathingView(content: content)
    }

    func updateNSView(_ view: BreathingView<Content>, context: Context) {
        view.hosting.rootView = content
        view.apply(breath, effect)
    }

    /// The size is SwiftUI's: the caller gives it a frame or puts it in an overlay.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: BreathingView<Content>, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

/// AppKit owns this view's layer properties, so the resting look is set through
/// `alphaValue` and `shadow` (which AppKit copies to the layer: the shadow's
/// blur radius becomes the layer's `shadowRadius`, its colour's alpha the
/// strength). Only the `.moving` breath adds layer animations, which play over
/// those resting values.
final class BreathingView<Content: View>: NSView {
    let hosting: NSHostingView<Content>
    private var breath = GaugeBreath.none
    private var effect = GaugeBreathing<Content>.Effect.fade

    private static var animationKeys: [String] { ["opacity", "shadowOpacity", "shadowRadius"] }

    init(content: Content) {
        hosting = NSHostingView(rootView: content)
        super.init(frame: .zero)
        wantsLayer = true
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        addSubview(hosting)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        animate()
    }

    func apply(_ breath: GaugeBreath, _ effect: GaugeBreathing<Content>.Effect) {
        guard breath != self.breath || effect != self.effect else { return }
        let restarts = breath != self.breath
        self.breath = breath
        self.effect = effect
        setRestingLook()
        if restarts { animate() }
    }

    /// Halfway while held; full strength under the `.moving` animation.
    private func setRestingLook() {
        let held = breath == .held
        switch effect {
        case .fade:
            alphaValue = held ? 0.75 : 1
            shadow = nil
        case .glow(let colour):
            alphaValue = 1
            if breath == .none {
                shadow = nil
            } else {
                let glow = NSShadow()
                glow.shadowOffset = .zero
                glow.shadowBlurRadius = 4
                glow.shadowColor = colour.withAlphaComponent(held ? 0.575 : 1)
                shadow = glow
            }
        }
    }

    private func animate() {
        guard let layer else { return }
        Self.animationKeys.forEach(layer.removeAnimation(forKey:))
        guard window != nil, breath == .moving else { return }
        switch effect {
        case .fade:
            layer.add(GaugeBreath.animation("opacity", low: 0.5, high: 1), forKey: "opacity")
        case .glow:
            layer.add(GaugeBreath.animation("shadowOpacity", low: 0.15, high: 1), forKey: "shadowOpacity")
            layer.add(GaugeBreath.animation("shadowRadius", low: 2, high: 6), forKey: "shadowRadius")
        }
    }
}
