import Foundation

/// A subscription as the watch knows it, so it can look for new episodes when the iPhone is away.
public struct PodcastFeed: Codable, Equatable, Sendable {
    public var url: URL
    public var isFavorite: Bool
    /// When the newest episode that the iPhone has was published. Only later ones are new.
    public var latest: Date?

    public init(url: URL, isFavorite: Bool, latest: Date?) {
        self.url = url
        self.isFavorite = isFavorite
        self.latest = latest
    }

    /// WatchConnectivity refuses more than about 64 KB, so the last feeds are left out if there are too many.
    public static func encoded(_ feeds: [PodcastFeed], maxBytes: Int = 60_000) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        var feeds = feeds
        while true {
            let data = try encoder.encode(feeds)
            if data.count <= maxBytes || feeds.isEmpty { return data }
            feeds.removeLast(max(1, feeds.count * (data.count - maxBytes) / data.count))
        }
    }

    /// The episodes that the iPhone did not have, newest first. Of a podcast without any, only the newest.
    public func new(in feed: ParsedFeed) -> [(item: WatchState.Item, episode: ParsedEpisode)] {
        let episodes = feed.episodes.filter { ($0.published ?? .distantPast) > (latest ?? .distantPast) }
            .sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
        return episodes.prefix(latest == nil ? 1 : 5).map { episode in
            (WatchState.Item(id: episode.id(in: url), title: episode.title, podcast: feed.title.isEmpty ? url.host() ?? "" : feed.title,
                             status: "Yapstracts when your iPhone is nearby", overview: nil, keyPoints: [], audioURL: episode.audioURL,
                             artworkURL: feed.artworkURL, published: episode.published, duration: episode.duration, isFavorite: isFavorite,
                             canSummarize: true), episode)
        }
    }

    /// Whether the iPhone still lacks this episode. False when the podcast is gone.
    public static func isNew(_ item: WatchState.Item, among feeds: [PodcastFeed]) -> Bool {
        guard let feed = feeds.first(where: { item.id.hasPrefix($0.url.absoluteString + "|") }) else { return false }
        return (item.published ?? .distantPast) > (feed.latest ?? .distantPast)
    }
}

extension WatchState {
    /// Adds episodes that the watch has found itself. The iPhone's version of an episode wins.
    public mutating func add(_ found: [Item]) {
        let new = found.filter { item($0.id) == nil }
        guard !new.isEmpty else { return }
        items = FeedRanking.sorted(items + new, published: { $0.published ?? .distantPast }, isFavorite: { $0.isFavorite == true })
    }
}
