//
//  NotchIntroOverlay.swift
//  boringNotch
//
//  kxisland: the first-launch opening. The notch opens its eyes, drops its
//  tongue and pulls the welcome window out. Drawn in a clear, click-through
//  panel over the notch, because the notch window clips everything to the
//  notch's shape. Gone as soon as it is over. A click skips it.
//

import AppKit
import SwiftUI

@MainActor
final class NotchIntroOverlay {
    /// The clip is drawn for a notch this wide, in points; other notches scale it.
    private static let notchWidth: CGFloat = 179
    private static let clipSize = CGSize(width: 360, height: 640)
    /// The window sticks to the tongue between these times (seconds into the clip).
    private static let attach = 2.58, release = 3.21
    /// How far below the top of the screen the tongue leaves the window.
    private static let restY: CGFloat = 435
    /// Tip of the tongue while it holds the window: x from the notch's middle,
    /// y from the top of the screen, one per frame at 60 fps. Written by the
    /// Blender render (assets/mascot/anim/notch_intro.json).
    private static let tipStart = 153
    private static let tip: [(x: CGFloat, y: CGFloat)] = [
        (17.0, 132.6), (17.2, 133.1), (13.9, 139.7), (4.9, 167.9), (0.1, 210.9), (0.6, 265.3), (2.5, 322.8),
        (3.7, 373.3), (4.1, 412.4), (4.3, 439.8), (4.5, 454.9), (4.8, 457.9), (5.0, 454.2), (5.0, 449.0),
        (5.0, 444.0), (4.9, 439.1), (4.7, 434.2), (4.4, 429.9), (4.0, 427.0), (3.6, 426.0), (3.1, 426.6),
        (2.5, 428.0), (1.9, 429.8), (1.3, 431.5), (0.7, 433.2), (0.1, 434.6), (-0.5, 435.4), (-1.0, 435.6),
        (-1.5, 435.5), (-1.9, 435.3), (-2.3, 435.2), (-2.6, 435.2), (-2.9, 435.0), (-3.0, 434.1), (-3.1, 432.5),
        (-3.0, 430.7), (-2.9, 429.2), (-2.7, 428.4), (-2.4, 427.9), (-2.0, 426.1), (-1.9, 423.1), (2.5, 416.1),
    ]

    private let panel: NSPanel
    private let root: NSView
    private let scale: CGFloat
    private let notchHeight: CGFloat
    private var playback: MascotPlayback?
    private var runner: MascotPlayback?
    private var link: CADisplayLink?
    private var monitors: [Any] = []
    private var screenObserver: NSObjectProtocol?

    private weak var window: NSWindow?
    private let picture = CALayer()
    private var anchor: CGFloat = 230
    private var hasLanded = false
    /// The character is on its way home.
    private var hasLeft = false
    private var onLanded: (() -> Void)?
    private var onFinish: (() -> Void)?

