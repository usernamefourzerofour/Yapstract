import ImageIO
import SwiftUI
import WatchKit
import YapstractCore

/// The iPhone app's look, in sizes for the watch, and light when the iPhone app is. In the dark, the pages are
/// black like the watch.
@MainActor enum Theme {
    static let sun = Color(red: 1, green: 0.788, blue: 0.122)
    static let ink = Color(red: 0.09, green: 0.075, blue: 0.039)
    static let tongue = Color(red: 1, green: 0.486, blue: 0.612)
    /// Behind white symbols.
    static let brown = Color(red: 0.4, green: 0.345, blue: 0.21)

    static var isLight: Bool { PhoneLink.shared.state.isLight == true }
    /// Behind the lists of episodes.
    static var feed: Color { isLight ? sun : .black }
    /// Behind every other page.
    static var paper: Color { isLight ? Color(red: 1, green: 0.984, blue: 0.937) : .black }
    static var bubble: Color { isLight ? .white : Color(red: 0.26, green: 0.224, blue: 0.133) }
    static var track: Color { isLight ? Color(red: 0.937, green: 0.89, blue: 0.737) : brown }
    /// Titles, symbols and the round buttons.
    static var accent: Color { isLight ? ink : sun }
    static var onAccent: Color { isLight ? sun : ink }
}

@MainActor extension View {
    /// The colours of text and symbols. The watch itself is always dark.
    func followsPhone() -> some View { environment(\.colorScheme, Theme.isLight ? .light : .dark) }

    func page(_ color: Color) -> some View {
        containerBackground(color, for: .navigation)
    }

    /// The title of a page, readable on its background.
    func pageTitle(_ title: String) -> some View {
        navigationTitle { Text(title).foregroundStyle(Theme.isLight ? Theme.ink : Theme.sun) }
    }
}

/// Behind the clock, which is always white and has a place of its own in the corner. It lies on the navigation stack,
/// not on the pages, so that it stays still when they slide.
struct ClockCorner: View {
    static let isSmall = WKInterfaceDevice.current().screenBounds.height < 220
    /// The space it takes in the feed. The corner itself ends above the title that other pages have below the clock.
    static let size = isSmall ? CGSize(width: 62, height: 30) : CGSize(width: 74, height: 42)

    var body: some View {
        UnevenRoundedRectangle(bottomLeadingRadius: 14, style: .continuous)
            .fill(Theme.isLight ? Theme.ink : .black)
            .frame(width: Self.size.width, height: Self.size.height - (Self.isSmall ? 4 : 5))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension Font {
    static func yap(_ style: Font.TextStyle, _ weight: Font.Weight = .medium) -> Font {
        let size: CGFloat = switch style {
        case .title3: 19
        case .headline: 17
        case .body: 16
        case .footnote: 13
        default: 12
        }
        return .custom("Gabarito", size: size, relativeTo: style).weight(weight)
    }
}

/// A time to jump to.
struct TimePill: View {
    let time: TimeInterval

    var body: some View {
        Text(TimeText.clock(time)).font(.yap(.caption, .heavy)).monospacedDigit().foregroundStyle(Theme.ink)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Theme.sun, in: .capsule)
    }
}

struct Bar: View {
    let part: Double
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { area in
            Capsule().fill(Theme.track).overlay(alignment: .leading) {
                Capsule().fill(Theme.tongue).frame(width: max(height, area.size.width * min(max(part, 0), 1)))
            }
        }
        .frame(height: height)
    }
}

/// The podcast's picture. Kept small, because the originals can be too large for the watch's memory.
struct Artwork: View {
    let url: URL?
    let size: CGFloat
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                Theme.track.overlay { Image(systemName: "headphones").font(.system(size: size * 0.45)).foregroundStyle(.secondary) }
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size / 6))
        .accessibilityHidden(true)
        .task(id: url) { image = await ArtworkCache.shared.image(for: url) }
    }
}

actor ArtworkCache {
    static let shared = ArtworkCache()
    private let images: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 6 * 1024 * 1024
        return cache
    }()
    private var loads: [String: Task<CGImage?, Never>] = [:]

    func image(for url: URL?, pixels: Int = 160) async -> CGImage? {
        guard let url else { return nil }
        let key = "\(pixels) \(url.absoluteString)"
        if let image = images.object(forKey: key as NSString) { return image }
        // Many episodes share one picture, so it is fetched once.
        let load = loads[key] ?? Task { await Self.load(url, pixels) }
        loads[key] = load
        let image = await load.value
        if loads[key] == load { loads[key] = nil }
        if let image { images.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height) }
        return image
    }

    private static func load(_ url: URL, _ pixels: Int) async -> CGImage? {
        let name = Data(url.absoluteString.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_").suffix(120)
        let file = URL.cachesDirectory.appending(path: pixels == 160 ? "artwork-\(name)" : "artwork\(pixels)-\(name)")
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
                       kCGImageSourceShouldCacheImmediately: true, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
        if let source = CGImageSourceCreateWithURL(file as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, options) { return image }
        guard let (download, _) = try? await URLSession.shared.download(from: url),
              let source = CGImageSourceCreateWithURL(download as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        try? FileManager.default.removeItem(at: download)
        if let target = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(target, image, nil)
            CGImageDestinationFinalize(target)
        }
        return image
    }
}
