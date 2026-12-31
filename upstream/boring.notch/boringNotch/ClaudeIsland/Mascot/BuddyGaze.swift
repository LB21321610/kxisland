//
//  BuddyGaze.swift
//  boringNotch
//
//  kxisland: what the notch buddy's eyes do between two acts. They follow the
//  pointer, each on its own (so it squints when the pointer is close), lose
//  interest once it stops, look about, blink, wink, and droop at night. Only
//  numbers and springs, no drawing (Foundation only): tools/dev/buddy-tests.
//

import Foundation

struct BuddyGaze {
    /// The way a pupil points: right and up; the length is the sine of the angle.
    struct Way: Equatable {
        var x: Double
        var y: Double
    }

    /// One down left, one up right: how the little monster is drawn, so every clip of it starts and ends like this. Other skins say how they look (NotchBuddyReels).
    static let rest = [Way(x: -0.288, y: -0.233), Way(x: 0.080, y: 0.154)]
    /// The furthest an eye turns (41 degrees).
    static let most = 0.66
    static let settleTime: TimeInterval = 0.18
    private static let haste = 11.0
    /// How far in front of the screen the pointer seems to be, in points of the canvas.
    private static let depth = 80.0
    /// Closer than this it squints; from `crossed` on as much as it can.
    private static let squints = 75.0, crossed = 30.0

    /// The way from an eye to a point that is `right` and `up` of it.
    static func way(right: Double, up: Double) -> Way {
        let distance = hypot(right, up)
        guard distance > 0.01 else { return Way(x: 0, y: 0) }
        let turn = min(most, distance / hypot(distance, depth))
        return Way(x: right / distance * turn, y: up / distance * turn)
    }

    /// Both eyes to one point, given where it is from each. Up close they cross, more than real eyes would.
    static func ways(_ offsets: [(right: Double, up: Double)]) -> [Way] {
        var ways = offsets.map { way(right: $0.right, up: $0.up) }
        guard ways.count == 2 else { return ways }
        let distance = hypot(offsets[0].right, offsets[0].up)
        let squint = 3.5 * min(1, max(0, (squints - distance) / (squints - crossed))) * (ways[0].x - ways[1].x) / 2
        for (eye, inward) in [(0, squint), (1, -squint)] {
            ways[eye].x += inward
            let turn = hypot(ways[eye].x, ways[eye].y)
            if turn > most { ways[eye] = Way(x: ways[eye].x / turn * most, y: ways[eye].y / turn * most) }
        }
        return ways
    }

    // What is drawn.
    private(set) var eyes = rest
    /// 0 open, 1 shut.
    private(set) var lids = [0.0, 0.0]
    /// Size of the pupils; 1 is normal.
    private(set) var pupils = 1.0
    /// How far the body leans to the right.
    private(set) var lean = 0.0

    /// Heavy lids while there is nothing to look at.
    var isSleepy = false
    /// Where the eyes point when there is nothing to see, and how far the lids hang meanwhile: as in the picture of the pose.
    private(set) var front = rest
    private(set) var hang = 0.0
    /// It has something in front of it: glances stay close to that.
    private(set) var isFocused = false
    /// When there is something to do again; `advance` has said it is still until then.
    private(set) var wakes: TimeInterval = 0

    private var random: () -> Double
    private var clock: TimeInterval?
    private var speeds = [Way(x: 0, y: 0), Way(x: 0, y: 0)]
    private var pupilSpeed = 0.0
    private var leanSpeed = 0.0
    private var droop = 0.0

    private var target: [Way]?
    private var isNear = false
    private var lastMove = -Double.infinity
    private var noticed = 0.0
    private var bored = -Double.infinity
    private var glance: (ways: [Way], until: TimeInterval)?
    private var nextGlance = 0.0
    private var blink: (start: TimeInterval, hold: TimeInterval, eyes: [Bool])?
    private var nextBlink = 0.0
    private(set) var isSettling = false
    private var goals = rest

    /// `random` gives numbers from 0 to 1.
    init(random: @escaping () -> Double = { .random(in: 0..<1) }) { self.random = random }

    private func some(_ range: ClosedRange<Double>) -> Double { range.lowerBound + (range.upperBound - range.lowerBound) * random() }

    // MARK: What happens to it

    /// The pointer moved; `ways` is where it is for each eye.
    mutating func look(_ ways: [Way], isNear: Bool, now: TimeInterval) {
        if now >= bored { noticed = now + 0.12 } // it takes a moment to notice
        // A jump of the eyes often goes with a blink.
        if let target, hypot(ways[0].x - target[0].x, ways[0].y - target[0].y) > 0.7, now - lastMove > 0.3, random() < 0.3 { nextBlink = min(nextBlink, now) }
        target = ways
        self.isNear = isNear
        lastMove = now
        bored = max(bored, now + some(1.5...3.5))
        glance = nil
        nextGlance = bored + some(3...8)
        wakes = min(wakes, noticed)
    }

    /// Another pose: the eyes go there by themselves.
    mutating func face(_ front: [Way], hang: Double, isFocused: Bool = true) {
        guard front != self.front || hang != self.hang || isFocused != self.isFocused else { return }
        self.front = front
        self.hang = hang
        self.isFocused = isFocused
        glance = nil
        wakes = 0
    }

    /// Eyes front for a clip; takes `settleTime`.
    mutating func settle() {
        isSettling = true
        target = nil
        glance = nil
        blink = nil
        bored = -.infinity
    }

