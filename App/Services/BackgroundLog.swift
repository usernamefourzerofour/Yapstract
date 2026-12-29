import Foundation
import Observation

/// What the app has done in the background, for Settings > Debug: iOS alone decides when it may, so it has to be seen on a phone.
@MainActor @Observable
final class BackgroundLog {
    static let shared = BackgroundLog()

    struct Entry: Codable, Identifiable {
        var id = UUID()
        var date = Date.now
        var text: String
    }

    /// Newest first.
    private(set) var entries: [Entry]
    private static let key = "backgroundLog"

    private init() {
        entries = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    func add(_ text: String) {
        entries = Array(([Entry(text: text)] + entries).prefix(100))
        UserDefaults.standard.set(try? JSONEncoder().encode(entries), forKey: Self.key)
    }
}
