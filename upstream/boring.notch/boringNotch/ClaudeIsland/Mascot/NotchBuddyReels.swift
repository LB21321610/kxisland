//
//  NotchBuddyReels.swift
//  boringNotch
//
//  kxisland: the few frames the notch buddy moves by between two clips while
//  music plays or Claude works: a groove two beats long, a hit on the keys,
//  fingers drumming; those of the laptop once more in headphones. The character has no pupils in them: NotchBuddyFigure draws
//  the eyes on top, so they stay alive. Rendered and packed by reels.py and
//  reels_pack.py (build/notch-buddy/acts). Every skin has its own (BuddySkins.swift).
//

import AppKit

enum BuddyReel: String, CaseIterable {
    /// Stands, breathes and sways a little. The little monster has none: it is a single picture then.
    case stand = "stand_idle"
    /// Two beats, over and over; the first frame is on the beat and how it stands in headphones.
    case groove = "tune_groove"
    /// Four beats with its arms up.
    case sway = "tune_sway"
    /// One hit on the keys. Starts and ends with both hands on them.
    case tapLeft = "tapL", tapRight = "tapR"
    /// From the keys to waiting (its cheek in one hand), and fingers drumming on the lid.
    case waitIn = "wait_in", drum = "wait_drum"
    /// From the keys to thinking (looks up), and a finger on its lip.
    case thinkIn = "think_in", ponder = "think_tap"

    /// In headphones at the keys: a nod, one beat long, to one side and the other. They start as it sits there, on the beat.
    case nodLeft = "jam_nodL", nodRight = "jam_nodR"
    case jamTapLeft = "jam_tapL", jamTapRight = "jam_tapR"
    case jamWaitIn = "jam_wait_in", jamDrum = "jam_wait_drum", waitNod = "jam_wait_nod"
    case jamThinkIn = "jam_think_in", jamPonder = "jam_think_tap", thinkNod = "jam_think_nod"

    var beats: Double {
        switch self {
        case .sway: 4
        case .groove, .jamPonder: 2
        default: 1
        }
    }

    /// Goes round: after its last frame comes the first.
    var isRound: Bool { [.stand, .groove, .nodLeft, .nodRight, .waitNod, .thinkNod].contains(self) }
    /// Seconds of one round of `stand`.
    static let breath = 6.4
}

@MainActor
final class NotchBuddyReels {
    /// Those of one skin; two while one takes the place of the other.
    static func of(_ skin: BuddySkin) -> NotchBuddyReels {
        if let made = known[skin] { return made }
        let made = NotchBuddyReels(skin)
        known[skin] = made
        return made
    }
    private static var known: [BuddySkin: NotchBuddyReels] = [:]
    static func forget(allBut skin: BuddySkin) { known = known.filter { $0.key == skin } }

    /// The part of the canvas a frame covers.
    static let place = CGRect(x: 24, y: 0, width: 54, height: 34)
    private static let cell = CGSize(width: 162, height: 102)

    struct Frame {
        let reel: BuddyReel
        let number: Int
        let picture: CGImage
        /// The middles of the eyes, on the canvas.
        let eyes: [CGPoint]
        /// How far the head is tipped to the right, in degrees.
        let tip: Double
    }

    /// Which way the eyes look in the picture of a pose, and how far the lids hang.
    struct Look: Decodable {
        let look: [[Double]]
        let lid: Double
        var ways: [BuddyGaze.Way] { look.map { .init(x: $0[0], y: $0[1]) } }
    }

    /// Eyes of another make than the little monster's: painted on the face, so the lids cover part of the iris.
    struct Eyes: Decodable {
        /// How far an iris moves to the side and up for a whole `BuddyGaze.Way`, in points of the canvas.
        let reach: [Double]
        /// Of the poses that are single pictures: left eye x, y, right eye x, y, tip.
        let places: [String: [Double]]

        func sockets(_ pose: BuddyPose) -> [CGPoint]? {
            places[pose.rawValue].map { [CGPoint(x: $0[0], y: $0[1]), CGPoint(x: $0[2], y: $0[3])] }
        }
    }

    private struct Index: Decodable {
        let reels: [String: [[Double]]]
        let poses: [String: Look]
        let eyes: Eyes?
    }

    private let skin: BuddySkin
    private let index: Index?
    private var frames: [BuddyReel: [Frame]] = [:]

    private init(_ skin: BuddySkin) {
        self.skin = skin
        index = skin.url("reels", "json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Index.self, from: $0) }
    }

    func look(_ pose: String) -> Look? { index?.poses[pose] }
    /// nil: the little monster's (NotchBuddyFigure).
    var eyes: Eyes? { index?.eyes }

    /// Cut from its sheet when first needed.
    func frames(of reel: BuddyReel) -> [Frame] {
        if let known = frames[reel] { return known }
        let made = load(reel)
        frames[reel] = made
        return made
    }

    /// Neither music nor work: they take a few megabytes. Standing goes on all day.
    func forget() { frames = frames.filter { $0.key == .stand } }

    private func load(_ reel: BuddyReel) -> [Frame] {
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let places = index?.reels[reel.rawValue],
              let url = skin.url("reel_" + reel.rawValue, "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let sheet = CGImageSourceCreateImageAtIndex(source, 0, options),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return [] }
        let width = Int(Self.cell.width), height = Int(Self.cell.height)
        return places.enumerated().compactMap { number, place in
            // A picture of its own: a cut-out would keep the whole sheet with every frame.
            let part = CGRect(x: number % 8 * width, y: number / 8 * height, width: width, height: height)
            guard place.count == 5, let cut = sheet.cropping(to: part),
                  let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            else { return nil }
            context.draw(cut, in: CGRect(origin: .zero, size: Self.cell))
            guard let picture = context.makeImage() else { return nil }
            return Frame(reel: reel, number: number, picture: picture, eyes: [CGPoint(x: place[0], y: place[1]), CGPoint(x: place[2], y: place[3])], tip: place[4])
        }
    }
}
