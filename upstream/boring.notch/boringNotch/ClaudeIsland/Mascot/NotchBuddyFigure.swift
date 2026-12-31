//
//  NotchBuddyFigure.swift
//  boringNotch
//
//  kxisland: the notch buddy between two clips, drawn live from pictures of the
//  same model: the character without pupils in each of its poses, a pupil and
//  seven steps of a closing lid for each eye. At rest it is the same picture a
//  clip starts and ends on. In headphones and at its laptop it moves by reels
//  (NotchBuddyReels), which carry the eyes along. Also draws what is in the air
//  around it: rain, snow, the Zs when it sleeps, notes, code and gears. The
//  pictures are those of the skin that is worn. The little monster's pupils sit
//  on round eyeballs; the little fish's irises are cut to the shape of her eyes.
//

import AppKit

@MainActor
final class NotchBuddyFigure {
    /// Every picture and clip is drawn on this canvas, for a notch 32 pt high. Points are from its top left.
    static let canvas = CGSize(width: 140, height: 100)
    /// Where the character stands.
    static let feet = CGPoint(x: 50, y: 31)

    let layer = CALayer()
    private(set) var pose: BuddyPose = .standing

    /// Leans and breathes about the feet.
    private let body = CALayer()
    private let picture = CALayer()
    /// The frames of the reels; covers only a part of the canvas.
    private let film = CALayer()
    /// The middle of an eye: its pupil and its lids hang on it, so that a reel can carry them along.
    private let holders = [CALayer(), CALayer()]
    /// The pupil, cut to the eye where the skin has a picture of its shape.
    private let balls = [CALayer(), CALayer()]
    private let shapes = [CALayer(), CALayer()]
    private let pupils = [CALayer(), CALayer()]
    private let lids = [CALayer(), CALayer()]
    /// What it has on, over the eyes: they come up to the edge of a hat.
    private var pieces: [BuddyPieceFigure] = []
    private let air = CALayer()
    /// Reels follow each other without a gap: the next one is added while the last still plays, so they take turns.
    /// At the laptop in headphones there can be four: a nod, the next one, back to the keys, a hit on them.
    private var turn = 0

    // The little monster's, from the model (geometry.json of build/notch-buddy/acts/live.py), left eye first.
    private static let radius = [4.370, 3.407]
    /// Half the angle a pupil takes up on its eyeball.
    private static let spread = [0.40, 0.42]
    private static let sockets: [BuddyPose: [CGPoint]] = [
        .standing: [CGPoint(x: 45.106, y: 10.889), CGPoint(x: 53.920, y: 11.306)],
        .umbrella: [CGPoint(x: 43.600, y: 12.702), CGPoint(x: 52.397, y: 12.953)],
        .woolly: [CGPoint(x: 45.082, y: 11.665), CGPoint(x: 53.878, y: 11.916)],
    ]
    /// How far down the lid is in each of its pictures.
    private static let lidSteps = [0.15, 0.30, 0.45, 0.60, 0.75, 0.88, 1]

    /// The middles of the eyes; empty when they are shut.
    private(set) var eyes: [CGPoint] = []

    init() {
        layer.bounds = CGRect(origin: .zero, size: Self.canvas)
        body.bounds = layer.bounds
        body.anchorPoint = CGPoint(x: Self.feet.x / Self.canvas.width, y: 1 - Self.feet.y / Self.canvas.height)
        body.position = Self.point(Self.feet)
        layer.addSublayer(body)
        picture.frame = body.bounds
        picture.minificationFilter = .linear
        body.addSublayer(picture)
        let place = NotchBuddyReels.place
        film.frame = CGRect(x: place.minX, y: Self.canvas.height - place.maxY, width: place.width, height: place.height)
        film.minificationFilter = .linear
        film.isHidden = true
        body.addSublayer(film)
        for eye in 0...1 {
            holders[eye].bounds = CGRect(x: 0, y: 0, width: Self.eyeSide, height: Self.eyeSide)
            body.addSublayer(holders[eye])
            pupils[eye].bounds = CGRect(x: 0, y: 0, width: 16 / 3.0, height: 16 / 3.0) // 3 px a point, like the pictures
            pupils[eye].minificationFilter = .linear
            balls[eye].frame = holders[eye].bounds
            shapes[eye].frame = holders[eye].bounds
            balls[eye].addSublayer(pupils[eye])
            holders[eye].addSublayer(balls[eye])
            lids[eye].frame = holders[eye].bounds
            lids[eye].minificationFilter = .linear
            lids[eye].isHidden = true
            holders[eye].addSublayer(lids[eye])
        }
        layer.addSublayer(air)
        show(.standing)
    }

