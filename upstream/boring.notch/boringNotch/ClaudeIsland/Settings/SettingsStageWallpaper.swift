//
//  SettingsStageWallpaper.swift
//  boringNotch
//
//  kxisland: what the preview's notch hangs in front of: the person's own
//  desktop picture. Read when Settings opens and when "Refresh" is pressed,
//  off the main thread and at the size it is shown, and let go when the
//  window closes.
//

import AppKit
import ImageIO
import SwiftUI

/// The "Refresh" button on the Appearance page asks the preview to read the
/// desktop picture again.
@MainActor
final class StageWallpaperRefresh: ObservableObject {
    static let shared = StageWallpaperRefresh()
    @Published private(set) var count = 0

    func request() { count += 1 }
}

struct StageWallpaper: View {
    /// -1 at the top of the sidebar, 1 at its end: the picture drifts as pages change.
    let position: CGFloat
    /// The camera has moved in on the closed notch.
    let isClose: Bool

    @ObservedObject private var refresh = StageWallpaperRefresh.shared
    /// The one on show is last. The one it replaces stays under it until it has faded in.
    @State private var pictures: [Picture] = []

    /// Extra width to drift in.
    private static let overscan: CGFloat = 1.16

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                // Under the picture for the instant before it is read.
                LinearGradient(colors: [Color(white: 0.16), Color(white: 0.3)], startPoint: .top, endPoint: .bottom)
                ForEach(pictures) { picture in
                    let width = proxy.size.width * Self.overscan
                    let height = max(width * picture.aspect, proxy.size.height)
                    Image(decorative: picture.image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                        .frame(width: width, height: height)
                        .scaleEffect(isClose ? 1.14 : 1, anchor: UnitPoint(x: 0.5, y: picture.focus))
                        .offset(
                            x: -position * proxy.size.width * (Self.overscan - 1) / 2,
                            y: Self.shift(focus: picture.focus, height: height, visible: proxy.size.height)
                        )
                        .transition(.opacity)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .task(id: refresh.count) {
            let window = Self.wallpaperWindow()
            let url = Self.desktopPicture()
            let current = pictures.last
            let loaded = await Task.detached(priority: .userInitiated) { () -> Picture? in
                guard let loaded = Picture.load(window: window, file: url) else { return nil }
                return current.map(loaded.isSame) == true ? nil : loaded
            }.value
            guard let loaded, !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                pictures.append(loaded)
            } completion: {
                guard let index = pictures.firstIndex(where: { $0.id == loaded.id }) else { return }
                pictures.removeSubrange(..<index)
            }
        }
    }

    /// Moves the picture so its focus is in the middle, without baring an edge.
    private static func shift(focus: CGFloat, height: CGFloat, visible: CGFloat) -> CGFloat {
        let slack = max(0, (height - visible) / 2)
        return min(max((0.5 - focus) * height, -slack), slack)
    }

    @MainActor
    private static var screen: NSScreen? { SettingsWindowController.shared.window?.screen ?? .main }

    /// The window the Dock draws this desktop's wallpaper in.
    @MainActor
    private static func wallpaperWindow() -> CGWindowID? {
        guard let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else { return nil }
        let display = CGDisplayBounds(number)
        return windows.first { window in
            guard (window[kCGWindowName as String] as? String)?.hasPrefix("Wallpaper-") == true,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary else { return false }
            return CGRect(dictionaryRepresentation: bounds) == display
        }?[kCGWindowNumber as String] as? CGWindowID
    }

    /// The file behind the wallpaper, for when its window can't be read.
    @MainActor
    private static func desktopPicture() -> URL? {
        guard let screen,
              let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        // Reading these would make macOS ask for access to them. A preview is not worth a dialog.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let asksFirst = ["Desktop", "Documents", "Downloads", "Library/Mobile Documents", "Library/CloudStorage", "Pictures/Photos Library.photoslibrary"]
            .map { "\(home)/\($0)/" } + ["/Volumes/"]
        return asksFirst.contains(where: url.resolvingSymlinksInPath().path.hasPrefix) ? nil : url
    }

    struct Picture: Identifiable, @unchecked Sendable {
        let image: CGImage
        var id: ObjectIdentifier { ObjectIdentifier(image) }
        /// Height over width.
        let aspect: CGFloat
        /// Middle of the band with the most to see, 0 at the top. A sky or a
        /// plain wall would leave the preview looking empty.
        let focus: CGFloat

        private static let macOSDefault = URL(fileURLWithPath: "/System/Library/CoreServices/DefaultDesktop.heic")

        static func load(window: CGWindowID?, file: URL?) -> Picture? {
            // A plain colour: the file could be a picture that is not on the desktop.
            if let window, let shown = capture(window) { return Picture(shown) ?? read(macOSDefault) }
            if let file, let own = read(file) { return own }
            return read(macOSDefault)
        }

        func isSame(as other: Picture) -> Bool {
            guard image.width == other.image.width, image.height == other.image.height,
                  let data = image.dataProvider?.data, let otherData = other.image.dataProvider?.data else { return false }
            return data == otherData
        }

        private typealias CreateImage = @convention(c) (CGRect, UInt32, CGWindowID, UInt32) -> Unmanaged<CGImage>?

        /// What is on the desktop now. For the wallpapers that come with macOS
        /// `desktopImageURL` only gives a stand-in picture. Reading the
        /// wallpaper's own window needs no Screen Recording permission. The
        /// function is hidden in the current SDK, so it is looked up.
        private static func capture(_ window: CGWindowID) -> CGImage? {
            guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil } // RTLD_DEFAULT
            let options: CGWindowImageOption = [.boundsIgnoreFraming, .nominalResolution]
            return unsafeBitCast(symbol, to: CreateImage.self)(
                .null, CGWindowListOption.optionIncludingWindow.rawValue, window, options.rawValue
            )?.takeRetainedValue()
        }

        private static func read(_ url: URL) -> Picture? {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceShouldCacheImmediately: true,
                      kCGImageSourceThumbnailMaxPixelSize: 1800,
                  ] as CFDictionary) else { return nil }
            return Picture(image)
        }

        /// nil when it is one flat colour.
        private init?(_ image: CGImage) {
            guard let focus = Self.focus(of: image) else { return nil }
            self.image = image
            aspect = CGFloat(image.height) / CGFloat(image.width)
            self.focus = focus
        }

        private static func focus(of image: CGImage) -> CGFloat? {
            let columns = 64, rows = 48
            var grey = [UInt8](repeating: 0, count: columns * rows)
            let drawn = grey.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(
                    data: buffer.baseAddress, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
                ) else { return false }
                context.interpolationQuality = .medium
                context.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: rows))
                return true
            }
            guard drawn else { return nil }
            // How much neighbours differ, row by row from the top.
            let detail = (0..<rows).map { row in
                (1..<columns).reduce(0) { sum, column in
                    let index = row * columns + column
                    let across = abs(Int(grey[index]) - Int(grey[index - 1]))
                    let down = row > 0 ? abs(Int(grey[index]) - Int(grey[index - columns])) : 0
                    return sum + across + down
                }
            }
            guard detail.reduce(0, +) > columns * rows else { return nil }
            let band = rows / 2
            let best = (0...(rows - band)).max { a, b in
                detail[a..<(a + band)].reduce(0, +) < detail[b..<(b + band)].reduce(0, +)
            } ?? 0
            return (CGFloat(best) + CGFloat(band) / 2) / CGFloat(rows)
        }
    }
}
