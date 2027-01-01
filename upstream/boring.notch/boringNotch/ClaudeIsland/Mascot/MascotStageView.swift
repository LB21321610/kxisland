//
//  MascotStageView.swift
//  boringNotch
//
//  kxisland: plays the 3D notch character's clips (HEVC with alpha, rendered in
//  Blender, sources in assets/mascot) in the first-launch window. One layer per
//  clip: the next one is loaded underneath and swapped in once it has a frame,
//  so there is no gap. Every one-shot starts and ends on the idle pose.
//

import AppKit
import AVFoundation

enum MascotClip: String {
    case idle = "mascot_idle"
    case blast = "mascot_blast"
    case party = "mascot_party"
    case run = "mascot_run"
    /// The lick, with the camera pushed in so the tongue wipes the whole window.
    case lickPage = "mascot_lick_page"
    case notchIntro = "mascot_notch_intro"

    var url: URL? { Bundle.main.url(forResource: rawValue, withExtension: "mov") }

    /// Seconds; only used to give up on a clip that never ends.
    var length: TimeInterval {
        switch self {
        case .idle: 2
        case .blast: 3.47
        case .party: 2.74
        case .run: 0.67
        case .lickPage: 2.2
        case .notchIntro: 4.07
        }
    }
}

enum MascotMotion {
    /// The character stands still and the window just appears.
    @MainActor static var isReduced: Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "kxisland.debugReduceMotion") { return true }
        #endif
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}

/// How far a spring that starts at 0 and settles at 1 has come (the previews
/// the motion was approved from used the same curve).
func mascotSpring(_ time: TimeInterval, hertz: Double, damping: Double) -> Double {
    guard time > 0 else { return 0 }
    let w = 2 * Double.pi * hertz, wd = w * (1 - damping * damping).squareRoot()
    return 1 - exp(-damping * w * time) * (cos(wd * time) + damping * w / wd * sin(wd * time))
}

/// One clip being played: its player, its layer, and an end that fires once.
@MainActor
final class MascotPlayback {
    let layer: AVPlayerLayer
    private let player: AVQueuePlayer
    private var looper: AVPlayerLooper?
    private var readyObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var clock: CALayer?
    private var rateObserver: NSObjectProtocol?
    private var giveUp: Task<Void, Never>?
    private var onReady: (() -> Void)?
    private var onEnd: (() -> Void)?
    /// True only after `AVPlayerItemDidPlayToEndTime`. A give-up timeout leaves this false.
    private(set) var playedToEnd = false

    var time: TimeInterval {
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? seconds : 0
    }

    convenience init?(_ clip: MascotClip, loops: Bool,
                      onReady: @escaping () -> Void, onEnd: (() -> Void)? = nil) {
        self.init(clip.url, length: clip.length, loops: loops, onReady: onReady, onEnd: onEnd)
    }

    /// `onEnd` always comes, also when the clip cannot be played.
    init?(_ url: URL?, length: TimeInterval, loops: Bool,
          onReady: @escaping () -> Void, onEnd: (() -> Void)? = nil) {
        guard let url else { return nil }
        let item = AVPlayerItem(url: url)
        player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        layer = AVPlayerLayer(player: player)
        layer.pixelBufferAttributes = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        layer.videoGravity = .resize
        self.onReady = onReady
        self.onEnd = onEnd
        if loops {
            looper = AVPlayerLooper(player: player, templateItem: item)
        } else {
            player.actionAtItemEnd = .pause
            player.insert(item, after: nil)
            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.playedToEnd = true
                    self?.ended()
                }
            }
            giveUp = Task { [weak self] in
                try? await Task.sleep(for: .seconds(length + 3))
                if !Task.isCancelled { self?.ended() }
            }
        }
        readyObservation = layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            guard layer.isReadyForDisplay else { return }
            Task { @MainActor [weak self] in self?.ready() }
        }
    }

    /// A layer whose animations run on the time of a clip that does not loop. (An AVSynchronizedLayer stays on the time of the screen here.)
    func makeClock() -> CALayer {
        let clock = CALayer()
        clock.speed = 0
        self.clock = clock
        return clock
    }

    /// From now on the clock follows the clip: when it starts, at its rate, and when it stops.
    private func startClock() {
        guard let clock, rateObserver == nil, let timebase = player.currentItem?.timebase else { return }
        func set() {
            let now = CACurrentMediaTime()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            clock.speed = Float(CMTimebaseGetRate(timebase))
            clock.beginTime = now
            clock.timeOffset = CMSyncConvertTime(CMTime(seconds: now, preferredTimescale: 1_000_000_000), from: CMClockGetHostTimeClock(), to: timebase).seconds
            CATransaction.commit()
        }
        rateObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name(kCMTimebaseNotification_EffectiveRateChanged as String), object: timebase, queue: .main
        ) { _ in MainActor.assumeIsolated(set) }
        set()
    }

    /// `rate`: 2 is twice as fast.
    func play(rate: Float = 1) { rate == 1 ? player.play() : player.playImmediately(atRate: rate) }
    /// Begins at this moment (time of Core Animation), together with others.
    func play(at start: CFTimeInterval) {
        player.automaticallyWaitsToMinimizeStalling = false
        player.setRate(1, time: .invalid, atHostTime: CMTime(seconds: start, preferredTimescale: 1_000_000_000))
    }
    func pause() { player.pause() }

    func stop() {
        giveUp?.cancel()
        readyObservation = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        if let rateObserver { NotificationCenter.default.removeObserver(rateObserver) }
        rateObserver = nil
        onReady = nil
        onEnd = nil
        looper?.disableLooping()
        player.pause()
        player.removeAllItems()
        layer.removeFromSuperlayer()
    }

    private func ready() {
        startClock()
        let action = onReady
        onReady = nil
        action?()
    }

    private func ended() {
        giveUp?.cancel()
        let action = onEnd
        onEnd = nil
        action?()
    }
}

