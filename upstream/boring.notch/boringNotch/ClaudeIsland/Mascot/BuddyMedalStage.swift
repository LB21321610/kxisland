//
//  BuddyMedalStage.swift
//  boringNotch
//
//  kxisland: the large medal, as layers that stand behind each other: ribbon,
//  the badge's side, the badge, the light on it, the buddy's shadow, the buddy.
//  They tilt together, so the medal shows how thick it is. The buddy's loop is
//  played by Core Animation out of one sheet of frames; the light is worked out
//  for every pixel from the way the badge faces there (BuddyMedalShine).
//

import AppKit
import AVFoundation
import IOSurface
import QuartzCore
import SwiftUI

/// The pictures of one medal, all on the same canvas.
struct BuddyMedalParts {
    var badge: CGImage?
    var ribbon: CGImage?
    /// The side of the badge, seen behind it when it tilts.
    var edge: CGImage?
    /// Which way the badge faces: red right, green up; blue 1 for metal, ½ for enamel.
    var normals: CGImage?
    var figure: CGImage?
}

struct BuddyMedalStage: NSViewRepresentable {
    let parts: BuddyMedalParts
    let loop: BuddyMedalLoop?
    let isPlaying: Bool
    /// The pointer, as in AlbumArtTiltState.
    let x: CGFloat
    let y: CGFloat

    func makeNSView(context: Context) -> BuddyMedalStageView { BuddyMedalStageView(parts: parts) }

    func updateNSView(_ view: BuddyMedalStageView, context: Context) {
        view.tilt(x: x, y: y)
        view.play(isPlaying ? loop : nil)
    }

    static func dismantleNSView(_ view: BuddyMedalStageView, coordinator: ()) { view.clear() }
}

final class BuddyMedalStageView: NSView {
    /// How far an edge turns away with the pointer on it.
    private static let angle: CGFloat = 17 * .pi / 180
    /// How far away the viewer is, in points.
    private static let distance: CGFloat = 570
    /// Heights over the badge, for a medal 300 points wide.
    private static let thickness: CGFloat = 17, slices = 12, figureHeight: CGFloat = 20

    private let parts: BuddyMedalParts
    /// Holds the depth; its middle is where the viewer looks.
    private let room = CALayer()
    private let world = CATransformLayer()
    private let shine: BuddyMedalShine?
    private let figure = CALayer(), caster = CALayer(), shadowOnBadge = CALayer()
    private var loop: BuddyMedalLoop?
    private var tilt = CGPoint.zero
    private var builtSide: CGFloat = 0

