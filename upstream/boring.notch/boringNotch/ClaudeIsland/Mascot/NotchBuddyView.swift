//
//  NotchBuddyView.swift
//  boringNotch
//
//  kxisland: the 3D notch character, small, beside the camera in the closed
//  notch. Between two acts it is drawn live (NotchBuddyFigure), so its eyes can
//  follow the pointer; an act is a clip laid over that. Tongue, yo-yo and fish
//  leave the notch, so ContentView puts this view over the notch's shape, not
//  in it. When it does what is up to NotchBuddyDirector. While music plays and
//  while Claude works it moves between two acts as well: it dances to the beat,
//  hits the keys whenever Claude does something, waits and thinks (by reels).
//

import AppKit
import Combine
import SwiftUI

struct NotchBuddyView: NSViewRepresentable {
    /// A little smaller than drawn: the hands fit between the usage gauge and the notch's edge.
    static let size: CGFloat = 0.94
    static let notchHeight: CGFloat = 32

    /// Plays `clips` once each time `id` changes, and right away if there is one at the start.
    struct Act: Equatable {
        var id = UUID()
        let clips: [BuddyAct]
    }

    var act: Act?
    /// Has a life of its own: looks about, and does what the director says.
    var isAlive = true

    func makeNSView(context: Context) -> NotchBuddyStage { NotchBuddyStage(isAlive: isAlive) }
    func updateNSView(_ view: NotchBuddyStage, context: Context) { view.show(act) }
    static func dismantleNSView(_ view: NotchBuddyStage, coordinator: ()) { view.stop() }
}

extension View {
    /// Puts the character in the last place of a closed-notch row of this
    /// height; `inset` is from the row's right edge to the middle of that place.
    func notchBuddy(_ act: NotchBuddyView.Act?, isShown: Bool, isAlive: Bool = true, notchHeight: CGFloat, inset: CGFloat) -> some View {
        let full = notchHeight / NotchBuddyView.notchHeight
        let scale = full * NotchBuddyView.size
        let canvas = NotchBuddyFigure.canvas, feet = NotchBuddyFigure.feet
        return overlay(alignment: .topTrailing) {
            if isShown {
                NotchBuddyView(act: act, isAlive: isAlive)
                    .frame(width: canvas.width * scale, height: canvas.height * scale)
                    .offset(x: (canvas.width - feet.x) * scale - inset, y: feet.y * (full - scale))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.asymmetric(
                        // The notch may still be growing to make room; an act that is waiting may not wait.
                        insertion: .opacity.animation(.easeOut(duration: 0.15).delay(act == nil ? 0.4 : 0)),
                        removal: .opacity.animation(.easeOut(duration: 0.1))
                    ))
            }
        }
    }
}

@MainActor
final class NotchBuddyStage: NSView {
    private let isAlive: Bool
    private let figure = NotchBuddyFigure(BuddySkinStore.shared.worn)
    private var gaze = BuddyGaze()

    private var playback: MascotPlayback?
    /// Carries what it has on over the clip.
    private weak var outfitClock: CALayer?
    /// The new skin, until it stands here: the old one puts away what it has in its hands, and pulls it in.
    private var arriving: BuddySkin?
    /// The clip of the old one while it does, over that of the new one (`playback`), and what it has on.
    private var leaver: MascotPlayback?
    private weak var leaverClock: CALayer?
    var isSwapping: Bool { arriving != nil }
    /// Clips to play after this one.
    private var queue: [BuddyAct] = []
    private(set) var isPerforming = false
    /// Unlock shows play clips too; those must not award medals.
    private var awardsMedals = true
    /// A new skin came in the middle of an act: it flashes after it.
    private var owesFlash = false
    /// Waits for the eyes before the first clip.
    private var curtain: Timer?
    private var shownAct: NotchBuddyView.Act?

    /// What it is doing at its laptop, and which hand is next.
    private var mood = BuddyWork.busy
    private var isLeftNext = true
    /// A reel plays until then (time of Core Animation).
    private var reelEnd: CFTimeInterval = 0
    /// The next thing it does by itself: another round of the groove, fingers drumming.
    private var fidget: Timer?
    private var rounds = 0
    /// Eyes front, just before a clip that waits for a reel to end.
    private var cue: Timer?

