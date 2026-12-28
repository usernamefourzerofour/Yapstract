import ImageIO
import SwiftUI
import YapstractCore

/// The iPhone app's look in the dark, in sizes for the watch. The bubbles are lighter, to stand out on its black.
enum Theme {
    static let sun = Color(red: 1, green: 0.788, blue: 0.122)
    static let ink = Color(red: 0.09, green: 0.075, blue: 0.039)
    static let tongue = Color(red: 1, green: 0.486, blue: 0.612)
    static let bubble = Color(red: 0.26, green: 0.224, blue: 0.133)
    static let track = Color(red: 0.4, green: 0.345, blue: 0.21)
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

private actor ArtworkCache {
    static let shared = ArtworkCache()
    private var images: [URL: CGImage] = [:]
    private var loads: [URL: Task<CGImage?, Never>] = [:]

    func image(for url: URL?) async -> CGImage? {
        guard let url else { return nil }
        if let image = images[url] { return image }
        // Many episodes share one picture, so it is fetched once.
        let load = loads[url] ?? Task { await Self.load(url) }
        loads[url] = load
        let image = await load.value
        loads[url] = nil
        images[url] = image
        return image
    }

    private static func load(_ url: URL) async -> CGImage? {
        let name = Data(url.absoluteString.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_").suffix(120)
        let file = URL.cachesDirectory.appending(path: "artwork-\(name)")
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 160,
                       kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
        if let source = CGImageSourceCreateWithURL(file as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) { return image }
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