/// The character in the first-launch window. Fills the window and lets clicks
/// through everywhere but on the character.
@MainActor
final class MascotStageView: NSView {
    enum Place {
        case large
        case small

        /// Where the feet stand, in points from the window's top left corner.
        var feet: CGPoint {
            switch self {
            case .large: CGPoint(x: 200, y: 330)
            case .small: CGPoint(x: 200, y: 124)
            }
        }

        var scale: CGFloat { self == .large ? 1 : 0.38 }
    }

    /// The clips are square; the feet are this far down.
    static let side: CGFloat = 584
    static let feetLine: CGFloat = 0.752

    var onClick: (() -> Void)?
    /// A one-shot is playing.
    private(set) var isBusy = false
    private(set) var place: Place = .large

    private let holder = CALayer()
    private let floorShadow = CAGradientLayer()
    private var current: MascotPlayback?
    private var next: MascotPlayback?
    private var isOut = false
    private var occlusionObserver: NSObjectProtocol?

    private var reduceMotion: Bool { MascotMotion.isReduced }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let root = CALayer()
        root.masksToBounds = true
        layer = root
        wantsLayer = true

        holder.bounds = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
        holder.anchorPoint = CGPoint(x: 0.5, y: 1 - Self.feetLine)
        holder.isHidden = true
        root.addSublayer(holder)

        floorShadow.type = .radial
        floorShadow.colors = [CGColor(red: 0.02, green: 0.14, blue: 0.36, alpha: 0.5), CGColor(red: 0.02, green: 0.14, blue: 0.36, alpha: 0)]
        floorShadow.startPoint = CGPoint(x: 0.5, y: 0.5)
        floorShadow.endPoint = CGPoint(x: 1, y: 1)
        floorShadow.frame = CGRect(x: Self.side / 2 - 115, y: Self.side * (1 - Self.feetLine) - 15, width: 230, height: 28)
        holder.addSublayer(floorShadow)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Clips

    /// Comes out of the floor with a bounce.
    func popOut(at place: Place) {
        guard !isOut else { return }
        isOut = true
        self.place = place
        applyPlace(animated: false)
        idle { [weak self] in
            guard let self, !reduceMotion else { return }
            let pop = CAKeyframeAnimation(keyPath: "transform")
            let base = place.scale
            pop.values = (0...72).map { frame -> CATransform3D in
                let up = mascotSpring(Double(frame) / 60, hertz: 2.6, damping: 0.42)
                let wide = up > 1 ? 2 - up : 0.6 + 0.4 * up
                return CATransform3DMakeScale(base * wide, base * max(0.01, up), 1)
            }
            pop.calculationMode = .linear
            pop.duration = 1.2
            holder.add(pop, forKey: "pop")
        }
    }

    func perform(_ clip: MascotClip, then: (() -> Void)? = nil) {
        guard isOut, !isBusy, !reduceMotion else { then?(); return }
        isBusy = true
        show(clip, loops: false, onEnd: { [weak self] in
            self?.isBusy = false
            self?.idle()
            then?()
        })
    }