    /// Exactly as the clips start and end, and free to look about again.
    mutating func reset(now: TimeInterval) {
        let front = front, hang = hang, isFocused = isFocused
        self = BuddyGaze(sleepy: isSleepy, random: random)
        self.front = front
        self.hang = hang
        self.isFocused = isFocused
        eyes = front
        goals = front
        droop = hang
        lids = [hang, hang]
        nextBlink = now + some(0.8...3)
        nextGlance = now + some(3...8)
        wakes = now
    }

    private init(sleepy: Bool, random: @escaping () -> Double) {
        isSleepy = sleepy
        self.random = random
    }

    // MARK: Time

    /// Moves on to `now`. False: nothing moves until `wakes`.
    mutating func advance(to now: TimeInterval) -> Bool {
        // After a rest it starts with a small step, not with a jump.
        var time = max(now - (clock ?? now), 0)
        if time > 0.05 { time = 1 / 60 }
        clock = now
        goals = plan(now)

        let steps = max(1, Int((time * 240).rounded(.up))), step = time / Double(steps)
        let hertz = isSettling ? Self.haste : 5.5, damping = isSettling ? 0.95 : 0.72
        let leanGoal = target != nil && now < bored && now >= noticed ? (goals[0].x + goals[1].x) / 2 * 0.075 : 0
        let pupilGoal = isNear && now < bored ? 1.16 : 1
        let droopGoal = isSettling ? hang : target != nil ? 0 : max(hang, isSleepy ? 0.34 : 0)
        for _ in 0..<steps where time > 0 {
            for eye in 0...1 {
                Self.spring(&eyes[eye].x, &speeds[eye].x, to: goals[eye].x, hertz: hertz, damping: damping, step: step)
                Self.spring(&eyes[eye].y, &speeds[eye].y, to: goals[eye].y, hertz: hertz, damping: damping, step: step)
            }
            Self.spring(&pupils, &pupilSpeed, to: pupilGoal, hertz: isSettling ? Self.haste : 4, damping: isSettling ? 0.95 : 0.6, step: step)
            Self.spring(&lean, &leanSpeed, to: leanGoal, hertz: isSettling ? Self.haste : 2.2, damping: isSettling ? 0.95 : 0.55, step: step)
            droop += (droopGoal - droop) * min(1, step * (isSettling ? 25 : 9))
        }

        let shut = blinking(now)
        for eye in 0...1 { lids[eye] = max(droop, shut[eye]) }

        let isStill = blink == nil && abs(droop - droopGoal) < 0.01
            && abs(pupils - pupilGoal) < 0.004 && abs(pupilSpeed) < 0.02
            && abs(lean - leanGoal) < 0.0006 && abs(leanSpeed) < 0.004
            && (0...1).allSatisfy { eye in
                hypot(eyes[eye].x - goals[eye].x, eyes[eye].y - goals[eye].y) < 0.004 && hypot(speeds[eye].x, speeds[eye].y) < 0.03
            }
        guard isStill else { return true }
        wakes = [nextBlink, target != nil ? (now < noticed ? noticed : bored) : glance?.until ?? nextGlance].min() ?? now + 1
        return false
    }

    /// Where the eyes want to be.
    private mutating func plan(_ now: TimeInterval) -> [Way] {
        if isSettling { return front }
        if let target {
            if now < noticed { return goals }
            if now < bored { return target }
            self.target = nil
            isNear = false
        }
        if let glance {
            if now < glance.until { return glance.ways }
            self.glance = nil
            nextGlance = now + some(4...10)
        }
        if now >= nextGlance {
            // Both to the same side, not quite together.
            var way = Way(x: some(-0.6...0.6), y: some(-0.45...0.5))
            if isFocused { way = Way(x: (front[0].x + front[1].x) / 2 + way.x * 0.5, y: (front[0].y + front[1].y) / 2 + way.y * 0.3) }
            glance = ([way, Way(x: way.x * 0.85 + some(-0.06...0.06), y: way.y * 0.85 + some(-0.06...0.06))], now + some(0.7...1.9))
            if random() < 0.35 { nextBlink = min(nextBlink, now) }
            return glance?.ways ?? front
        }
        return front
    }

    private static let closing = 0.07, opening = 0.12

    /// How far each lid is down for a blink.
    private mutating func blinking(_ now: TimeInterval) -> [Double] {
        if blink == nil, now >= nextBlink, !isSettling {
            let isWink = random() < 0.06
            blink = (now, isWink ? 0.28 : 0.03, isWink ? [false, true] : [true, true])
        }
        guard let blink else { return [0, 0] }
        let time = now - blink.start
        let shut: Double
        if time < Self.closing { shut = time / Self.closing }
        else if time < Self.closing + blink.hold { shut = 1 }
        else { shut = 1 - (time - Self.closing - blink.hold) / Self.opening }
        guard shut > 0 || time < Self.closing else {
            self.blink = nil
            nextBlink = now + (random() < 0.16 ? 0.08 : some(2.2...6.5)) // sometimes twice
            return [0, 0]
        }
        return blink.eyes.map { $0 ? shut : 0 }
    }

    private static func spring(_ value: inout Double, _ speed: inout Double, to goal: Double, hertz: Double, damping: Double, step: Double) {
        let pull = 2 * Double.pi * hertz
        speed += (pull * pull * (goal - value) - 2 * damping * pull * speed) * step
        value += speed * step
    }
}