    /// The skin the eyes are of.
    private var skin: BuddySkin?
    private var outfit: [BuddyPiece] = []

    /// Puts on the skin and the pieces that are worn now.
    private func dress() {
        skin = BuddySkinStore.shared.worn
        outfit = BuddyPieceFigure.worn
        pieces.forEach { $0.layer.removeFromSuperlayer() }
        pieces = outfit.compactMap(BuddyPieceFigure.init)
        pieces.forEach { body.addSublayer($0.layer) }
        for eye in 0...1 {
            pupils[eye].contents = Pictures.shared.pupils[eye]
            shapes[eye].contents = Pictures.shared.eyeShapes[eye]
            balls[eye].mask = Pictures.shared.eyeShapes[eye] == nil ? nil : shapes[eye]
            // Round eyes do not tip: nothing else would turn them back.
            balls[eye].setAffineTransform(.identity)
        }
    }

    private static func point(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: canvas.height - point.y) }
    /// Of a picture of the lids.
    private static let eyeSide = 32 / 3.0

    func show(_ pose: BuddyPose, _ gaze: BuddyGaze = BuddyGaze()) {
        self.pose = pose
        if skin != BuddySkinStore.shared.worn || outfit != BuddyPieceFigure.worn { dress() }
        stopReels()
        switch pose {
        case .listening: hold(NotchBuddyReels.shared.frames(of: .groove).first)
        case .working: hold(NotchBuddyReels.shared.frames(of: .tapLeft).first)
        case .jamming: hold(NotchBuddyReels.shared.frames(of: .nodLeft).first)
        default:
            picture.contents = Pictures.shared.poses[pose]
            picture.isHidden = false
            film.isHidden = true
            pieces.forEach { $0.show(BuddyPlaces.shared.place($0.slot, pose)) }
            eyes = pose == .asleep ? [] : NotchBuddyReels.shared.eyes.map { $0.sockets(pose) ?? [] } ?? Self.sockets[pose] ?? []
            for eye in 0...1 {
                if !eyes.isEmpty { holders[eye].position = Self.point(eyes[eye]) }
                tip(eye, by: 0)
            }
        }
        for eye in 0...1 {
            pupils[eye].isHidden = eyes.isEmpty
            lids[eye].isHidden = true
        }
        draw(gaze)
    }

    /// The shape of the character as it stands, in white, in the same place as `layer`.
    func silhouette() -> CALayer {
        let source = film.isHidden ? picture : film, shape = CALayer(), mask = CALayer()
        shape.bounds = layer.bounds
        shape.position = layer.position
        shape.setAffineTransform(layer.affineTransform())
        shape.backgroundColor = .white
        mask.frame = source.frame
        mask.contents = source.contents
        mask.minificationFilter = .linear
        shape.mask = mask
        return shape
    }

    // MARK: Reels

    /// One frame of a reel, and nothing moves.
    private func hold(_ frame: NotchBuddyReels.Frame?) {
        guard let frame else { return }
        picture.isHidden = true
        film.isHidden = false
        film.contents = frame.picture
        pieces.forEach { $0.show(place($0.slot, frame)) }
        eyes = frame.eyes
        for eye in eyes.indices {
            holders[eye].position = Self.point(eyes[eye])
            tip(eye, by: frame.tip)
        }
    }

    private func place(_ slot: BuddySlot, _ frame: NotchBuddyReels.Frame) -> BuddyPlaces.Place? {
        let places = BuddyPlaces.shared.places(slot, frame.reel)
        return places.indices.contains(frame.number) ? places[frame.number] : nil
    }

    /// What tips with the head: the lids, and the shape of an eye that is not round.
    private func tipping(_ eye: Int) -> [CALayer] { balls[eye].mask == nil ? [lids[eye]] : [lids[eye], balls[eye]] }

    private func tip(_ eye: Int, by degrees: Double) {
        for layer in tipping(eye) { layer.setAffineTransform(CGAffineTransform(rotationAngle: -degrees * .pi / 180)) }
    }

    /// Plays a reel from `start` on (the time of Core Animation, which plays it: nothing runs here meanwhile).
    /// Afterwards its last frame stays; after one that goes round, the first.
    func run(_ reel: BuddyReel, backwards: Bool = false, at start: CFTimeInterval, for length: CFTimeInterval) {
        let all = NotchBuddyReels.shared.frames(of: reel), frames = backwards ? all.reversed() : all
        guard frames.count > 1 else { return }
        hold(reel.isRound ? frames.first : frames.last)
        play(frames, at: start, for: length, calmly: reel == .stand)
    }

    /// Out of the middle of a round, back to its first frame the shorter way. `part`: how much of it has been played.
    func rewind(_ reel: BuddyReel, from part: Double, for length: CFTimeInterval) {
        let all = NotchBuddyReels.shared.frames(of: reel)
        guard all.count > 1 else { return }
        let here = min(max(Int(part * Double(all.count)), 0), all.count - 1)
        let way = here <= all.count / 2 ? all[...here].reversed() : Array(all[here...]) + [all[0]]
        stopReels()
        hold(all.first)
        guard way.count > 1 else { return }
        // No more than the screen can show.
        let count = min(way.count, max(2, Int(length * 60)))
        play((0..<count).map { way[$0 * (way.count - 1) / (count - 1)] }, at: CACurrentMediaTime(), for: length, calmly: false)
    }

    private func play(_ frames: [NotchBuddyReels.Frame], at start: CFTimeInterval, for length: CFTimeInterval, calmly: Bool) {
        turn = (turn + 1) % 4
        let turn = "\(turn) "
        func play(_ path: String, on layer: CALayer, _ values: [Any]) {
            let animation = CAKeyframeAnimation(keyPath: path)
            animation.values = values
            animation.calculationMode = .discrete
            animation.keyTimes = (0...values.count).map { NSNumber(value: Double($0) / Double(values.count)) }
            animation.beginTime = start
            animation.duration = length
            animation.preferredFrameRateRange = calmly ? Self.calmest : Self.calm
            layer.add(animation, forKey: turn + path)
        }
        play("contents", on: film, frames.map(\.picture))
        for piece in pieces {
            for (path, values) in piece.track(frames.map { place(piece.slot, $0) }) { play(path, on: piece.layer, values) }
        }
        for eye in eyes.indices {
            play("position", on: holders[eye], frames.map { NSValue(point: Self.point($0.eyes[eye])) })
            for layer in tipping(eye) { play("transform.rotation.z", on: layer, frames.map { -$0.tip * .pi / 180 }) }
        }
    }

    private func stopReels() {
        for layer in [film] + holders + balls + lids + pieces.map(\.layer) { layer.removeAllAnimations() }
    }

    func draw(_ gaze: BuddyGaze) {
        guard !eyes.isEmpty else { return body.setAffineTransform(.identity) }
        body.setAffineTransform(CGAffineTransform(a: 1, b: 0, c: gaze.lean, d: 1, tx: 0, ty: 0))
        let reach = NotchBuddyReels.shared.eyes?.reach
        for eye in 0...1 {
            let step = Self.lidSteps.lastIndex { gaze.lids[eye] >= $0 - 0.07 }
            lids[eye].isHidden = step == nil
            if let step { lids[eye].contents = Pictures.shared.lids[eye][step] }
            if let reach {
                pupils[eye].position = CGPoint(x: Self.eyeSide / 2 + reach[0] * gaze.eyes[eye].x, y: Self.eyeSide / 2 + reach[1] * gaze.eyes[eye].y)
                pupils[eye].setAffineTransform(CGAffineTransform(scaleX: gaze.pupils, y: gaze.pupils))
                continue
            }
            let way = gaze.eyes[eye], out = Self.radius[eye] * cos(Self.spread[eye])
            pupils[eye].position = CGPoint(x: Self.eyeSide / 2 + out * way.x, y: Self.eyeSide / 2 + out * way.y)
            // A disc on a ball: the further it turns away, the narrower it looks.
            let angle = atan2(way.y, way.x), narrow = max(0, 1 - way.x * way.x - way.y * way.y).squareRoot()
            pupils[eye].setAffineTransform(CGAffineTransform(rotationAngle: angle)
                .scaledBy(x: narrow * gaze.pupils, y: gaze.pupils).rotated(by: -angle))
        }
    }

    // MARK: In the air

    func clearAir() {
        air.sublayers?.forEach { $0.removeFromSuperlayer() }
        body.removeAllAnimations()
    }

    /// A few seconds of rain: on the umbrella, off its rim, and on the floor beside it.
    func rain(for seconds: Double) {
        for _ in 0..<Int(seconds * 3.4) {
            let start = Double.random(in: 0...seconds), size = Double.random(in: 1.9...2.7)
            switch Int.random(in: 0..<5) {
            case 0, 1:
                let x = Double.random(in: 29...34.5)
                fall(at: x, from: -2, to: 30, size: size, start: start)
            case 2, 3:
                let x = Double.random(in: 42...49), top = 7 - (x - 42) * 0.7
                fall(at: x, from: -3, to: top, size: size, start: start)
            default:
                // Gathers at the rim, then lets go.
                let rim = CGPoint(x: 72.3, y: 7)
                launch(Pictures.shared.drop, size: size * 1.1, along: [rim, rim], for: 0.9, start: start, scale: [0.1, 1])
                fall(at: rim.x, from: rim.y, to: 25, size: size * 1.1, start: start + 0.9)
            }
        }
    }

    private func fall(at x: Double, from top: Double, to bottom: Double, size: Double, start: Double) {
        let time = 0.08 + (bottom - top) / 95
        launch(Pictures.shared.drop, size: size, along: [CGPoint(x: x, y: top), CGPoint(x: x, y: bottom)], for: time, start: start, timing: .easeIn)
        for side in [-1.0, 1] {
            let out = side * .random(in: 1.4...2.6), up = Double.random(in: 1.4...2.8)
            launch(Pictures.shared.drop, size: size * 0.5, along: [CGPoint(x: x, y: bottom), CGPoint(x: x + out * 0.55, y: bottom - up), CGPoint(x: x + out, y: bottom)],
                   for: 0.26, start: start + time, scale: [1, 0.5], isCurved: true)
        }
    }

    /// A few seconds of snow.
    func snow(for seconds: Double) {
        for _ in 0..<Int(seconds * 1.3) {
            let time = Double.random(in: 4.2...6.5), x = Double.random(in: 30...63), sway = Double.random(in: -2.6...2.6)
            let path = (0...4).map { step -> CGPoint in
                let part = Double(step), aside = step % 2 == 0 ? 0 : sway
                return CGPoint(x: x + aside + part * 0.4, y: part * 8.3 - 3)
            }
            launch(Pictures.shared.flake, size: .random(in: 2.6...4.2), along: path, for: time, start: .random(in: 0...max(0.1, seconds - time)),
                   turn: .random(in: -2...2), isCurved: true)
        }
    }

    /// One breath in and out, and a Z.
    func snore() {
        let breath = CAKeyframeAnimation(keyPath: "transform.scale.y")
        breath.values = [1, 1.035, 1]
        breath.keyTimes = [0, 0.42, 1]
        breath.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 2)
        breath.duration = 2.9
        breath.preferredFrameRateRange = Self.calm
        body.add(breath, forKey: "breath")
        let way = Double.random(in: -1...1)
        launch(Pictures.shared.zed, size: 6.2, along: [CGPoint(x: 61, y: 13), CGPoint(x: 64 + way, y: 9.5), CGPoint(x: 62.5 + way, y: 6), CGPoint(x: 65.5 + way, y: 2)],
               for: 2.6, start: 1.1, scale: [0.35, 1.1], turn: 0.35, isCurved: true)
    }

    /// A note drifts off, on one side of its head or the other; `isLeft`: the right one is taken.
    func note(isLeft: Bool = false) {
        let side = !isLeft && Bool.random() ? 1.0 : -1.0, x = 50 + side * .random(in: 14...15.5), sway = Double.random(in: 1...2)
        launch(Pictures.shared.notes.randomElement() ?? nil, size: 6.5, along: [CGPoint(x: x, y: 15), CGPoint(x: x + side * sway * 0.5, y: 10.5), CGPoint(x: x - side * sway, y: 6), CGPoint(x: x, y: 2)],
               for: 1.9, start: 0, scale: [0.4, 1], turn: side * 0.5, isCurved: true)
    }

    /// A bit of code flies up from behind the lid of the laptop. It stays in the notch, whose side is close by.
    func code(after start: Double) {
        let side = Bool.random() ? 1.0 : -1.0, far = Double.random(in: 12.5...14.5), top = Double.random(in: 4...7)
        launch(Pictures.shared.code.randomElement() ?? nil, size: 8, along: [CGPoint(x: 50 + side * 9, y: 20), CGPoint(x: 50 + side * far * 0.92, y: top + 4), CGPoint(x: 50 + side * far, y: top), CGPoint(x: 50 + side * (far + 1), y: top + 4)],
               for: 0.9, start: start, scale: [0.5, 1], turn: side * -0.9, isCurved: true)
    }

    /// Two gears turn beside its head for as long as it thinks (until `clearAir`).
    func gears() {
        for (index, gear) in [(size: 8.4, at: CGPoint(x: 64.6, y: 5), turn: 5.0), (size: 5.6, at: CGPoint(x: 66, y: 11.4), turn: -3.75)].enumerated() {
            let wheel = CALayer()
            wheel.contents = Pictures.shared.gears[index]
            wheel.bounds = CGRect(x: 0, y: 0, width: gear.size, height: gear.size)
            wheel.position = Self.point(gear.at)
            wheel.minificationFilter = .trilinear
            air.addSublayer(wheel)
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.byValue = -2 * Double.pi * (gear.turn > 0 ? 1 : -1)
            turn.duration = abs(gear.turn)
            turn.preferredFrameRateRange = Self.calm
            wheel.add(turn.loopingForever(), forKey: "turn")
            let pop = CASpringAnimation(keyPath: "transform.scale")
            pop.fromValue = 0.01
            pop.toValue = 1
            pop.stiffness = 260
            pop.damping = 15
            pop.duration = pop.settlingDuration
            pop.beginTime = CACurrentMediaTime() + Double(index) * 0.12
            pop.fillMode = .backwards
            wheel.add(pop, forKey: "pop")
        }
    }

    private static let calm = CAFrameRateRange(minimum: 20, maximum: 60, preferred: 30)
    /// Breathing goes on all day, fifteen pictures a second.
    private static let calmest = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 15)

    /// A picture that flies along a path once and is gone.
    private func launch(_ image: CGImage?, size: Double, along path: [CGPoint], for time: Double, start: Double, scale: [Double] = [1, 1],
                        turn: Double = 0, timing: CAMediaTimingFunctionName = .linear, isCurved: Bool = false) {
        let sprite = CALayer()
        sprite.contents = image
        sprite.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        sprite.minificationFilter = .trilinear
        sprite.opacity = 0
        air.addSublayer(sprite)
        let move = CAKeyframeAnimation(keyPath: "position")
        move.values = path.map { NSValue(point: Self.point($0)) }
        move.calculationMode = isCurved ? .cubic : .linear
        let show = CAKeyframeAnimation(keyPath: "opacity")
        show.values = [0, 1, 1, 0]
        show.keyTimes = [0, 0.12, 0.85, 1]
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = scale[0]
        grow.toValue = scale[1]
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = -turn / 2
        spin.toValue = turn / 2
        let flight = CAAnimationGroup()
        flight.animations = [move, show, grow, spin]
        flight.timingFunction = CAMediaTimingFunction(name: timing)
        flight.duration = time
        flight.beginTime = CACurrentMediaTime() + start
        flight.preferredFrameRateRange = Self.calm
        sprite.add(flight, forKey: "flight")
        DispatchQueue.main.asyncAfter(deadline: .now() + start + time + 0.1) { sprite.removeFromSuperlayer() }
    }

    // MARK: Pictures

    /// Cut from the sheets once, for all notches.
    @MainActor
    private final class Pictures {
        /// Those of the skin that is worn.
        static var shared: Pictures {
            if known.skin != BuddySkinStore.shared.worn { known = Pictures(BuddySkinStore.shared.worn) }
            return known
        }
        private static var known = Pictures(BuddySkinStore.shared.worn)

        let skin: BuddySkin
        let poses: [BuddyPose: CGImage]
        let pupils: [CGImage?]
        /// How much of a pupil shows; nil: all of it.
        let eyeShapes: [CGImage?]
        let lids: [[CGImage?]]
        let drop: CGImage?
        let flake: CGImage?
        let zed: CGImage?
        let notes: [CGImage?]
        let code: [CGImage?]
        let gears: [CGImage?]

        private init(_ skin: BuddySkin) {
            self.skin = skin
            func load(_ name: String, of skin: BuddySkin) -> CGImage? {
                guard let url = skin.url(name, "png"),
                      let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                return CGImageSourceCreateImageAtIndex(source, 0, nil)
            }
            func cell(_ sheet: CGImage?, _ column: Int, _ row: Int = 0, side: Int = 32) -> CGImage? {
                sheet?.cropping(to: CGRect(x: side * column, y: side * row, width: side, height: side))
            }
            poses = Dictionary(uniqueKeysWithValues: BuddyPose.allCases.compactMap { pose in load(pose.rawValue, of: skin).map { (pose, $0) } })
            // The same rain, notes and gears for all.
            let pupils = load("pupils", of: skin), shapes = load("eyemask", of: skin), lids = load("lids", of: skin), air = load("air", of: .monster)
            eyeShapes = [cell(shapes, 0), cell(shapes, 1)]
            self.pupils = [cell(pupils, 0, side: 16), cell(pupils, 1, side: 16)]
            self.lids = (0...1).map { eye in (0..<NotchBuddyFigure.lidSteps.count).map { cell(lids, $0, eye) } }
            drop = cell(air, 0)
            flake = cell(air, 1)
            zed = cell(air, 2)
            notes = (3...5).map { cell(air, $0) }
            code = (6...12).map { cell(air, $0) }
            gears = (13...14).map { cell(air, $0) }
        }
    }
}
