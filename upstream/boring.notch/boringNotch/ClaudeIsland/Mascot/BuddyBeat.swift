//
//  BuddyBeat.swift
//  boringNotch
//
//  kxisland: finds the beat of the music, so that the notch buddy can dance to
//  it. Gets the strength of four bands thirty times a second (MusicAudioTap) and
//  keeps when something set in, for the last few seconds: how long a beat is comes
//  from how well that matches itself one, two and four beats later, where it falls
//  from when most sets in. Right for 147 of 157 of Apple's drum loops. Only
//  numbers (Foundation only): tools/dev/buddy-tests.
//

import Foundation

struct BuddyBeat: Equatable {
    /// Seconds from one beat to the next, and when one of them fell.
    struct Pulse: Equatable {
        var period: TimeInterval
        var at: TimeInterval

        /// The beat closest to a moment.
        func nearest(to time: TimeInterval) -> TimeInterval { at + ((time - at) / period).rounded() * period }
    }

    /// Without a beat to go by; as fast as the clips were made (render: GB in acts_j_tune.py).
    static let usual: TimeInterval = 16.0 / 30
    /// Faster and slower music is counted in twos or halves.
    static let periods: ClosedRange<TimeInterval> = 0.40...0.80
    /// A beat that has not been heard for this long is over.
    static let memory: TimeInterval = 3
    private static let rate = 30.0
    private static let kept = Int(rate * 7)
    private static let every: TimeInterval = 0.5

    /// How suddenly something set in, once every 1/30 s.
    private var onsets: [Double] = []
    /// How strong each band has been lately.
    private var averages: [Double] = []
    /// When it last heard something, and the time of the last sample: up to half a sample off.
    private var last: TimeInterval?
    private var clock: TimeInterval = 0
    /// What set in since the last sample.
    private var held = 0.0
    private var nextLook: TimeInterval = 0
    private var pulse: Pulse?
    private var heardAt = -Double.infinity
    /// A new tempo has to show up twice.
    private var rumour: TimeInterval?

    /// `powers`: of the bands, not in dB.
    mutating func hear(_ powers: [Double], at time: TimeInterval) {
        let levels = powers.map { log10($0 + 1e-6) }
        guard let last, time - last < 0.5, time > last else {
            // The first sound, or after a gap.
            self = BuddyBeat()
            self.last = time
            clock = time
            averages = levels
            return
        }
        // Kick, snare and hats count the same, and none of them can drown the others.
        var onset = 0.0
        for (band, level) in levels.enumerated() {
            onset += min(1.5, max(0, level - averages[band]))
            averages[band] += (level - averages[band]) * 0.25
        }
        self.last = time
        // A late timer: the same again, so that a sample stays a thirtieth of a second. An early one: kept for the next.
        held = max(held, onset)
        guard time - clock > 0.5 / Self.rate else { return }
        while time - clock > 0.5 / Self.rate {
            clock += 1 / Self.rate
            onsets.append(held)
        }
        held = 0
        if onsets.count > Self.kept { onsets.removeFirst(onsets.count - Self.kept) }
        guard time >= nextLook, onsets.count >= Int(Self.rate * 4) else { return }
        nextLook = time + Self.every
        look()
    }

    /// nil: nothing steady heard lately.
    func pulse(at time: TimeInterval) -> Pulse? { time - heardAt < Self.memory ? pulse : nil }

    private mutating func look() {
        let mean = onsets.reduce(0, +) / Double(onsets.count), wave = onsets.map { $0 - mean }
        let longest = Int(Self.periods.upperBound * 4 * Self.rate) + 2
        let match = (0...min(longest, wave.count - 1)).map { lag in
            zip(wave.dropFirst(lag), wave).reduce(0) { $0 + $1.0 * $1.1 } / Double(wave.count - lag)
        }
        guard match[0] > 1e-6, match.count > longest else { return }
        func at(_ lag: Double) -> Double {
            let low = Int(lag), part = lag - Double(low)
            return low + 1 < match.count ? match[low] * (1 - part) + match[low + 1] * part : 0
        }
        // One beat later, two, four (a bar); the middle of the range wins a tie between a tempo and its double.
        func score(_ period: TimeInterval) -> Double {
            let lag = period * Self.rate, fits = (at(lag) + at(lag * 2) + at(lag * 4)) / 3 / match[0]
            return fits * exp(-pow(log(period / Self.usual) / 0.9, 2))
        }
        let best = stride(from: Self.periods.lowerBound, through: Self.periods.upperBound, by: 0.002).max { score($0) < score($1) }!
        guard score(best) > 0.14 else { return }
        var period = best
        if let pulse, heardAt > clock - Self.memory {
            if abs(best / pulse.period - 1) < 0.04 {
                period = pulse.period + (best - pulse.period) * 0.4
                rumour = nil
            } else if let rumour, abs(best / rumour - 1) < 0.04 {
                self.rumour = nil
            } else {
                rumour = best
                period = pulse.period
            }
        }
        // Where in the beat most sets in, the last few seconds counting most: once in a beat, or twice as strongly.
        var x = 0.0, y = 0.0, x2 = 0.0, y2 = 0.0
        for (index, onset) in onsets.enumerated() {
            let ago = Double(onsets.count - 1 - index) / Self.rate, turn = -2 * Double.pi * ago / period, weight = onset * exp(-ago / 3)
            x += weight * cos(turn)
            y += weight * sin(turn)
            x2 += weight * cos(2 * turn)
            y2 += weight * sin(2 * turn)
        }
        var angle = atan2(y, x)
        if hypot(x, y) < hypot(x2, y2) * 0.4 {
            // Of the two, the one that is a little stronger.
            angle = atan2(y2, x2) / 2
            if x * cos(angle) + y * sin(angle) < 0 { angle += .pi }
        }
        // It shows a little later than it is heard.
        pulse = Pulse(period: period, at: clock + angle / (2 * .pi) * period - 1.2 / Self.rate)
        heardAt = clock
    }
}
