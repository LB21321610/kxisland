//
//  BuddyOutfitFigure.swift
//  boringNotch
//
//  kxisland: draws what the little monster has on. Its clips and reels are
//  pictures of a model, and so is a piece: turned 62 ways. buddy_places.json says
//  for every frame which of these fits, and how it is moved and stretched to sit
//  on the head there, so one more hat is one more picture. Where something passes
//  in front (its tongue, a hand, a burger), a mask cuts that out; it is the same
//  for all pieces of a slot. Where an act has a hat or glasses of its own, these
//  fly off and come back. Made by the scripts in build/notch-buddy (HATS.md).
//

import AppKit
import AVFoundation

/// Where the head and the face are in every frame.
@MainActor
final class BuddyPlaces {
    static let shared = BuddyPlaces()

    struct Place {
        /// Which picture of the piece.
        let view: Int
        /// From the middle of the picture (of a hat; or between the eyes) to the canvas, y up.
        let transform: CGAffineTransform
    }

    fileprivate struct Slot: Decodable {
        /// x, y, width and height of a picture in points, from that middle, y down.
        let cell: [Double]
        let poses: [String: [Double]]
        let reels, acts: [String: [[Double]]]
        /// For the acts where something passes in front: the mask of every frame, from 1; 0: nothing is in the way.
        let fronts: [String: [Int]]
    }

    private let slots: [BuddySlot: Slot]
    private var masks: [BuddySlot: [CGImage]] = [:]
    private var reels: [BuddySlot: [BuddyReel: [Place?]]] = [:]

    private init() {
        let file = BuddySkin.monster.url("places", "json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([String: Slot].self, from: $0) } ?? [:]
        slots = Dictionary(uniqueKeysWithValues: file.compactMap { name, slot in BuddySlot(rawValue: name).map { ($0, slot) } })
    }

    fileprivate func cell(_ slot: BuddySlot) -> CGRect? {
        guard let cell = slots[slot]?.cell, cell.count == 4 else { return nil }
        return CGRect(x: cell[0], y: cell[1], width: cell[2], height: cell[3])
    }

    /// nil: it has something else on.
    func place(_ slot: BuddySlot, _ pose: BuddyPose) -> Place? { slots[slot]?.poses[pose.rawValue].flatMap(Self.place) }
    /// Asked for every frame, all day long.
    func places(_ slot: BuddySlot, _ reel: BuddyReel) -> [Place?] {
        if let known = reels[slot]?[reel] { return known }
        let made = slots[slot]?.reels[reel.rawValue]?.map(Self.place) ?? []
        reels[slot, default: [:]][reel] = made
        return made
    }
    func places(_ slot: BuddySlot, _ act: BuddyAct) -> [Place?] { slots[slot]?.acts[act.rawValue]?.map(Self.place) ?? [] }

    /// What is left to see of a piece in every frame, where not all of it is; a nil frame: all.
    func masks(_ slot: BuddySlot, _ act: BuddyAct) -> [CGImage?]? {
        guard let numbers = slots[slot]?.fronts[act.rawValue], let cell = cell(slot) else { return nil }
        let known = masks[slot] ?? BuddyPieceFigure.pictures("front_" + slot.rawValue, columns: 16, cell.size)
        masks[slot] = known
        return numbers.map { known.indices.contains($0 - 1) ? known[$0 - 1] : nil }
    }

    /// [view, a, b, c, d, x, y], y down.
    private static func place(_ row: [Double]) -> Place? {
        guard row.count == 7 else { return nil }
        return Place(view: Int(row[0]), transform: CGAffineTransform(a: row[1], b: -row[2], c: -row[3], d: row[4], tx: row[5], ty: NotchBuddyFigure.canvas.height - row[6]))
    }
}

/// One piece, on a layer the size of the canvas.
@MainActor
final class BuddyPieceFigure {
    let layer = CALayer()
    let slot: BuddySlot
    private let views: [CGImage]

    /// Of what is worn, or was last.
    private static var known: [BuddySlot: (piece: BuddyPiece, views: [CGImage])] = [:]

    /// What the monster has on, the hat last: it covers the rim of the glasses. Empty for any other skin.
    static var worn: [BuddyPiece] {
        guard BuddySkinStore.shared.worn == .monster else { return [] }
        return [.face, .head].compactMap { BuddyOutfitStore.shared.outfit[$0] }
    }

    init?(_ piece: BuddyPiece) {
        slot = piece.slot
        guard let cell = BuddyPlaces.shared.cell(slot) else { return nil }
        if Self.known[slot]?.piece != piece { Self.known[slot] = (piece, Self.pictures(piece.views, columns: 8, cell.size)) }
        views = Self.known[slot]?.views ?? []
        guard !views.isEmpty else { return nil }
        layer.bounds = CGRect(origin: .zero, size: cell.size)
        layer.anchorPoint = CGPoint(x: -cell.minX / cell.width, y: cell.maxY / cell.height)
        layer.minificationFilter = .linear
    }

    /// A sheet of the monster's, cut up.
    fileprivate static func pictures(_ name: String, columns: Int, _ size: CGSize) -> [CGImage] {
        guard let url = BuddySkin.monster.url(name, "png"), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let sheet = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return [] }
        let width = sheet.width / columns, height = Int((Double(width) * size.height / size.width).rounded())
        return (0..<columns * (sheet.height / height)).compactMap {
            sheet.cropping(to: CGRect(x: $0 % columns * width, y: $0 / columns * height, width: width, height: height))
        }
    }

    /// nil: it is off.
    func show(_ place: BuddyPlaces.Place?) {
        layer.isHidden = place == nil
        guard let place, views.indices.contains(place.view) else { return }
        layer.contents = views[place.view]
        layer.setAffineTransform(place.transform)
    }

    /// The same over time, one value for every frame.
    func track(_ places: [BuddyPlaces.Place?]) -> [(path: String, values: [Any])] {
        [("contents", places.map { views[min($0?.view ?? 0, views.count - 1)] }),
         ("transform", places.map { NSValue(caTransform3D: CATransform3DMakeAffineTransform($0?.transform ?? .identity)) }),
         ("opacity", places.map { $0 == nil ? 0 : 1 })]
    }

    /// Puts it on for a clip; `clock` has the time of the clip.
    func play(_ act: BuddyAct, on clock: CALayer) {
        let places = BuddyPlaces.shared.places(slot, act)
        guard !places.isEmpty else { return }
        for (path, values) in track(places) { Self.add(path, values, to: layer) }
        if let masks = BuddyPlaces.shared.masks(slot, act), let whole = Self.whole {
            let mask = CALayer()
            mask.frame = layer.bounds
            Self.add("contents", masks.map { $0 ?? whole }, to: mask)
            layer.mask = mask
        }
        clock.addSublayer(layer)
    }

    private static func add(_ path: String, _ values: [Any], to layer: CALayer) {
        let animation = CAKeyframeAnimation(keyPath: path)
        animation.values = values
        animation.calculationMode = .discrete
        animation.keyTimes = (0...values.count).map { NSNumber(value: Double($0) / Double(values.count)) }
        animation.beginTime = AVCoreAnimationBeginTimeAtZero
        animation.duration = Double(values.count) / 30 // as the clips have it; `BuddyAct.length` is rounded
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
        layer.add(animation, forKey: path)
    }

    /// A mask that hides nothing.
    private static let whole: CGImage? = {
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context?.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        return context?.makeImage()
    }()
}
