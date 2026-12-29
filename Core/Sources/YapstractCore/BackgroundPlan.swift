import Foundation

/// Rules for the work the app does by itself, mostly while the user is away.
public enum BackgroundPlan {
    /// When to try again after something has failed for the `failures`th time. Nil when it is time to give up.
    public static func retry(after failures: Int, from now: Date) -> Date? {
        guard (1...5).contains(failures) else { return nil }
        return now.addingTimeInterval(Double(failures) * 30 * 60)
    }

    /// The ones that were checked longest ago first: iOS often stops a check before it has come through them all.
    public static func checkOrder<Item>(_ items: [Item], checked: (Item) -> Date?) -> [Item] {
        items.enumerated().map { (item: $0.element, date: checked($0.element) ?? .distantPast, index: $0.offset) }
            .sorted { ($0.date, $0.index) < ($1.date, $1.index) }.map(\.item)
    }
}
