//
//  BuddyMedalPreview.swift
//  boringNotch
//
//  kxisland: one medal, large, over the Settings window. It flies out of its place
//  in the collection and back into it, and the buddy moves in a short loop. Under
//  the pointer it tilts, like the album art in the notch (AlbumArtTilt.swift) but
//  further, and light runs over it. With Reduce Motion it only fades in and
//  stays flat and still.
//

import AppKit
import SwiftUI

@MainActor
final class BuddyMedalPreview: ObservableObject {
    static let shared = BuddyMedalPreview()
    /// The Settings window's content: where a medal's place is measured.
    static let space = "settings"
    static let side: CGFloat = 300

    struct Shown {
        let medal: BuddyMedal
        let earned: Bool
        let title: String
        let hint: String
        /// Its place in the collection, which moves when the window changes size.
        var from: CGRect
        let parts: BuddyMedalParts
        /// Read after the medal has opened: its first frame is the figure in `parts`.
        var loop: BuddyMedalLoop?
    }

    @Published fileprivate(set) var shown: Shown?
    /// Out of its place in the collection; false again while it flies back.
    @Published fileprivate(set) var isOpen = false
    /// Reads the pictures and then the loop; `isLoading` until the pictures are there.
    private var opening: Task<Void, Never>?
    private var isLoading = false

    /// The pictures first, so the medal does not blink when it takes off.
    func open(_ medal: BuddyMedal, earned: Bool, title: String, hint: String, from: CGRect) {
        guard shown == nil, !isLoading else { return }
        isLoading = true
        opening = Task {
            let parts = await BuddyMedalParts.load(medal, earned: earned, side: Self.side)
            guard !Task.isCancelled else { return }
            // Escape belongs to the medal now, not to the search field.
            SettingsWindowController.shared.window?.makeFirstResponder(nil)
            shown = Shown(medal: medal, earned: earned, title: title, hint: hint, from: from, parts: parts)
            isLoading = false
            guard earned, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
            let loop = await BuddyMedalLoop.load(medal)
            if !Task.isCancelled, shown?.medal == medal { shown?.loop = loop }
        }
    }

    func close(calmly: Bool) {
        guard isOpen else { return }
        withAnimation(calmly ? .easeOut(duration: 0.2) : .spring(response: 0.34, dampingFraction: 0.9)) {
            isOpen = false
        } completion: {
            self.shown = nil
        }
    }

    /// Its place in the collection is gone: no flight back, and one still being read does not open.
    func dismiss() {
        opening?.cancel()
        isLoading = false
        shown = nil
        isOpen = false
    }

    func moved(_ medal: BuddyMedal, to place: CGRect) {
        if shown?.medal == medal { shown?.from = place }
    }
}

/// Lies over the whole Settings window; empty until a medal is opened.
struct BuddyMedalPreviewLayer: View {
    @ObservedObject private var preview = BuddyMedalPreview.shared
    @ObservedObject private var navigator = SettingsNavigator.shared

    var body: some View {
        GeometryReader { geo in
            if let shown = preview.shown {
                let origin = geo.frame(in: .named(BuddyMedalPreview.space)).origin
                BuddyMedalLarge(preview: preview, shown: shown, size: geo.size, from: shown.from.offsetBy(dx: -origin.x, dy: -origin.y))
            }
        }
        // Another page was asked for, from the notch for example.
        .onChange(of: navigator.page) { preview.dismiss() }
        .onChange(of: navigator.subpages) { preview.dismiss() }
        // The window was closed.
        .onDisappear { preview.dismiss() }
    }
}

private struct BuddyMedalLarge: View {
    @ObservedObject var preview: BuddyMedalPreview
    let shown: BuddyMedalPreview.Shown
    let size: CGSize
    let from: CGRect

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tilt = AlbumArtTiltState()

    private var side: CGFloat { BuddyMedalPreview.side }
    private var centre: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2 - 30) }
    private var isOpen: Bool { preview.isOpen }
    private var isInPlace: Bool { !isOpen && !reduceMotion }

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.regularMaterial)
                .opacity(isOpen ? 1 : 0)
                .contentShape(Rectangle())
                .onTapGesture(perform: close)
            medal
                .onTapGesture(perform: close)
                .scaleEffect(isInPlace ? from.width / side : 1)
                .position(isInPlace ? CGPoint(x: from.midX, y: from.midY) : centre)
                .opacity(isOpen || !reduceMotion ? 1 : 0)
            VStack(spacing: 6) {
                Text(shown.earned ? LocalizedStringKey(shown.title) : "???")
                    .font(.system(size: 20, weight: .semibold))
                Text(LocalizedStringKey(shown.earned ? "Earned" : shown.hint))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .position(x: centre.x, y: centre.y + side / 2 + 44)
            .opacity(isOpen ? 1 : 0)
            .allowsHitTesting(false)
            // SwiftUI keeps the last shortcut's action after the button is gone: the pictures must not hang on it.
            Button("Close") { [preview, reduceMotion] in preview.close(calmly: reduceMotion) }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .allowsHitTesting(false)
        }
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.78)) { preview.isOpen = true }
        }
    }

    private var medal: some View {
        BuddyMedalTilted(parts: shown.parts, loop: shown.loop, isPlaying: isOpen && !reduceMotion, x: tilt.x, y: tilt.y)
            .frame(width: side, height: side)
            .opacity(shown.earned ? 1 : 0.35)
            .contentShape(Rectangle())
            .trackAlbumArtTilt($tilt, isEnabled: isOpen && !reduceMotion)
    }

    /// The tilt settles by itself when it is not open (trackAlbumArtTilt).
    private func close() { preview.close(calmly: reduceMotion) }
}

/// Hands every step of the spring on to the layers.
private struct BuddyMedalTilted: View, Animatable {
    let parts: BuddyMedalParts
    let loop: BuddyMedalLoop?
    let isPlaying: Bool
    var x: CGFloat
    var y: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(x, y) }
        set { (x, y) = (newValue.first, newValue.second) }
    }

    var body: some View {
        BuddyMedalStage(parts: parts, loop: loop, isPlaying: isPlaying, x: x, y: y)
    }
}
