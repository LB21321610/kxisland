//
//  KxislandOnboarding.swift
//  boringNotch
//
//  kxisland: the first-launch window and what the character does around it:
//  the opening (NotchIntroOverlay), the lick that turns the pages, and the run
//  back into the notch at the end. With Reduce Motion the window just appears.
//

import AppKit
import SwiftUI

@MainActor
final class KxislandOnboarding: ObservableObject {
    static let shared = KxislandOnboarding()

    static let windowSize = CGSize(width: 400, height: 600)

    /// The last version of these pages gone through. Raise `version` to show
    /// them once more to everyone after an update.
    private static let seenKey = "kxisland.onboardingSeen"
    private static let version = 1

    /// New users, and once after the update for everyone who had the app
    /// before. Their settings stay: the pages only write the music source,
    /// and that starts on the one in use.
    static var isDue: Bool {
        BoringViewCoordinator.shared.firstLaunch || UserDefaults.standard.integer(forKey: seenKey) < version
    }

    static func markSeen() {
        BoringViewCoordinator.shared.firstLaunch = false
        UserDefaults.standard.set(version, forKey: seenKey)
    }

    /// Fraction of the window's height, from the top, where the tongue is: one
    /// per frame at 60 fps, from this frame on (assets/mascot/anim/lick_page.json).
    private static let lickStart = 25
    private static let lick: [CGFloat] = [
        1.031, 1.016, 1.012, 1.028, 1.021, 1.017, 1.014, 0.985, 0.974, 0.957, 0.936, 0.912, 0.889, 0.841, 0.816, 0.784,
        0.742, 0.698, 0.655, 0.612, 0.568, 0.523, 0.478, 0.433, 0.388, 0.344, 0.3, 0.257, 0.215, 0.174, 0.136, 0.098,
        0.061, 0.023, 0.013, -0.018, -0.045, -0.064, -0.075, -0.084, -0.101,
    ]

    @Published private(set) var step: OnboardingStep = .welcome
    /// The page being licked into view.
    @Published private(set) var nextStep: OnboardingStep?

    private(set) var stage = MascotStageView()
    private var window: NSWindow?
    private var overlay: NotchIntroOverlay?

    private var reduceMotion: Bool { MascotMotion.isReduced }

    // MARK: Window

    func show(step: OnboardingStep, on screen: NSScreen?) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        guard let screen = screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        self.step = step
        nextStep = nil
        stage = MascotStageView()
        stage.onClick = { [weak self] in self?.stage.perform(.blast) }

        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: Self.windowSize),
            styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false
        )
        window.title = "Onboarding"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.backgroundColor = NSColor(OnboardingBackdrop.bottom)
        window.identifier = NSUserInterfaceItemIdentifier("OnboardingWindow")
        let content = NSHostingView(rootView: OnboardingView(model: self))
        content.sizingOptions = []
        // The character is not inside the SwiftUI view: its wrapper there would
        // take the clicks meant for the scrolling list under it.
        let container = NSView(frame: CGRect(origin: .zero, size: Self.windowSize))
        for view in [content, stage] {
            view.frame = container.bounds
            view.autoresizingMask = [.width, .height]
            container.addSubview(view)
        }
        window.contentView = container
        window.setContentSize(Self.windowSize)
        self.window = window

        NSApp.activate(ignoringOtherApps: true)
        if step == .welcome, !reduceMotion, playOpening(window, on: screen) { return }
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        openingIsOver()
    }

    private func playOpening(_ window: NSWindow, on screen: NSScreen) -> Bool {
        let renderer = ImageRenderer(content: OnboardingPage(step: .welcome, model: self)
            .frame(width: Self.windowSize.width, height: Self.windowSize.height)
            .environment(\.colorScheme, .dark))
        renderer.scale = max(2, screen.backingScaleFactor)
        guard let picture = renderer.cgImage else { return false }

        // On the screen but unseen until the tongue lets go, so that it is
        // already drawn when it takes over from the picture.
        window.setFrameOrigin(NotchIntroOverlay.restingOrigin(for: window, on: screen))
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()

        let overlay = NotchIntroOverlay(screen: screen)
        let plays = overlay.open(window: window, picture: picture, on: screen, onLanded: {}, onFinish: { [weak self] in
            self?.overlay = nil
            self?.openingIsOver()
        })
        guard plays else {
            window.alphaValue = 1
            window.ignoresMouseEvents = false
            return false
        }
        self.overlay = overlay
        BoringViewCoordinator.shared.helloAnimationRunning = true // keeps the notch empty, also when this is not a first launch
        return true
    }

    private func openingIsOver() {
        // The notch waited (ContentView keeps it empty while this is set).
        withAnimation(.smooth) { BoringViewCoordinator.shared.helloAnimationRunning = false }
        stage.popOut(at: place(for: step))
    }

    private func place(for step: OnboardingStep) -> MascotStageView.Place {
        step == .musicPermission ? .small : .large
    }

    // MARK: Pages

    func go(to next: OnboardingStep) {
        guard nextStep == nil, step != next else { return }
        let licks = !stage.isBusy && stage.lickPage(onEnd: { [weak self] in self?.pageTurned() })
        guard licks else {
            withAnimation(.easeInOut(duration: 0.4)) { step = next }
            stage.move(to: place(for: next))
            return
        }
        nextStep = next
    }

    /// Where the new page starts, as a fraction of the height; 1 while the tongue is not there yet.
    var lickEdge: CGFloat {
        guard let time = stage.lickTime else { return 1 }
        let frame = time * 60 - Double(Self.lickStart)
        guard frame > 0 else { return 1 }
        let index = Int(frame)
        guard index < Self.lick.count - 1 else { return 0 }
        let part = frame - Double(index)
        return min(1, max(0, Self.lick[index] + (Self.lick[index + 1] - Self.lick[index]) * part))
    }

    private func pageTurned() {
        guard let nextStep else { return }
        step = nextStep
        self.nextStep = nil
        stage.showShadow()
        stage.move(to: place(for: nextStep))
        if nextStep == .finished { stage.perform(.party) }
    }

    func musicSourcePicked() {
        stage.perform(.party)
    }

    // MARK: The end

    func finish(openSettings: Bool) {
        guard let window else { return }
        self.window = nil
        // Once: when the character starts to run or, if its clip never got ready
        // to be shown, when the notch gives up waiting for it.
        let leave = { [stage] in
            guard window.contentView != nil else { return }
            stage.leave()
            window.close()
            window.contentView = nil
        }
        // Settings takes a moment to build, so it opens once the character is home.
        let end = {
            if openSettings { KxislandGetStarted.showWindow() } else { NSApp.deactivate() }
        }

        let feet = window.convertPoint(toScreen: CGPoint(
            x: stage.place.feet.x, y: window.frame.height - stage.place.feet.y
        ))
        if !reduceMotion, let screen = window.screen {
            let overlay = NotchIntroOverlay(screen: screen)
            if overlay.runHome(from: feet, onStarted: leave, onFinish: { [weak self] in
                leave()
                self?.overlay = nil
                end()
            }) {
                self.overlay = overlay
                return
            }
        }
        leave()
        end()
    }
}
