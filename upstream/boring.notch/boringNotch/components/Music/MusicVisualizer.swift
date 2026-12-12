//
//  MusicVisualizer.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 02/08/24.
//
import AppKit
import Cocoa
import SwiftUI

class AudioSpectrum: NSView {
    private var barLayers: [CAShapeLayer] = []
    private var isPlaying: Bool = true
    // kxisland: true while MusicRhythmController feeds real audio levels.
    private var usesLiveLevels = false
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupBars()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        setupBars()
    }

    private func setupBars() {
        let barWidth: CGFloat = 2
        let barCount = 4
        let spacing: CGFloat = barWidth
        let totalWidth = CGFloat(barCount) * (barWidth + spacing)
        let totalHeight: CGFloat = 14
        frame.size = CGSize(width: totalWidth, height: totalHeight)

        for i in 0 ..< barCount {
            let xPosition = CGFloat(i) * (barWidth + spacing)
            let barLayer = CAShapeLayer()
            barLayer.frame = CGRect(x: xPosition, y: 0, width: barWidth, height: totalHeight)
            barLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            barLayer.position = CGPoint(x: xPosition + barWidth / 2, y: totalHeight / 2)
            barLayer.fillColor = NSColor.white.cgColor
            barLayer.backgroundColor = NSColor.white.cgColor
            barLayer.allowsGroupOpacity = false
            barLayer.masksToBounds = true
            let path = NSBezierPath(roundedRect: CGRect(x: 0, y: 0, width: barWidth, height: totalHeight),
                                    xRadius: barWidth / 2,
                                    yRadius: barWidth / 2)
            barLayer.path = path.cgPath
            barLayers.append(barLayer)
            layer?.addSublayer(barLayer)
        }
    }
    
    // kxisland: one long random keyframe animation per bar, played by the render
    // server. A timer adding a new animation every 0.3 s made the notch's SwiftUI
    // hosting view lay out each time, and kept firing after the view was gone.
    private static let stepDuration: TimeInterval = 0.3
    private static let randomKey = "scaleY"

    private func startAnimating() {
        guard window != nil, !usesLiveLevels else { return }
        for (i, barLayer) in barLayers.enumerated() where barLayer.animation(forKey: Self.randomKey) == nil {
            // About a minute, a different length per bar so they never repeat together.
            let steps = 200 + 7 * i
            var values = (0 ..< steps).map { _ in CGFloat.random(in: 0.35 ... 1.0) }
            values.append(values[0])
            let animation = CAKeyframeAnimation(keyPath: "transform.scale.y")
            animation.values = values
            animation.duration = Double(steps) * Self.stepDuration
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 24, preferred: 24)
            barLayer.add(animation.loopingForever(), forKey: Self.randomKey)
        }
    }
    
    private func resetBars() {
        for barLayer in barLayers {
            barLayer.removeAllAnimations()
            barLayer.transform = CATransform3DMakeScale(1, 0.35, 1)
        }
    }
    
    func setPlaying(_ playing: Bool) {
        isPlaying = playing
        if isPlaying {
            startAnimating()
        } else {
            resetBars()
        }
    }

    // kxisland: follow the real music (MusicAudioTap.swift).
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            MusicRhythmController.shared.attach(self)
            if isPlaying { startAnimating() }
        } else {
            MusicRhythmController.shared.detach(self)
        }
    }

    /// kxisland: real bar scales (0.35...1), or nil to go back to the random animation.
    func setLiveLevels(_ levels: [CGFloat]?) {
        guard let levels else {
            guard usesLiveLevels else { return }
            usesLiveLevels = false
            if isPlaying { startAnimating() } else { resetBars() }
            return
        }
        if !usesLiveLevels {
            usesLiveLevels = true
            barLayers.forEach { $0.removeAllAnimations() }
        }
        guard isPlaying else { return }
        // No implicit animation: animating these layers makes the notch's SwiftUI
        // hosting view lay out on every update (measured, about +1% CPU).
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, barLayer) in barLayers.enumerated() where i < levels.count {
            barLayer.transform = CATransform3DMakeScale(1, levels[i], 1)
        }
        CATransaction.commit()
    }
}

struct AudioSpectrumView: NSViewRepresentable {
    @Binding var isPlaying: Bool
    
    func makeNSView(context: Context) -> AudioSpectrum {
        let spectrum = AudioSpectrum()
        spectrum.setPlaying(isPlaying)
        return spectrum
    }
    
    func updateNSView(_ nsView: AudioSpectrum, context: Context) {
        nsView.setPlaying(isPlaying)
    }
}

#Preview {
    AudioSpectrumView(isPlaying: .constant(true))
        .frame(width: 16, height: 20)
        .padding()
}
