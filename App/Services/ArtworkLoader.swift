import CoreGraphics
import Foundation
import ImageIO
import YapstractCore

/// Downloads can overlap, but decode only one cover at a time, away from the UI.
actor ArtworkLoader {
    static let shared = ArtworkLoader()

    func load(_ request: ArtworkRequest) async -> (image: CGImage, cost: Int)? {
        guard !Task.isCancelled,
              let (data, response) = try? await URLSession.shared.data(from: request.url),
              !Task.isCancelled else { return nil }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }

        // Ask Image I/O for the pixels the screen needs, without decoding a full-size
        // cover first or leaving the decode to the first frame that displays it.
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        let thumbnail = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                         kCGImageSourceThumbnailMaxPixelSize: request.pixels,
                         kCGImageSourceCreateThumbnailWithTransform: true,
                         kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnail) else { return nil }
        return (image, image.bytesPerRow * image.height)
    }
}
