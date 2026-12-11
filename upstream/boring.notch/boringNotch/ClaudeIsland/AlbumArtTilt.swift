//
//  AlbumArtTilt.swift
//  boringNotch
//
//  kxisland: the album art in the open notch tilts toward the pointer while
//  the pointer is over it, like a card pressed under a finger: the corner
//  under the pointer sinks back and the opposite corner comes forward. A soft
//  highlight sits under the pointer. Moving off the art springs it back flat.
//  On by default; Settings > Appearance > Media.
//

import SwiftUI

/// Where the pointer is over the art, from -1 (left / top) to 1 (right /
/// bottom) on each axis; zero means flat.
struct AlbumArtTiltState: Equatable {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var isHovering = false
    /// Where the highlight sits, same range. Kept when the art settles so
    /// the highlight fades out in place instead of sliding to the centre.
    var glareX: CGFloat = 0
    var glareY: CGFloat = 0

    /// Flat and without highlight, the highlight left where it was.
    var settled: AlbumArtTiltState {
        AlbumArtTiltState(glareX: glareX, glareY: glareY)
    }
}

enum AlbumArtTiltMetrics {
    /// How much an edge shrinks (or grows) at full tilt on one axis: 0.03
    /// makes the near edge about 3% shorter and the far edge 3% longer.
    static let edgeScale: CGFloat = 0.03
    /// Brightest point of the highlight (white, screen blended).
    static let glareOpacity: Double = 0.4
    /// Highlight radius as a share of the art's width.
    static let glareRadius: CGFloat = 0.75

    static let follow = Animation.interactiveSpring(response: 0.18, dampingFraction: 0.85)
    static let settle = Animation.spring(response: 0.45, dampingFraction: 0.62)

    /// Pointer location in a view of `size` to the -1…1 range, clamped.
    static func normalized(_ location: CGPoint, in size: CGSize) -> (x: CGFloat, y: CGFloat) {
        guard size.width > 0, size.height > 0 else { return (0, 0) }
        func clamp(_ value: CGFloat) -> CGFloat { min(1, max(-1, value)) }
        return (
            clamp(location.x / size.width * 2 - 1),
            clamp(location.y / size.height * 2 - 1)
        )
    }
}

/// Perspective tilt about the view's centre. Each point is divided by
/// `w = 1 + x·k·u + y·k·v` (u, v: the point's offset from the centre in
/// half-sizes, k: `edgeScale`), so the side toward the pointer gets smaller
/// (further away) and the opposite side larger (closer). The centre stays
/// put, and at x = y = 0 this is exactly the identity.
struct AlbumArtTiltEffect: GeometryEffect {
    var x: CGFloat
    var y: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(x, y) }
        set {
            x = newValue.first
            y = newValue.second
        }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard size.width > 0, size.height > 0, x != 0 || y != 0 else {
            return ProjectionTransform()
        }
        let cx = size.width / 2
        let cy = size.height / 2
        let p = x * AlbumArtTiltMetrics.edgeScale / cx
        let q = y * AlbumArtTiltMetrics.edgeScale / cy
        let w0 = 1 - p * cx - q * cy

        // translate(-centre) · perspective(p, q) · translate(+centre),
        // multiplied out (row vectors: [x y 1] · M).
        var transform = ProjectionTransform()
        transform.m11 = 1 + p * cx
        transform.m12 = p * cy
        transform.m13 = p
        transform.m21 = q * cx
        transform.m22 = 1 + q * cy
        transform.m23 = q
        transform.m31 = cx * (w0 - 1)
        transform.m32 = cy * (w0 - 1)
        transform.m33 = w0
        return transform
    }
}

/// The soft highlight under the pointer. Put it over the art and clip it to
/// the art's shape; it never takes clicks.
struct AlbumArtGlare: View {
    let tilt: AlbumArtTiltState

    var body: some View {
        GeometryReader { geo in
            let radius = geo.size.width * AlbumArtTiltMetrics.glareRadius
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color.white.opacity(AlbumArtTiltMetrics.glareOpacity),
                            Color.white.opacity(AlbumArtTiltMetrics.glareOpacity * 0.35),
                            Color.white.opacity(0),
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: radius
                    )
                )
                .frame(width: radius * 2, height: radius * 2)
                .position(
                    x: (tilt.glareX + 1) / 2 * geo.size.width,
                    y: (tilt.glareY + 1) / 2 * geo.size.height
                )
                .opacity(tilt.isHovering ? 1 : 0)
        }
        .blendMode(.screen)
        .allowsHitTesting(false)
    }
}

extension View {
    /// Tracks the pointer over this view and writes it to `tilt` (animated),
    /// only while `isEnabled`. Clicks pass through as before.
    func trackAlbumArtTilt(_ tilt: Binding<AlbumArtTiltState>, isEnabled: Bool) -> some View {
        modifier(AlbumArtTiltTracker(tilt: tilt, isEnabled: isEnabled))
    }
}

private struct AlbumArtTiltTracker: ViewModifier {
    @Binding var tilt: AlbumArtTiltState
    let isEnabled: Bool
    @State private var size: CGSize = .zero

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { geo in
                    Color.clear
                        .onAppear { size = geo.size }
                        .onChange(of: geo.size) { _, newSize in size = newSize }
                }
            }
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let location) where isEnabled:
                    let point = AlbumArtTiltMetrics.normalized(location, in: size)
                    withAnimation(AlbumArtTiltMetrics.follow) {
                        tilt = AlbumArtTiltState(
                            x: point.x, y: point.y, isHovering: true,
                            glareX: point.x, glareY: point.y)
                    }
                default:
                    settle()
                }
            }
            .onChange(of: isEnabled) { _, enabled in
                if !enabled { settle() }
            }
    }

    private func settle() {
        let settled = tilt.settled
        guard tilt != settled else { return }
        withAnimation(AlbumArtTiltMetrics.settle) {
            tilt = settled
        }
    }
}
