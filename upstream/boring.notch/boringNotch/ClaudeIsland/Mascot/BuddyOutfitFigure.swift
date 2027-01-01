//
//  BuddyOutfitFigure.swift
//  boringNotch
//
//  kxisland: draws what the buddy has on. Its clips and reels are pictures of a
//  model, and so is a piece: turned 60 to 100 ways. <skin>_places.json says for
//  every frame which of these fits, and how it is moved and stretched to sit on
//  the head there, so one more hat is one more picture. Where something passes
//  in front (its tongue, a hand, a burger), a mask cuts that out: for the little
//  monster it is the same for all pieces of a slot, the little fish has one for
//  each. Where an act has a hat or glasses of its own, these fly off and come
//  back. Made by the scripts in build/notch-buddy (HATS.md) for the little
//  monster, and by wear.py and wear_pack.py for the little fish.
//

import AppKit
import AVFoundation

/// Where the head and the face are in every frame.
@MainActor
final class BuddyPlaces {
    /// Those of one skin; the ones asked for last are kept.
    static func of(_ skin: BuddySkin) -> BuddyPlaces {
        if known?.skin != skin { known = BuddyPlaces(skin) }
        return known!
    }
    private static var known: BuddyPlaces?

    struct Place {
        /// Which picture of the piece.
        let view: Int
        /// From the middle of the picture (of a hat; or between the eyes) to the canvas, y up.
        let transform: CGAffineTransform
    }

    private struct Sheet: Decodable {
        /// x, y, width and height of a picture in points, from that middle, y down.
        let cell: [Double]
        /// For the acts, reels and poses where something is in front: the mask of every frame, from 1; 0: nothing is in the way.
        let fronts: [String: [Int]]
    }

    private struct Slot: Decodable {
        let poses: [String: [Double]]
        let reels, acts: [String: [[Double]]]
        /// One for all pieces …
        let cell: [Double]?
        let fronts: [String: [Int]]?
        /// … or one for each.
        let pieces: [String: Sheet]?
    }

    let skin: BuddySkin
    private let slots: [BuddySlot: Slot]
    private var masks: [String: [CGImage]] = [:]
    private var reels: [BuddySlot: [BuddyReel: [Place?]]] = [:]

