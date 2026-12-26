import CryptoKit
import Foundation
import Observation

/// An optional copy of the subscriptions in the user's own iCloud. Off until the user turns it on.
/// Each podcast has its own key, so a new phone with an empty library cannot overwrite the copy.
@MainActor @Observable
final class CloudBackup {
    static let shared = CloudBackup()

    struct Show: Codable, Equatable {
        var title: String
        var feedURL: URL
        var isFavorite: Bool
    }

    var isOn = UserDefaults.standard.bool(forKey: "backsUpToCloud") {
        didSet {
            UserDefaults.standard.set(isOn, forKey: "backsUpToCloud")
            update()
        }
    }

    private(set) var shows: [Show] = []

    @ObservationIgnored private let store = NSUbiquitousKeyValueStore.default
    private static let prefix = "podcast."

    private init() {
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main) { _ in
            MainActor.assumeIsolated { CloudBackup.shared.read() }
        }
    }

    private static func key(_ url: URL) -> String {
        prefix + SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// Asks iCloud for the latest and reads what is there.
    func read() {
        store.synchronize()
        shows = store.dictionaryRepresentation.filter { $0.key.hasPrefix(Self.prefix) }
            .compactMap { ($0.value as? Data).flatMap { try? JSONDecoder().decode(Show.self, from: $0) } }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Adds and updates the podcasts in the library. Others in the copy stay until the user removes them.
    func update() {
        guard isOn else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for podcast in Library.shared.allPodcasts() {
            let show = Show(title: podcast.title, feedURL: podcast.feedURL, isFavorite: podcast.isFavorite)
            let key = Self.key(podcast.feedURL)
            guard let data = try? encoder.encode(show), store.data(forKey: key) != data else { continue }
            store.set(data, forKey: key)
        }
    }

    func remove(_ url: URL) {
        guard isOn else { return }
        store.removeObject(forKey: Self.key(url))
    }

    func deleteAll() {
        isOn = false
        for key in store.dictionaryRepresentation.keys where key.hasPrefix(Self.prefix) { store.removeObject(forKey: key) }
        read()
    }
}