    init(screen: NSScreen) {
        // Both kinds of notch are drawn 4 pt narrower than their size (see ContentView).
        let closed = getClosedNotchSize(screenUUID: screen.displayUUID)
        notchHeight = closed.height
        scale = max(0.5, (closed.width - 4) / Self.notchWidth)
        let size = CGSize(width: min(900, screen.frame.width), height: screen.frame.height)
        panel = NSPanel(
            contentRect: CGRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        root = NSView(frame: CGRect(origin: .zero, size: size))
        let layer = CALayer()
        layer.masksToBounds = true
        root.layer = layer
        root.wantsLayer = true
        panel.contentView = root
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.level = .mainMenu + 4 // the notch window is at + 3
        panel.collectionBehavior = [.fullScreenAuxiliary, .stationary, .canJoinAllSpaces, .ignoresCycle]
    }

    // MARK: The opening

    /// Where the window ends up: hanging from the tongue, but always on the screen.
    static func restingOrigin(for window: NSWindow, on screen: NSScreen) -> CGPoint {
        let height = window.frame.height
        var top = screen.frame.maxY - 205
        let bottom = screen.visibleFrame.minY + 8
        if top - height < bottom { top = min(screen.visibleFrame.maxY - 8, bottom + height) }
        return CGPoint(x: screen.frame.midX - window.frame.width / 2, y: top - height)
    }

    /// `picture` is what the window looks like; it stands in for the window
    /// while it is small and swinging. The window must be at its resting place, transparent.
    /// False: the clip cannot be played.
    func open(window: NSWindow, picture image: CGImage, on screen: NSScreen,
              onLanded: @escaping () -> Void, onFinish: @escaping () -> Void) -> Bool {
        guard let playback = MascotPlayback(.notchIntro, loops: false, onReady: { [weak self] in
            // Let the launch settle for a moment.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.start() }
        }, onEnd: { [weak self] in self?.finish() }) else { return false }
        self.window = window
        self.playback = playback
        self.onLanded = onLanded
        self.onFinish = onFinish
        anchor = Self.restY * scale - (screen.frame.maxY - window.frame.maxY)

        let size = window.frame.size
        picture.bounds = CGRect(origin: .zero, size: size)
        picture.anchorPoint = CGPoint(x: 0.5, y: 1 - anchor / size.height)
        picture.shadowOpacity = 0.35
        picture.shadowRadius = 16
        picture.shadowOffset = CGSize(width: 0, height: -10)
        picture.shadowPath = CGPath(roundedRect: picture.bounds, cornerWidth: Self.windowCornerRadius, cornerHeight: Self.windowCornerRadius, transform: nil)
        // The picture is cut to round corners by a sublayer, so the shadow stays.
        let cut = CALayer()
        cut.frame = picture.bounds
        cut.contents = image
        cut.cornerRadius = Self.windowCornerRadius
        cut.masksToBounds = true
        picture.addSublayer(cut)
        picture.isHidden = true
        root.layer?.addSublayer(picture)

        let clip = CGSize(width: Self.clipSize.width * scale, height: Self.clipSize.height * scale)
        playback.layer.frame = CGRect(x: root.bounds.midX - clip.width / 2, y: root.bounds.maxY - clip.height, width: clip.width, height: clip.height)
        root.layer?.addSublayer(playback.layer)
        show()

        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.skip() }
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown], handler: { [weak self] event in
            guard event.type == .leftMouseDown || event.keyCode == 53 else { return event }
            MainActor.assumeIsolated { self?.skip() }
            return event.type == .keyDown ? nil : event
        }) { monitors.append(monitor) }
        // This also comes when only the Dock changes (an app opens or quits), so
        // the opening ends only if its screen has really gone or changed size.
        let uuid = screen.displayUUID, frame = screen.frame
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard !NSScreen.screens.contains(where: { $0.displayUUID == uuid && $0.frame == frame }) else { return }
                self?.skip()
            }
        }
        return true
    }

    private func start() {
        guard let playback, onFinish != nil else { return }
        playback.play()
        let link = root.displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        guard let time = playback?.time, time >= Self.attach, !hasLanded else { return }
        let grown = max(0.05, mascotSpring(time - Self.attach + 1 / 60, hertz: 2.7, damping: 0.62))
        let since = time - Self.attach, after = time - Self.release
        var swing = 5 * exp(-5 * since) * sin(17 * since)
        var point = CGPoint(x: -2 * exp(-9 * after), y: Self.restY - 9 * exp(-9 * after) * cos(26 * after))
        if after < 0 {
            let frame = max(0, time * 60 - Double(Self.tipStart))
            let index = min(Int(frame), Self.tip.count - 2), part = min(1, frame - Double(index))
            let a = Self.tip[index], b = Self.tip[index + 1]
            point = CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part)
        } else {
            swing += 1.3 * exp(-8 * after) * sin(28 * after)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.isHidden = false
        picture.position = CGPoint(x: root.bounds.midX + point.x * scale, y: root.bounds.maxY - point.y * scale)
        picture.transform = CATransform3DRotate(CATransform3DMakeScale(grown, grown, 1), swing * .pi / 180, 0, 0, 1)
        CATransaction.commit()
        if after > 0.45 { land() }
    }

    /// The real window takes over from its picture.
    private func land() {
        guard !hasLanded else { return }
        hasLanded = true
        window?.alphaValue = 1
        window?.ignoresMouseEvents = false
        window?.makeKeyAndOrderFront(nil)
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        picture.opacity = 0
        CATransaction.commit()
        onLanded?()
        onLanded = nil
    }

    private func skip() {
        guard onFinish != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !hasLanded { picture.isHidden = true }
        CATransaction.commit()
        finish()
    }

    private func finish() {
        guard let onFinish else { return }
        self.onFinish = nil
        land()
        link?.invalidate()
        link = nil
        removeObservers()
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        playback?.layer.opacity = 0
        CATransaction.commit()
        onFinish()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [self] in close() }
    }

    // MARK: Going home

    /// The character runs from the window in behind the notch, which bulges as
    /// it swallows it. `feet` is where it stands, on the screen.
    func runHome(from feet: CGPoint, onStarted: @escaping () -> Void, onFinish: @escaping () -> Void) -> Bool {
        let start = panel.convertPoint(fromScreen: feet)
        let end = CGPoint(x: root.bounds.midX, y: root.bounds.maxY - 14 * scale)
        let bulge = CAShapeLayer()
        self.onFinish = onFinish
        guard let runner = MascotPlayback(.run, loops: true, onReady: { [weak self] in
            guard let self, let runner = self.runner, self.onFinish != nil else { return }
            self.hasLeft = true
            onStarted()
            runner.play()
            let duration = 0.85, side = MascotStageView.side
            let path = CGMutablePath()
            path.move(to: start)
            path.addCurve(to: end, control1: CGPoint(x: start.x - 190, y: start.y - 70), control2: CGPoint(x: start.x + 330, y: end.y - 130))
            let along = CAKeyframeAnimation(keyPath: "position")
            along.path = path
            along.calculationMode = .paced
            let shrink = CAKeyframeAnimation(keyPath: "transform.scale")
            shrink.values = [1, 0.8, 0.34, 0.07]
            shrink.keyTimes = [0, 0.3, 0.75, 1]
            let group = CAAnimationGroup()
            group.animations = [along, shrink]
            group.duration = duration
            group.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.75, 0.75)
            group.fillMode = .forwards
            group.isRemovedOnCompletion = false
            runner.layer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in self?.isHome() }
            runner.layer.add(group, forKey: "home")
            // Starts as the shoes go in, a little before the run is over.
            let swallow = CAKeyframeAnimation(keyPath: "transform.scale.y")
            swallow.values = [0, 1, 0, 0.35, 0]
            swallow.keyTimes = [0, 0.3, 0.6, 0.8, 1]
            swallow.timingFunctions = [.easeOut, .easeInEaseOut, .easeOut, .easeInEaseOut].map { CAMediaTimingFunction(name: $0) }
            swallow.beginTime = CACurrentMediaTime() + duration - 0.05
            swallow.duration = 0.5
            bulge.add(swallow, forKey: "swallow")
            CATransaction.setDisableActions(true)
            runner.layer.opacity = 1
            CATransaction.commit()
        }) else { return false }

        panel.level = .mainMenu + 2 // behind the notch window
        self.runner = runner
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        runner.layer.anchorPoint = CGPoint(x: 0.5, y: 1 - MascotStageView.feetLine)
        runner.layer.bounds = CGRect(x: 0, y: 0, width: MascotStageView.side, height: MascotStageView.side)
        runner.layer.position = start
        runner.layer.opacity = 0
        root.layer?.addSublayer(runner.layer)
        // A belly under the notch, flat until the character is in.
        let belly = CGSize(width: 120 * scale, height: 11 * scale)
        let curve = CGMutablePath()
        curve.move(to: CGPoint(x: 0, y: belly.height))
        curve.addCurve(to: CGPoint(x: belly.width / 2, y: 0), control1: CGPoint(x: belly.width * 0.25, y: belly.height), control2: CGPoint(x: belly.width * 0.25, y: 0))
        curve.addCurve(to: CGPoint(x: belly.width, y: belly.height), control1: CGPoint(x: belly.width * 0.75, y: 0), control2: CGPoint(x: belly.width * 0.75, y: belly.height))
        bulge.path = curve
        bulge.fillColor = .black
        bulge.bounds = CGRect(origin: .zero, size: belly)
        bulge.anchorPoint = CGPoint(x: 0.5, y: 1)
        bulge.position = CGPoint(x: root.bounds.midX, y: root.bounds.maxY - notchHeight + 1)
        bulge.transform = CATransform3DMakeScale(1, 0, 1)
        root.layer?.addSublayer(bulge)
        CATransaction.commit()
        show()
        // The clip may never get ready.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            if self?.hasLeft == false { self?.isHome() }
        }
        return true
    }

    private func isHome() {
        guard let onFinish else { return }
        self.onFinish = nil
        close()
        onFinish()
    }

    // MARK: Panel

    /// In the notch's own space, so it is above the notch and the menu bar.
    private func show() {
        panel.orderFrontRegardless()
        NotchSpaceManager.shared.notchSpace.windows.insert(panel)
    }

    private func removeObservers() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
    }

    private func close() {
        removeObservers()
        playback?.stop()
        runner?.stop()
        playback = nil
        runner = nil
        NotchSpaceManager.shared.notchSpace.windows.remove(panel)
        panel.close()
    }

    private static var windowCornerRadius: CGFloat {
        if #available(macOS 26, *) { 16 } else { 10 }
    }
}
