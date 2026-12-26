import Foundation

/// Newest first, but an episode of a favourite counts as `favoriteBoost` newer than it is.
/// Favourites come out on top without old favourite episodes burying everything else.
public enum FeedRanking {
    public static let favoriteBoost: TimeInterval = 3 * 24 * 60 * 60

    public static func sorted<Item>(_ items: [Item], published: (Item) -> Date, isFavorite: (Item) -> Bool) -> [Item] {
        items
            .map { (item: $0, rank: published($0).addingTimeInterval(isFavorite($0) ? favoriteBoost : 0)) }
            .sorted { $0.rank > $1.rank }
            .map(\.item)
    }
}
