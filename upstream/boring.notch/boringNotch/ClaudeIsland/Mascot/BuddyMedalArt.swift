//
//  BuddyMedalArt.swift
//  boringNotch
//
//  kxisland: the picture of one medal. Layers on the same canvas, rendered in
//  Blender: the ribbon, if it has one, the badge (shared by the single medals of
//  a class) and the buddy with its props. A locked medal shows only the badge, in
//  grey. A click on it opens the large one (BuddyMedalPreview).
//

import CoreImage
import ImageIO
import SwiftUI

/// A medal in the collection.
struct BuddyMedalArt: View {
    let medal: BuddyMedal
    let earned: Bool
    let side: CGFloat
    let title: String
    let hint: String

    @ObservedObject private var preview = BuddyMedalPreview.shared
    @State private var badge: CGImage?
    @State private var ribbon: CGImage?
    @State private var figure: CGImage?
    @State private var isHovering = false

    var body: some View {
        GeometryReader { geo in
            Button {
                preview.open(medal, earned: earned, title: title, hint: hint, from: geo.frame(in: .named(BuddyMedalPreview.space)))
            } label: {
                BuddyMedalLayers(badge: badge, ribbon: ribbon, figure: figure, earned: earned, side: side)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Preview"))
            .onChange(of: geo.frame(in: .named(BuddyMedalPreview.space))) { _, place in preview.moved(medal, to: place) }
        }
        .frame(width: side, height: side)
        .scaleEffect(isHovering ? 1.06 : 1)
        .animation(.easeOut(duration: 0.15), value: isHovering)
        .onHover { isHovering = $0 }
        // The large one flies out of this place and back into it.
        .opacity(preview.shown?.medal == medal ? 0 : 1)
        .task(id: earned) {
            if medal.isRare { ribbon = await BuddyMedalPictures.load(medal.ribbonPicture, side: side) }
            badge = await BuddyMedalPictures.load(medal.badgePicture, side: side)
            if earned { figure = await BuddyMedalPictures.load(medal.figurePicture, side: side) }
            await BuddyMedalShine.prepare()
        }
    }
}

/// The layers, flat. The large medal has its own (BuddyMedalStage).
private struct BuddyMedalLayers: View {
    let badge: CGImage?
    let ribbon: CGImage?
    let figure: CGImage?
    let earned: Bool
    let side: CGFloat

    var body: some View {
        ZStack {
            if let badge {
                ZStack {
                    if let ribbon { layer(ribbon) }
                    layer(badge)
                }
                .compositingGroup()
                .saturation(earned ? 1 : 0)
                .opacity(earned ? 1 : 0.35)
                if earned, let figure {
                    // Its shadow falls on the badge and nowhere else.
                    layer(figure)
                        .colorMultiply(.black)
                        .blur(radius: side * 0.014)
                        .opacity(0.42)
                        .offset(x: side * 0.006, y: side * 0.016)
                        .mask { layer(badge) }
                    layer(figure)
                }
            }
        }
        .frame(width: side, height: side)
    }

    private func layer(_ image: CGImage) -> some View {
        Image(decorative: image, scale: 1).resizable().interpolation(.high)
    }
}

extension BuddyMedalParts {
    /// Everything the large medal is made of. A locked one has no buddy and no colour.
    @MainActor
    static func load(_ medal: BuddyMedal, earned: Bool, side: CGFloat) async -> BuddyMedalParts {
        async let badge = BuddyMedalPictures.load(medal.badgePicture, side: side, keep: false)
        async let edge = BuddyMedalPictures.load(medal.edgePicture, side: side, keep: false)
        async let normals = BuddyMedalPictures.load(medal.normalsPicture, side: side, keep: false)
        async let ribbon = medal.isRare ? BuddyMedalPictures.load(medal.ribbonPicture, side: side, keep: false) : nil
        async let figure = earned ? BuddyMedalPictures.load(medal.figurePicture, side: side, keep: false) : nil
        await BuddyMedalShine.prepare()
        var parts = await BuddyMedalParts(badge: badge, ribbon: ribbon, edge: edge, normals: normals, figure: figure)
        if !earned {
            parts.badge = parts.badge.flatMap(grey)
            parts.ribbon = parts.ribbon.flatMap(grey)
            parts.edge = parts.edge.flatMap(grey)
        }
        return parts
    }

    private static func grey(_ image: CGImage) -> CGImage? {
        let picture = CIImage(cgImage: image).applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        return CIContext().createCGImage(picture, from: picture.extent)
    }
}

/// Reads the layers off the main thread, at the size they are shown.
@MainActor
enum BuddyMedalPictures {
    private static var cache: [String: CGImage] = [:]

    /// `keep`: the small ones stay in memory, a large one only while it is shown.
    static func load(_ name: String, side: CGFloat, keep: Bool = true) async -> CGImage? {
        let pixels = Int(side * 2)
        let key = "\(name)@\(pixels)"
        if let known = cache[key] { return known }
        guard let url = Bundle.main.url(forResource: name, withExtension: "heic")
            ?? Bundle.main.url(forResource: name, withExtension: "png") else { return nil }
        let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels,
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary)
        }.value
        if keep { cache[key] = image }
        return image
    }
}
