import Foundation
import Synchronization
import Testing
import YapstractCore

@MainActor @Suite struct ArtworkCacheTests {
    private final class Picture: Sendable {}
    private let cover = ArtworkRequest(url: URL(string: "https://example.com/a.jpg")!, pixels: 168)

    @Test func cachesByURLAndSize() async throws {
        let cache = ArtworkCache<Picture> { _ in (Picture(), 1) }
        let image = try #require(await cache.image(for: cover))
        #expect(cache.cachedImage(for: cover) === image)
        #expect(await cache.image(for: cover) === image)
        #expect(cache.cachedImage(for: ArtworkRequest(url: cover.url, pixels: 708)) == nil)
        #expect(cache.cachedImage(for: ArtworkRequest(url: URL(string: "https://example.com/b.jpg")!, pixels: 168)) == nil)
    }

    @Test func retriesAfterFailure() async {
        let attempts = Mutex(0)
        let cache = ArtworkCache<Picture> { _ in
            let first = attempts.withLock { count in count += 1; return count == 1 }
            return first ? nil : (Picture(), 1)
        }
        #expect(await cache.image(for: cover) == nil)
        #expect(await cache.image(for: cover) != nil)
    }

    @Test(arguments: [false, true]) func sharesOneLoadEvenIfARowDisappears(cancelFirst: Bool) async throws {
        let attempts = Mutex(0)
        let cache = ArtworkCache<Picture> { _ in
            attempts.withLock { $0 += 1 }
            return (Picture(), 1)
        }
        // Both readers join before the main actor yields to the load.
        let first = Task.immediate { await cache.image(for: cover) }
        let second = Task.immediate { await cache.image(for: cover) }
        if cancelFirst { first.cancel() }
        let image = try #require(await second.value)
        #expect(await first.value === (cancelFirst ? nil : image))
        #expect(attempts.withLock { $0 } == 1)
        #expect(cache.cachedImage(for: cover) === image)
    }

    @Test func cancelsLoadWhenLastReaderLeaves() async {
        let cache = ArtworkCache<Picture> { _ in
            let deadline = ContinuousClock.now + .seconds(2)
            while !Task.isCancelled, ContinuousClock.now < deadline { await Task.yield() }
            #expect(Task.isCancelled)
            // Even if a cancelled loader returns a picture, it must not enter the cache.
            return (Picture(), 1)
        }
        let reader = Task.immediate { await cache.image(for: cover) }
        reader.cancel()
        #expect(await reader.value == nil)
        #expect(cache.cachedImage(for: cover) == nil)
    }
}