    init(parts: BuddyMedalParts) {
        self.parts = parts
        shine = BuddyMedalShine(badge: parts.badge, normals: parts.normals)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Clicks and the pointer belong to the SwiftUI view around it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        if bounds.width != builtSide { build() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        shine?.layer.contentsScale = window?.backingScaleFactor ?? 2
    }

    // MARK: Layers

    private func build() {
        guard let layer, bounds.width > 0 else { return }
        builtSide = bounds.width
        withoutActions {
            world.removeFromSuperlayer()
            world.sublayers?.forEach { $0.removeFromSuperlayer() }
            world.frame = bounds
            var depth = CATransform3DIdentity
            depth.m34 = -1 / Self.distance
            room.frame = bounds
            room.sublayerTransform = depth
            room.addSublayer(world)
            layer.addSublayer(room)

            let unit = builtSide / 300
            if let ribbon = parts.ribbon { add(picture(ribbon), at: -(Self.thickness + 2) * unit) }
            if let edge = parts.edge {
                for slice in (1...Self.slices).reversed() {
                    add(picture(edge), at: -Self.thickness * unit * CGFloat(slice) / CGFloat(Self.slices))
                }
            }
            if let badge = parts.badge { add(picture(badge), at: 0) }
            if let shine {
                shine.layer.contentsScale = window?.backingScaleFactor ?? 2
                add(shine.layer, at: 0.2 * unit)
            }
            if let still = parts.figure, let badge = parts.badge {
                // Only the shadow: the layer that throws it is far outside, where the mask hides it.
                shadowOnBadge.mask = picture(badge)
                shadowOnBadge.mask?.frame = bounds
                caster.shadowColor = .black
                caster.shadowOpacity = 0.42
                caster.shadowRadius = 0.014 * builtSide
                shadowOnBadge.addSublayer(caster)
                add(shadowOnBadge, at: 0.4 * unit)
                add(figure, at: Self.figureHeight * unit)
                show(still, in: bounds, part: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            place()
        }
        if let loop { start(loop) }
    }

    private func picture(_ image: CGImage) -> CALayer {
        let layer = CALayer()
        layer.contents = image
        return layer
    }

    /// `height` over the badge. Flat, every layer is exactly as large as the badge.
    private func add(_ layer: CALayer, at height: CGFloat) {
        layer.frame = bounds
        let same = (Self.distance - height) / Self.distance
        layer.transform = CATransform3DScale(CATransform3DMakeTranslation(0, 0, height), same, same, 1)
        world.addSublayer(layer)
    }

    /// The buddy and what throws its shadow: a part of a picture, in a part of the canvas.
    private func show(_ contents: Any, in frame: CGRect, part: CGRect) {
        let far = builtSide * 4
        for (layer, x) in [(figure, 0), (caster, far)] {
            layer.contents = contents
            layer.contentsRect = part
            layer.bounds.size = frame.size
            layer.position = CGPoint(x: frame.midX + x, y: frame.midY)
        }
        // The buddy stands on a layer of its own height, turned about the middle of the canvas.
        figure.anchorPoint = CGPoint(x: 0.5 + (bounds.midX - frame.midX) / frame.width, y: 0.5 + (bounds.midY - frame.midY) / frame.height)
        figure.position = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    func clear() {
        figure.removeAllAnimations()
        caster.removeAllAnimations()
        loop = nil
        world.removeFromSuperlayer()
        [figure, caster].forEach { $0.contents = nil }
    }

    private func withoutActions(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    // MARK: Tilt

    func tilt(x: CGFloat, y: CGFloat) {
        guard tilt != CGPoint(x: x, y: y) else { return }
        tilt = CGPoint(x: x, y: y)
        withoutActions(place)
    }

    private func place() {
        // The side under the pointer sinks back.
        let turn = hypot(tilt.x, tilt.y) * Self.angle
        world.transform = turn > 0 ? CATransform3DMakeRotation(turn, tilt.y, tilt.x, 0) : CATransform3DIdentity
        caster.shadowOffset = CGSize(width: builtSide * (0.006 - 0.012 * tilt.x) - builtSide * 4,
                                     height: -builtSide * (0.016 - 0.012 * tilt.y))
        shine?.draw(x: tilt.x * Self.angle, y: tilt.y * Self.angle)
    }

    // MARK: Loop

    /// Plays from the first frame, which is the still picture. With nil it winds on to it and stops.
    func play(_ next: BuddyMedalLoop?) {
        guard next !== loop else { return }
        let last = loop
        loop = next
        if let next {
            if builtSide > 0 { start(next) }
        } else if let last {
            stop(last)
        }
    }

    private func start(_ loop: BuddyMedalLoop) {
        guard parts.figure != nil else { return }
        let unit = builtSide / loop.canvas
        let frame = CGRect(x: loop.place.minX * unit, y: builtSide - loop.place.maxY * unit,
                           width: loop.place.width * unit, height: loop.place.height * unit)
        withoutActions { show(loop.sheet, in: frame, part: loop.parts[0]) }
        let play = CAKeyframeAnimation(keyPath: "contentsRect")
        play.values = loop.parts
        play.calculationMode = .discrete
        play.duration = loop.duration
        [figure, caster].forEach { $0.add(play.loopingForever(), forKey: "loop") }
    }

    private func stop(_ loop: BuddyMedalLoop) {
        let now = figure.presentation()?.contentsRect ?? loop.parts[0]
        let index = loop.parts.firstIndex { abs($0.minX - now.minX) < 1e-4 && abs($0.minY - now.minY) < 1e-4 } ?? 0
        let rest = index > loop.parts.count / 2 ? Array(loop.parts[index...]) : loop.parts[...index].reversed()
        let settle = CAKeyframeAnimation(keyPath: "contentsRect")
        settle.values = rest + [loop.parts[0]]
        settle.calculationMode = .discrete
        settle.duration = min(0.25, loop.duration * Double(rest.count) / Double(loop.parts.count))
        [figure, caster].forEach { $0.add(settle, forKey: "loop") }
    }
}

// MARK: - The loop

/// Every frame of a medal's loop on one sheet, in memory that the window server reads too.
/// Lives as long as the large medal. The file is a video with alpha: a sheet as a picture is four times as large.
final class BuddyMedalLoop: @unchecked Sendable {
    let sheet: IOSurface
    /// Where each frame is on the sheet, for `contentsRect`.
    let parts: [CGRect]
    /// The part of the canvas a frame covers, from its top left.
    let place: CGRect
    let canvas: CGFloat
    let duration: Double

    /// `medal_loops.json`: made by pack.py. `columns` is for the sheet in memory.
    private struct Entry: Decodable {
        let canvas: Int, frames: Int, columns: Int, rate: Int
        /// Left, top, width, height on the canvas.
        let place: [Int]
    }

    private static let index: [String: Entry] = {
        guard let url = Bundle.main.url(forResource: "medal_loops", withExtension: "json"), let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: Entry].self, from: data)) ?? [:]
    }()

    static func load(_ medal: BuddyMedal) async -> BuddyMedalLoop? {
        let name = medal.figurePicture.replacingOccurrences(of: "medal_", with: "")
        guard let entry = index[name], entry.place.count == 4, entry.frames > 1,
              let url = Bundle.main.url(forResource: "medal_loop_" + name, withExtension: "mov") else { return nil }
        return await Task.detached(priority: .userInitiated) {
            let asset = AVURLAsset(url: url)
            guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return nil }
            return autoreleasepool { BuddyMedalLoop(entry, asset, track) }
        }.value
    }

    private init?(_ entry: Entry, _ asset: AVAsset, _ track: AVAssetTrack) {
        let wide = entry.place[2], high = entry.place[3], rows = (entry.frames + entry.columns - 1) / entry.columns
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let surface = IOSurface(properties: [
            .width: entry.columns * wide, .height: rows * high, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA,
        ]), let reader = try? AVAssetReader(asset: asset) else { return nil }
        surface.setAttachment(space.copyPropertyList() as Any, forKey: kIOSurfaceColorSpace as String)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { return nil }

        surface.lock(options: [], seed: nil)
        defer { surface.unlock(options: [], seed: nil) }
        for number in 0..<entry.frames {
            let isRead = autoreleasepool {
                guard let picture = output.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer),
                      CVPixelBufferGetWidth(picture) == wide, CVPixelBufferGetHeight(picture) == high else { return false }
                CVPixelBufferLockBaseAddress(picture, .readOnly)
                defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
                guard let from = CVPixelBufferGetBaseAddress(picture) else { return false }
                let to = surface.baseAddress + number / entry.columns * high * surface.bytesPerRow + number % entry.columns * wide * 4
                for line in 0..<high {
                    memcpy(to + line * surface.bytesPerRow, from + line * CVPixelBufferGetBytesPerRow(picture), wide * 4)
                }
                return true
            }
            guard isRead else { return nil }
        }

        sheet = surface
        place = CGRect(x: entry.place[0], y: entry.place[1], width: entry.place[2], height: entry.place[3])
        canvas = CGFloat(entry.canvas)
        duration = Double(entry.frames) / Double(entry.rate)
        let part = CGSize(width: 1 / CGFloat(entry.columns), height: 1 / CGFloat(rows))
        parts = (0..<entry.frames).map {
            CGRect(origin: CGPoint(x: CGFloat($0 % entry.columns) * part.width, y: 1 - CGFloat($0 / entry.columns + 1) * part.height), size: part)
        }
    }
}