    /// Runs only while something moves.
    private var link: CADisplayLink?
    private var wake: Timer?
    private var weather: Timer?
    private var occlusion: NSObjectProtocol?
    private var changes: AnyCancellable?

    init(isAlive: Bool) {
        self.isAlive = isAlive
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.addSublayer(figure.layer)
        pose(as: .standing)
        // The director dresses those in the notch; the one in Settings does it itself.
        guard !isAlive else { return }
        changes = BuddySkinStore.shared.$worn.map { _ in }.merge(with: BuddyOutfitStore.shared.$outfits.map { _ in })
            .dropFirst(2).receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                self.figure.skin = BuddySkinStore.shared.worn
                if !self.isPerforming { self.pose(as: self.figure.pose) }
            }
    }

    /// At once, with the eyes as in the picture.
    private func pose(as pose: BuddyPose) {
        stand(as: pose)
        gaze.reset(now: CACurrentMediaTime())
        withoutActions { figure.show(pose, gaze) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Acts

    /// An act from outside: Claude finished, or the preview in Settings.
    func show(_ act: NotchBuddyView.Act?) {
        guard act != shownAct else { return }
        shownAct = act
        guard let act else { return }
        // At home in this row, it takes off its headphones or shuts its laptop first.
        if isAlive, NotchBuddySettings.stays { return NotchBuddyDirector.shared.celebrate(act.id) }
        if isAlive { NotchBuddyDirector.shared.wait(for: act.clips) }
        perform(act.clips)
    }

    /// Plays the clips one after the other, instead of whatever is playing.
    /// `awardsMedals` is false for a later unlock show, which must not earn again.
    func perform(_ acts: [BuddyAct], awardsMedals: Bool = true) {
        guard let first = acts.first, !MascotMotion.isReduced else { return }
        if isSwapping { arrive() }
        self.awardsMedals = awardsMedals
        begin(acts, from: first.start)
    }

    private func begin(_ acts: [BuddyAct], from pose: BuddyPose) {
        curtain?.invalidate()
        cue?.invalidate()
        playback?.stop()
        playback = nil
        queue = acts
        let wasPerforming = isPerforming
        isPerforming = true
        weather?.invalidate()
        fidget?.invalidate()
        // Hands back on the keys first.
        if !wasPerforming, figure.pose.isAtLaptop, pose == figure.pose { turn(to: .busy) }
        withoutActions { figure.clearAir() }
        if figure.pose != pose || wasPerforming { change(to: pose) } else { hush() }
        guard isAlive, isSeen, !wasPerforming, !figure.eyes.isEmpty else { return load() }
        let now = CACurrentMediaTime(), start = max(now + BuddyGaze.settleTime, reelEnd)
        if !queue.isEmpty, start > now + BuddyGaze.settleTime + 0.25 {
            // The clip goes on where the reel ends; there is time to load it before.
            load(for: start)
            cue = timer(after: start - now - BuddyGaze.settleTime) { $0.settle() }
        } else {
            // Eyes front first: loading a clip holds up the main thread for a moment.
            settle()
            curtain = timer(after: start - now) { $0.load() }
        }
    }

    private func settle() {
        gaze.settle()
        run()
    }

    /// It begins at `start`, or as soon as it is loaded.
    private func load(for start: CFTimeInterval = 0) {
        guard !queue.isEmpty else { return arriving.map(pull) ?? finish() }
        if start == 0 { link?.isPaused = true }
        let act = queue.removeFirst(), rate = NotchBuddyDirector.shared.rate(of: act), length = BuddySkinStore.shared.repertoire(of: figure.skin).length(of: act)
        // The wait counts, too: it gives up on a clip some time after it was made, not after it began.
        playback = MascotPlayback(figure.skin.url(act.rawValue, "mov"), length: length / rate + max(0, start - CACurrentMediaTime()), loops: false, onReady: { [weak self] in
            guard let self else { return }
            let wait = start - CACurrentMediaTime()
            if wait > 0.01 { self.curtain = self.timer(after: wait) { $0.begin(rate: rate) } } else { self.begin(rate: rate) }
        }, onEnd: { [weak self] in
            guard let self else { return }
            self.end(act, playedThrough: self.playback?.playedToEnd == true)
        })
        guard let playback else { return end(act, playedThrough: false) }
        withoutActions {
            playback.layer.frame = bounds
            playback.layer.opacity = 0
            layer?.addSublayer(playback.layer)
            outfitClock = dress(playback, as: figure.skin, for: act.rawValue)
        }
    }

    /// What the skin has on, over its clip.
    private func dress(_ playback: MascotPlayback, as skin: BuddySkin, for clip: String) -> CALayer? {
        let pieces = BuddyPieceFigure.worn(by: skin).compactMap(BuddyPieceFigure.init)
        guard !pieces.isEmpty else { return nil }
        let clock = playback.makeClock()
        clock.bounds = CGRect(origin: .zero, size: NotchBuddyFigure.canvas)
        pieces.forEach { $0.play(clip, on: clock) }
        playback.layer.addSublayer(clock)
        fit(clock)
        return clock
    }

    /// The first frame is there: the clip takes the figure's place.
    private func begin(rate: Double) {
        guard let playback else { return }
        link?.isPaused = true
        withoutActions {
            playback.layer.opacity = 1
            figure.layer.isHidden = true
        }
        playback.play(rate: Float(rate))
    }

    private func end(_ act: BuddyAct, playedThrough: Bool) {
        stand(as: act.end)
        gaze.reset(now: CACurrentMediaTime())
        withoutActions {
            figure.show(act.end, gaze)
            figure.layer.isHidden = false
            playback?.stop()
        }
        playback = nil
        // Preview stages are not alive: Settings must not award medals.
        if BuddyMedalRules.shouldAward(playedThrough: playedThrough, live: isAlive, seen: isSeen, awardsMedals: awardsMedals) {
            NotchBuddyDirector.shared.finished(act, on: self)
        }
        load()
    }

    /// First-version unlock: a short flash. Later this becomes a clap, then bigger shows.
    func flashMedal() {
        guard isAlive, isSeen, let layer else { return }
        // Only the character lights up. Over everything: the next clip may start meanwhile.
        let flash = figure.silhouette()
        flash.opacity = 0
        flash.zPosition = 1 // the next clip's layer is added after this one
        withoutActions { layer.addSublayer(flash) }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.6
        fade.toValue = 0
        fade.duration = 0.45
        flash.add(fade, forKey: "medal")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { flash.removeFromSuperlayer() }
    }

    /// For a new skin. During a clip the figure is hidden, and its shape is not that of the clip.
    func flashSkin() {
        if isPerforming { owesFlash = true } else { flashMedal() }
    }

    private func finish() {
        isPerforming = false
        guard isAlive else { return }
        figure.pose == NotchBuddyDirector.shared.pose ? live() : rest()
        if owesFlash {
            owesFlash = false
            flashMedal()
        }
    }

    /// How it is while it performs nothing; asked every second.
    func rest() {
        guard !isPerforming else { return }
        let director = NotchBuddyDirector.shared
        if figure.pose != director.pose {
            change(to: director.pose)
            live()
        } else if figure.pose == .standing, fidget?.isValid != true {
            breathe()
        } else if figure.pose == .listening, fidget?.isValid != true {
            dance()
        } else if figure.pose.isAtLaptop {
            turn(to: director.work)
            if figure.pose == .jamming, fidget?.isValid != true { nod() }
        }
    }

    /// No reel plays any more, and the eyes rest as in the picture of the pose.
    private func stand(as pose: BuddyPose) {
        fidget?.invalidate()
        reelEnd = 0
        mood = .busy
        let isSpecial = pose.hasHeadphones || pose.isAtLaptop
        face(pose == .listening ? "tune" : pose == .jamming ? "jam" : isSpecial ? "work" : pose.rawValue, isFocused: isSpecial)
        // Standing still, nothing would turn the eyes there.
        if MascotMotion.isReduced { gaze.reset(now: CACurrentMediaTime()) }
    }

    private func change(to pose: BuddyPose) {
        stand(as: pose)
        let fade = CATransition()
        fade.duration = 0.15
        withoutActions {
            figure.clearAir()
            figure.show(pose, gaze)
            figure.layer.isHidden = false
            if isSeen { figure.layer.add(fade, forKey: "change") }
        }
    }

    func stop() {
        NotchBuddyDirector.shared.leave(self)
        quieten()
        drop()
    }

    // MARK: Another skin

    /// The old skin puts away what it has in its hands, pulls the new one in, and is flung off; the new one takes out what it needs.
    func swap(to skin: BuddySkin) {
        // Its turn comes when the one that is being pulled in stands here.
        if leaver != nil { return }
        guard skin != figure.skin else { return dress() }
        guard isAlive, isSeen, !MascotMotion.isReduced else { return dress() }
        let isLeaving = isSwapping
        arriving = skin
        if !isLeaving { begin(figure.pose.leave, from: figure.pose) }
    }

    /// Both clips at once.
    private func pull(_ skin: BuddySkin) {
        link?.isPaused = true
        var waiting = 2
        let ready = { [weak self] in
            waiting -= 1
            guard waiting == 0, let self else { return }
            let start = CACurrentMediaTime() + 0.05
            self.withoutActions {
                self.playback?.layer.opacity = 1
                self.leaver?.layer.opacity = 1
                self.figure.layer.isHidden = true
            }
            self.playback?.play(at: start)
            self.leaver?.play(at: start)
        }
        let old = figure.skin
        leaver = MascotPlayback(old.url(BuddySwap.out.rawValue, "mov"), length: BuddySwap.out.length, loops: false, onReady: ready, onEnd: { [weak self] in self?.leaver?.layer.isHidden = true })
        playback = MascotPlayback(skin.url(BuddySwap.in.rawValue, "mov"), length: BuddySwap.in.length, loops: false, onReady: ready, onEnd: { [weak self] in self?.arrived() })
        guard let leaver, let playback else { return arrived() }
        withoutActions {
            let mist = CAGradientLayer(), steps = (0...8).map { Double($0) / 8 }, width = NotchBuddyFigure.canvas.width
            mist.colors = steps.map { CGColor(gray: 0, alpha: 1 - $0 * $0 * (3 - 2 * $0)) }
            mist.startPoint = CGPoint(x: BuddySwap.mist.lowerBound / width, y: 0.5)
            mist.endPoint = CGPoint(x: BuddySwap.mist.upperBound / width, y: 0.5)
            mist.frame = bounds
            playback.layer.mask = mist
            for clip in [playback, leaver] {
                clip.layer.frame = bounds
                clip.layer.opacity = 0
                layer?.addSublayer(clip.layer)
            }
            leaverClock = dress(leaver, as: old, for: BuddySwap.out.rawValue)
            outfitClock = dress(playback, as: skin, for: BuddySwap.in.rawValue)
        }
    }

    /// The new one stands here. It goes on with what the old one was doing, or makes room at once if yet another was chosen meanwhile.
    private func arrived() {
        arrive()
        let worn = BuddySkinStore.shared.worn
        if worn != figure.skin { arriving = worn } else { queue = NotchBuddyDirector.shared.pose.enter }
        load()
    }

    /// From one picture to the other.
    private func arrive() {
        if let arriving { figure.skin = arriving }
        arriving = nil
        stand(as: .standing)
        gaze.reset(now: CACurrentMediaTime())
        withoutActions {
            figure.show(.standing, gaze)
            figure.layer.isHidden = false
            playback?.stop()
            leaver?.stop()
        }
        playback = nil
        leaver = nil
        if figure.skin == BuddySkinStore.shared.worn { NotchBuddyFigure.forget(allBut: figure.skin) }
    }

    /// Without a show, or it has something else on: whatever it was doing ends here.
    func dress() {
        drop()
        figure.skin = BuddySkinStore.shared.worn
        // They may have been held front for a clip that never ended.
        gaze.reset(now: CACurrentMediaTime())
        change(to: NotchBuddyDirector.shared.pose)
        NotchBuddyFigure.forget(allBut: figure.skin)
        live()
    }

    private func drop() {
        curtain?.invalidate()
        cue?.invalidate()
        playback?.stop()
        playback = nil
        leaver?.stop()
        leaver = nil
        arriving = nil
        queue = []
        isPerforming = false
        owesFlash = false
    }

    // MARK: Music and work

    private var isActive: Bool { isAlive && !isPerforming && isSeen && !MascotMotion.isReduced }

    private func face(_ picture: String, isFocused: Bool = true) {
        let look = NotchBuddyReels.of(figure.skin).look(picture)
        gaze.face(look?.ways ?? BuddyGaze.rest, hang: look?.lid ?? 0, isFocused: isFocused)
    }

    /// Stands, and breathes: round after round, for a skin that has pictures of that.
    private func breathe() {
        guard isActive, figure.pose == .standing, NotchBuddyDirector.shared.isWatched, !NotchBuddyReels.of(figure.skin).frames(of: .stand).isEmpty else { return }
        let start = max(CACurrentMediaTime(), reelEnd)
        withoutActions { figure.run(.stand, at: start, for: BuddyReel.breath) }
        reelEnd = start + BuddyReel.breath
        fidget = timer(after: reelEnd - CACurrentMediaTime() - 0.12) { $0.breathe() }
    }

    /// Out of a breath, back to where the clips begin, while the eyes turn front.
    private func hush() {
        let left = reelEnd - CACurrentMediaTime()
        guard figure.pose == .standing, left > 0 else { return }
        withoutActions { figure.rewind(.stand, from: 1 - left / BuddyReel.breath, for: BuddyGaze.settleTime) }
        reelEnd = 0
    }

    /// Round after round of the groove, each up to a beat of the music. Core Animation plays them; only the next one is planned here.
    private func dance() {
        guard isActive, figure.pose == .listening, NotchBuddyDirector.shared.isMusicPlaying else { return }
        rounds += 1
        runOnBeat(rounds % 9 == 0 ? .sway : .groove)
        if rounds % 2 == 0 { figure.note() }
        fidget = timer(after: reelEnd - CACurrentMediaTime() - 0.12) { $0.dance() }
    }

    /// The same at the laptop in headphones: a nod for every beat, and now and then its fingers, or a note.
    private func nod() {
        guard isActive, figure.pose == .jamming, NotchBuddyDirector.shared.isMusicPlaying else { return }
        rounds += 1
        switch mood {
        case .busy: runOnBeat(rounds % 2 == 0 ? .nodLeft : .nodRight)
        case .waiting: runOnBeat(rounds % 6 == 0 ? .jamDrum : .waitNod)
        case .thinking: runOnBeat(rounds % 8 == 0 ? .jamPonder : .thinkNod)
        }
        // While it thinks, the gears are on the right.
        if rounds % 8 == 4 { figure.note(isLeft: mood == .thinking) }
        fidget = timer(after: reelEnd - CACurrentMediaTime() - 0.12) { $0.nod() }
    }

    /// One reel that ends on a beat.
    private func runOnBeat(_ reel: BuddyReel) {
        let start = max(CACurrentMediaTime(), reelEnd)
        var length = reel.beats * BuddyBeat.usual
        if let pulse = NotchBuddyDirector.shared.pulse {
            // Bit by bit: no round gets more than a sixth longer or shorter for it.
            let fair = reel.beats * pulse.period
            length = min(max(pulse.nearest(to: start + fair) - start, fair * 5 / 6), fair * 7 / 6)
        }
        withoutActions { figure.run(reel, at: start, for: length) }
        reelEnd = start + length
    }

    /// Claude did something: a hit on the keys, left and right in turn.
    func tap() {
        guard isActive, figure.pose.isAtLaptop else { return }
        let isJamming = figure.pose == .jamming, limit = !isJamming ? 0.45 : mood == .busy ? 0.75 : 1.15
        turn(to: .busy)
        let now = CACurrentMediaTime(), start = max(now, reelEnd), length = 1.0 / 3
        // It does not fall behind: of many at once it leaves some out. In headphones a nod is finished first (and the next may be planned already).
        guard start < now + limit else { return }
        let reel: BuddyReel = isJamming ? (isLeftNext ? .jamTapLeft : .jamTapRight) : isLeftNext ? .tapLeft : .tapRight
        withoutActions { figure.run(reel, at: start, for: length) }
        isLeftNext.toggle()
        reelEnd = start + length
        figure.code(after: start - now + length / 2)
        if isJamming { fidget?.invalidate(); fidget = timer(after: reelEnd - now - 0.12) { $0.nod() } }
    }

    /// From one mood to another, by way of the keys.
    private func turn(to mood: BuddyWork) {
        guard mood != self.mood, isAlive, isSeen, !MascotMotion.isReduced else { return }
        fidget?.invalidate()
        withoutActions { figure.clearAir() }
        if let reel = way(to: self.mood) { move(reel, backwards: true) }
        if let reel = way(to: mood) { move(reel) }
        self.mood = mood
        face(mood == .waiting ? "wait" : mood == .thinking ? "think" : figure.pose == .jamming ? "jam" : "work")
        run()
        if mood == .thinking { figure.gears() }
        if figure.pose == .jamming { return fidget = timer(after: reelEnd - CACurrentMediaTime() - 0.12) { $0.nod() } }
        guard mood != .busy else { return }
        fidget = timer(after: reelEnd - CACurrentMediaTime() + .random(in: 0.6...2)) { $0.fuss() }
    }

    private func way(to mood: BuddyWork) -> BuddyReel? {
        let isJamming = figure.pose == .jamming
        return switch mood {
        case .busy: nil
        case .waiting: isJamming ? .jamWaitIn : .waitIn
        case .thinking: isJamming ? .jamThinkIn : .thinkIn
        }
    }

    /// Fingers drum on the lid; a finger taps its lip.
    private func fuss() {
        guard isActive, figure.pose == .working, mood != .busy else { return }
        move(mood == .waiting ? .drum : .ponder)
        fidget = timer(after: reelEnd - CACurrentMediaTime() + .random(in: mood == .waiting ? 1.2...4 : 2.5...6)) { $0.fuss() }
    }

    private func move(_ reel: BuddyReel, backwards: Bool = false) {
        let start = max(CACurrentMediaTime(), reelEnd), length = Double(NotchBuddyReels.of(figure.skin).frames(of: reel).count) / 30
        withoutActions { figure.run(reel, backwards: backwards, at: start, for: length) }
        reelEnd = start + length
    }

    // MARK: Between acts

    var isSeen: Bool { window?.occlusionState.contains(.visible) == true }

    /// Looks about, blinks, breathes; nothing runs while it cannot be seen.
    private func live() {
        guard isAlive, !isPerforming, isSeen, !MascotMotion.isReduced else { return }
        gaze.isSleepy = NotchBuddyDirector.shared.isNight
        if !figure.eyes.isEmpty { run() }
        weather?.invalidate()
        air()
        rest()
    }

    private func quieten() {
        link?.invalidate()
        link = nil
        wake?.invalidate()
        weather?.invalidate()
        fidget?.invalidate()
        figure.clearAir()
        // Unseen, it is back at the keys without a show.
        if mood != .busy { change(to: figure.pose) }
    }

    private func run() {
        guard isSeen, !MascotMotion.isReduced else { return }
        wake?.invalidate()
        if link == nil {
            link = displayLink(target: self, selector: #selector(tick(_:)))
            link?.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            link?.add(to: .main, forMode: .common)
        }
        link?.isPaused = false
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime(), isMoving = gaze.advance(to: now)
        withoutActions { figure.draw(gaze) }
        guard !isMoving else { return }
        link.isPaused = true
        guard !gaze.isSettling else { return }
        wake = timer(after: gaze.wakes - now) { $0.run() }
    }

    /// The pointer is at this point of the screen.
    func pointerMoved(to point: NSPoint) {
        guard isAlive, !isPerforming, !figure.eyes.isEmpty, bounds.width > 0, let window, !MascotMotion.isReduced else { return }
        let place = convert(window.convertPoint(fromScreen: point), from: nil), points = NotchBuddyFigure.canvas.width / bounds.width
        look(at: CGPoint(x: place.x * points, y: (bounds.height - place.y) * points))
    }

    /// Close by, but not on it: there the notch opens.
    func isNear(_ point: NSPoint) -> Bool {
        guard let window else { return false }
        let place = convert(window.convertPoint(fromScreen: point), from: nil)
        return (45...110).contains(hypot(place.x - bounds.width * 0.35, bounds.height * 0.85 - place.y))
    }

    /// A point of the canvas.
    func look(at point: CGPoint) {
        let ways = BuddyGaze.ways(figure.eyes.map { (right: point.x - $0.x, up: $0.y - point.y) })
        guard ways.count == 2 else { return }
        gaze.look(ways, isNear: hypot(point.x - figure.eyes[0].x, point.y - figure.eyes[0].y) < 90, now: CACurrentMediaTime())
        run()
    }

    /// Rain and snow come in showers, as long as they fall outside; asleep, it snores.
    private func air() {
        let pause: Double
        switch figure.pose {
        case .standing, .listening, .working, .jamming: return
        case .asleep:
            figure.snore()
            pause = 3.6
        case .umbrella, .woolly:
            let seconds = 9.0
            if NotchBuddyDirector.shared.isFalling {
                figure.pose == .umbrella ? figure.rain(for: seconds) : figure.snow(for: seconds)
            }
            pause = seconds + .random(in: 4...10)
        }
        weather = timer(after: pause) { $0.air() }
    }

    private func timer(after seconds: TimeInterval, _ action: @escaping @MainActor @Sendable (NotchBuddyStage) -> Void) -> Timer {
        let timer = Timer(timeInterval: max(0.001, seconds), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
        timer.tolerance = min(0.1, max(0, seconds) * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    // MARK: View

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard isAlive else { return }
        if let occlusion { NotificationCenter.default.removeObserver(occlusion) }
        occlusion = nil
        quieten()
        guard let window else { return NotchBuddyDirector.shared.leave(self) }
        gaze.reset(now: CACurrentMediaTime())
        NotchBuddyDirector.shared.enter(self)
        // It was away while another skin was chosen.
        if figure.skin != BuddySkinStore.shared.worn { dress() }
        occlusion = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isSeen ? self.live() : self.quieten()
            }
        }
        live()
    }

    override func layout() {
        super.layout()
        withoutActions {
            fit(figure.layer)
            for clip in [playback, leaver].compactMap({ $0?.layer }) {
                clip.frame = bounds
                clip.mask?.frame = bounds
            }
            [outfitClock, leaverClock].compactMap { $0 }.forEach(fit)
        }
    }

    /// A layer the size of the canvas, over the whole view.
    private func fit(_ layer: CALayer) {
        layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        let scale = bounds.width / NotchBuddyFigure.canvas.width
        layer.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
    }

    private func withoutActions(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// What the Appearance page asks the preview at the top of Settings to play.
@MainActor
final class NotchBuddyPreview: ObservableObject {
    static let shared = NotchBuddyPreview()
    @Published private(set) var act: NotchBuddyView.Act?
    /// The last one played.
    @Published private(set) var shown: BuddyAct?
    private var end: Task<Void, Never>?

    /// Every act of the skin that is worn, by what it is for.
    static var kinds: [(titleKey: String, acts: [BuddyAct])] {
        let repertoire = BuddySkinStore.shared.repertoire
        return allKinds.map { ($0.titleKey, $0.acts.filter(repertoire.has)) }.filter { !$0.acts.isEmpty }
    }

    private static let allKinds: [(titleKey: String, acts: [BuddyAct])] = [
        ("Any time", [.goldfish, .highNote, .pant, .lick, .dangle, .gum, .fly, .yoyo, .yawn, .sneeze, .peek, .dance, .lift, .bungee, .fish, .toss, .oops, .drink, .teapot, .beam]),
        ("Weather", [.rainDrink, .rainBolt, .snowCatch, .snowHeap, .cold, .wind, .heat, .shades]),
        ("Time of day", [.coffee, .burger, .sleepDream, .fireworks, .santa]),
        ("Your Mac", [.cheer, .wave, .dizzy, .lowBattery, .plug, .music, .flag, .alarm]),
        ("While music plays", [.tuneGuitar, .tuneDJ, .tuneSing, .tuneRecord]),
        ("While Claude works", [.workSpark, .workCoffee, .workDoze, .workScratch, .workIdea, .workSweat, .workSmoke]),
    ]

    /// When people would see it.
    var captionKey: String {
        guard let shown, !Self.allKinds[0].acts.contains(shown) else { return "stage.caption.buddy" }
        return shown == .cheer ? "stage.caption.finished" : "buddy.when.\(shown.rawValue)"
    }

    func playNext() {
        let acts = Self.kinds.flatMap(\.acts), last = shown.flatMap(acts.firstIndex) ?? -1
        play(acts[(last + 1) % acts.count])
    }

    /// Acts under the umbrella, in the snow or asleep are shown with how it gets there and back.
    func play(_ act: BuddyAct) {
        let repertoire = BuddySkinStore.shared.repertoire
        guard repertoire.has(act) else { return playNext() }
        shown = act
        let clips = act.start.enter + [act] + act.start.leave
        self.act = .init(clips: clips)
        end?.cancel()
        end = Task { [weak self] in
            try? await Task.sleep(for: .seconds(clips.reduce(1) { $0 + repertoire.length(of: $1) + 0.2 }))
            if !Task.isCancelled { self?.act = nil }
        }
    }
}