    private init(_ skin: BuddySkin) {
        self.skin = skin
        let file = skin.url("places", "json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([String: Slot].self, from: $0) } ?? [:]
        slots = Dictionary(uniqueKeysWithValues: file.compactMap { name, slot in BuddySlot(rawValue: name).map { ($0, slot) } })
    }

    fileprivate func cell(_ piece: BuddyPiece) -> CGRect? {
        guard let slot = slots[piece.slot], let cell = slot.pieces?[piece.rawValue]?.cell ?? slot.cell, cell.count == 4 else { return nil }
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
    func places(_ slot: BuddySlot, _ act: BuddyAct) -> [Place?] { places(slot, clip: act.rawValue) }
    func places(_ slot: BuddySlot, clip: String) -> [Place?] { slots[slot]?.acts[clip]?.map(Self.place) ?? [] }

    /// What is left to see of a piece in every frame of an act, a reel or a pose, where not all of it is; a nil frame: all.
    func masks(_ piece: BuddyPiece, _ name: String) -> [CGImage?]? {
        guard let slot = slots[piece.slot], let cell = cell(piece) else { return nil }
        let own = slot.pieces?[piece.rawValue], sheet = "front_" + (own == nil ? piece.slot.rawValue : piece.rawValue)
        guard let numbers = own?.fronts[name] ?? slot.fronts?[name] else { return nil }
        let known = masks[sheet] ?? BuddyPieceFigure.pictures(sheet, of: skin, columns: 16, cell.size)
        masks[sheet] = known
        return numbers.map { known.indices.contains($0 - 1) ? known[$0 - 1] : nil }
    }

    /// Something is in front of it now and then while it stands or sits, too.
    fileprivate func isCovered(_ piece: BuddyPiece) -> Bool {
        let fronts = slots[piece.slot]?.pieces?[piece.rawValue]?.fronts ?? [:]
        return BuddyPose.allCases.contains { fronts[$0.rawValue] != nil } || BuddyReel.allCases.contains { fronts[$0.rawValue] != nil }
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
    /// Hides what something passes in front of, between the clips; nil: nothing ever does.
    let cover: CALayer?
    let piece: BuddyPiece
    private let places: BuddyPlaces
    private let views: [CGImage]

    /// Of what is worn, or was last.
    private static var known: [BuddySlot: (piece: BuddyPiece, views: [CGImage])] = [:]

    /// What a skin has on, the hat last: it covers the rim of the glasses.
    static func worn(by skin: BuddySkin) -> [BuddyPiece] {
        let outfit = BuddyOutfitStore.shared.outfit(of: skin)
        return [.face, .head].compactMap { outfit[$0] }
    }

    init?(_ piece: BuddyPiece) {
        self.piece = piece
        places = BuddyPlaces.of(piece.skin)
        guard let cell = places.cell(piece) else { return nil }
        if Self.known[piece.slot]?.piece != piece { Self.known[piece.slot] = (piece, Self.pictures(piece.views, of: piece.skin, columns: 8, cell.size)) }
        views = Self.known[piece.slot]?.views ?? []
        cover = places.isCovered(piece) ? CALayer() : nil
        guard !views.isEmpty else { return nil }
        layer.bounds = CGRect(origin: .zero, size: cell.size)
        layer.anchorPoint = CGPoint(x: -cell.minX / cell.width, y: cell.maxY / cell.height)
        layer.minificationFilter = .linear
        cover?.frame = layer.bounds
        layer.mask = cover
    }

    /// A sheet, cut up.
    fileprivate static func pictures(_ name: String, of skin: BuddySkin, columns: Int, _ size: CGSize) -> [CGImage] {
        guard let url = skin.url(name, "png"), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let sheet = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return [] }
        let width = sheet.width / columns, height = Int((Double(width) * size.height / size.width).rounded())
        return (0..<columns * (sheet.height / height)).compactMap {
            sheet.cropping(to: CGRect(x: $0 % columns * width, y: $0 / columns * height, width: width, height: height))
        }
    }

    func show(_ pose: BuddyPose) { show(places.place(piece.slot, pose), places.masks(piece, pose.rawValue)?.first ?? nil) }
    func show(_ frame: NotchBuddyReels.Frame) { show(place(frame), mask(frame)) }

    private func place(_ frame: NotchBuddyReels.Frame) -> BuddyPlaces.Place? {
        let all = places.places(piece.slot, frame.reel)
        return all.indices.contains(frame.number) ? all[frame.number] : nil
    }

    private func mask(_ frame: NotchBuddyReels.Frame) -> CGImage? {
        guard let all = places.masks(piece, frame.reel.rawValue), all.indices.contains(frame.number) else { return nil }
        return all[frame.number]
    }

    /// Place nil: it is off.
    private func show(_ place: BuddyPlaces.Place?, _ mask: CGImage?) {
        cover?.contents = mask ?? Self.whole
        layer.isHidden = place == nil
        guard let place, views.indices.contains(place.view) else { return }
        layer.contents = views[place.view]
        layer.setAffineTransform(place.transform)
    }

    /// The same over time, one value for every frame.
    func track(_ frames: [NotchBuddyReels.Frame]) -> [(path: String, values: [Any])] { track(frames.map(place)) }
    /// For the contents of `cover`.
    func covers(_ frames: [NotchBuddyReels.Frame]) -> [Any] { frames.compactMap { mask($0) ?? Self.whole } }

    func track(_ places: [BuddyPlaces.Place?]) -> [(path: String, values: [Any])] {
        [("contents", places.map { views[min($0?.view ?? 0, views.count - 1)] }),
         ("transform", places.map { NSValue(caTransform3D: CATransform3DMakeAffineTransform($0?.transform ?? .identity)) }),
         ("opacity", places.map { $0 == nil ? 0 : 1 })]
    }

    /// Puts it on for a clip; `clock` has the time of the clip.
    func play(_ clip: String, on clock: CALayer) {
        let track = track(places.places(piece.slot, clip: clip))
        guard track.first?.values.isEmpty == false else { return }
        for (path, values) in track { Self.add(path, values, to: layer) }
        layer.mask = nil
        if let masks = places.masks(piece, clip), let whole = Self.whole {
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
