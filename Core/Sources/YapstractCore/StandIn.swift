import Foundation

/// Some podcasts first publish a short teaser, such as "hear it in our app", and later put the real episode in its place:
/// a new item with the same date, while the teaser is gone from the feed.
public enum StandIn {
    public struct Known: Sendable {
        var guid: String
        var published: Date
        var duration: TimeInterval?

        public init(guid: String, published: Date, duration: TimeInterval?) {
            self.guid = guid
            self.published = published
            self.duration = duration
        }
    }

    /// The guid of the real episode by the guid of its teaser, for the teasers in the library.
    public static func replaced(_ known: [Known], in feed: ParsedFeed) -> [String: String] {
        let current = Set(feed.episodes.map(\.guid))
        // Feeds often leave out their oldest episodes, which nothing has replaced.
        guard let oldest = feed.episodes.compactMap(\.published).min() else { return [:] }
        let gone = known.filter { !current.contains($0.guid) && $0.published > oldest }
        guard !gone.isEmpty else { return [:] }
        let byDate = Dictionary(grouping: feed.episodes) { $0.published }
        var result: [String: String] = [:]
        for teaser in gone {
            // Much shorter, so an episode that has only got a new guid is not taken for a teaser.
            guard let length = teaser.duration,
                  let real = byDate[teaser.published]?.max(by: { ($0.duration ?? 0) < ($1.duration ?? 0) }),
                  length < (real.duration ?? 0) / 4 else { continue }
            result[teaser.guid] = real.guid
        }
        return result
    }
}
