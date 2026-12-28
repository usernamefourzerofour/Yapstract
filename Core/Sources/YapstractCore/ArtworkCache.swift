import Foundation

public struct ArtworkRequest: Hashable, Sendable {
    public let url: URL
    public let pixels: Int

    public init(url: URL, pixels: Int) {
        self.url = url
        self.pixels = pixels
    }

    fileprivate var key: NSString { "\(pixels):\(url.absoluteString)" as NSString }
}

/// Keep decoded covers within a memory budget. Only the bookkeeping runs on the main actor,
/// so a row can use a cached image on its first frame.
@MainActor public final class ArtworkCache<Picture: AnyObject & Sendable> {
    public typealias Loader = @Sendable (ArtworkRequest) async -> (image: Picture, cost: Int)?
    private let load: Loader
    private let images = NSCache<NSString, Picture>()
    private var loads: [ArtworkRequest: (task: Task<Picture?, Never>, readers: Int)] = [:]

    public init(load: @escaping Loader) {
        self.load = load
        images.totalCostLimit = 24 * 1024 * 1024
    }

    public func cachedImage(for request: ArtworkRequest) -> Picture? {
        images.object(forKey: request.key)
    }

    public func image(for request: ArtworkRequest) async -> Picture? {
        guard !Task.isCancelled else { return nil }
        if let cached = cachedImage(for: request) { return cached }

        let task: Task<Picture?, Never>
        if let active = loads[request] {
            task = active.task
            loads[request]?.readers += 1
        } else {
            task = Task {
                guard let result = await load(request), !Task.isCancelled else { return nil }
                images.setObject(result.image, forKey: request.key, cost: result.cost)
                return result.image
            }
            loads[request] = (task, 1)
        }

        // Several episodes may be waiting for the same cover. Stop the transfer only
        // when the last one scrolls away. A new row may already have started a retry.
        return await withTaskCancellationHandler {
            let image = await task.value
            if loads[request]?.task == task { loads[request] = nil }
            return Task.isCancelled ? nil : image
        } onCancel: {
            Task { @MainActor in
                guard self.loads[request]?.task == task else { return }
                self.loads[request]?.readers -= 1
                if self.loads[request]?.readers == 0 {
                    self.loads[request] = nil
                    task.cancel()
                }
            }
        }
    }
}