    /// Licks the window from bottom to top. False: nothing will be played.
    func lickPage(onEnd: @escaping () -> Void) -> Bool {
        guard isOut, !reduceMotion, MascotClip.lickPage.url != nil else { return false }
        move(to: .large)
        isBusy = true
        fadeShadow(to: 0)
        show(.lickPage, loops: false, onEnd: { [weak self] in
            self?.isBusy = false
            self?.idle()
            onEnd()
        })
        return true
    }

    /// Seconds into the lick, nil until its first frame is on screen.
    var lickTime: TimeInterval? { isLicking ? current?.time : nil }
    private var isLicking = false

    func move(to place: Place) {
        guard place != self.place else { return }
        self.place = place
        applyPlace(animated: !reduceMotion)
    }

    func showShadow() { fadeShadow(to: 1) }

    /// The character has left the window.
    func leave() {
        withoutActions { holder.isHidden = true }
        stop()
    }

    func stop() {
        current?.stop()
        next?.stop()
        current = nil
        next = nil
    }

    private func idle(onShown: (() -> Void)? = nil) {
        show(.idle, loops: true, onShown: onShown)
    }

    private func show(_ clip: MascotClip, loops: Bool, onShown: (() -> Void)? = nil, onEnd: (() -> Void)? = nil) {
        next?.stop()
        next = nil
        let playback = MascotPlayback(clip, loops: loops, onReady: { [weak self] in
            self?.swapIn(clip)
            onShown?()
        }, onEnd: onEnd)
        guard let playback else { onEnd?(); return }
        next = playback
        withoutActions {
            // The lick is framed on the window, the others on the square stage.
            playback.layer.frame = clip == .lickPage
                ? CGRect(x: Self.side / 2 - 200, y: Self.side - (Self.side * Self.feetLine - Place.large.feet.y) - 600, width: 400, height: 600)
                : holder.bounds
            playback.layer.opacity = 0
            holder.addSublayer(playback.layer)
        }
    }

    private func swapIn(_ clip: MascotClip) {
        guard let playback = next else { return }
        next = nil
        // The old clip stays behind for a moment: the new layer fades in on its own.
        let old = current
        old?.pause()
        withoutActions {
            playback.layer.opacity = 1
            // Whichever clip is first: a click can replace the first idle while it still loads.
            holder.isHidden = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { old?.stop() }
        current = playback
        isLicking = clip == .lickPage
        // With Reduce Motion the character stands still.
        if !reduceMotion, isVisibleOnScreen { playback.play() }
    }

    // MARK: Layers

    private func applyPlace(animated: Bool) {
        let position = CGPoint(x: place.feet.x, y: bounds.height - place.feet.y)
        let transform = CATransform3DMakeScale(place.scale, place.scale, 1)
        if animated {
            for (key, from, to) in [
                ("position", NSValue(point: holder.presentation()?.position ?? holder.position), NSValue(point: position)),
                ("transform", NSValue(caTransform3D: holder.presentation()?.transform ?? holder.transform), NSValue(caTransform3D: transform)),
            ] {
                let spring = CASpringAnimation(keyPath: key)
                spring.fromValue = from
                spring.toValue = to
                spring.stiffness = 210
                spring.damping = 21
                spring.duration = spring.settlingDuration
                holder.add(spring, forKey: key)
            }
        }
        withoutActions {
            holder.position = position
            holder.transform = transform
        }
    }

    private func fadeShadow(to opacity: Float) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        floorShadow.opacity = opacity
        CATransaction.commit()
    }

    private func withoutActions(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        withoutActions { holder.position = CGPoint(x: place.feet.x, y: bounds.height - place.feet.y) }
    }

    // MARK: Window and mouse

    private var isVisibleOnScreen: Bool { window?.occlusionState.contains(.visible) ?? false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        occlusionObserver = nil
        guard let window else { return }
        // No decoding while the window is covered.
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.reduceMotion else { return }
                if self.isVisibleOnScreen { self.current?.play() } else if !self.isBusy { self.current?.pause() }
            }
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isOut, !holder.isHidden, onClick != nil else { return nil }
        let local = convert(point, from: superview)
        let size = CGSize(width: 190 * place.scale, height: 260 * place.scale)
        let body = CGRect(x: place.feet.x - size.width / 2, y: bounds.height - place.feet.y, width: size.width, height: size.height)
        return body.contains(local) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }

    override func isAccessibilityElement() -> Bool { false }
}
