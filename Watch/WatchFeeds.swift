import Foundation
import Observation
import YapstractCore

/// Looks for new episodes from the watch itself when the iPhone is away. What it finds is shown until the iPhone has it too.
@MainActor @Observable
final class WatchFeeds {
    static let shared = WatchFeeds()

    private struct Stored: Codable {
        var feeds: [PodcastFeed] = []
        var found: [WatchState.Item] = []
        /// Found here and played, so not to be found again.
        var finished: [String] = []
        var checked: Date?
    }

    private var stored: Stored
    var found: [WatchState.Item] { stored.found }
    var hasFeeds: Bool { !stored.feeds.isEmpty }
    @ObservationIgnored private var running: Task<Bool, Never>?

    private static let file: URL = {
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        return .applicationSupportDirectory.appending(path: "feeds.json")
    }()

    private init() {
        stored = (try? JSONDecoder().decode(Stored.self, from: Data(contentsOf: Self.file))) ?? Stored()
    }

    /// The subscriptions from the iPhone.
    func update(_ feeds: [PodcastFeed]) {
        stored.feeds = feeds
        let old = stored.found.filter { !PodcastFeed.isNew($0, among: feeds) }.map(\.id)
        stored.found.removeAll { old.contains($0.id) }
        save()
    }

    func finish(_ id: String) {
        guard stored.found.contains(where: { $0.id == id }) else { return }
        stored.found.removeAll { $0.id == id }
        stored.finished = (stored.finished + [id]).suffix(100)
        save()
    }

    /// Once an hour at most, when the app is opened.
    func refreshIfOld() async {
        guard Date.now.timeIntervalSince(stored.checked ?? .distantPast) > 3600 else { return }
        _ = await refresh()
    }

    /// False when none of the feeds could be read.
    func refresh() async -> Bool {
        if let running { return await running.value }
        let task = Task { await check() }
        running = task
        defer { running = nil }
        return await task.value
    }

    private func check() async -> Bool {
        var succeeded = false
        await withTaskGroup(of: [WatchState.Item]?.self) { group in
            var waiting = stored.feeds[...]
            func startNext() {
                guard let feed = waiting.popFirst() else { return }
                group.addTask { await Self.check(feed) }
            }
            for _ in 0..<4 { startNext() }
            while let new = await group.next() {
                if let new {
                    succeeded = true
                    // The iPhone can have sent its own version in the meantime.
                    let known = Set(stored.found.map(\.id) + stored.finished)
                    stored.found += new.filter { !known.contains($0.id) && PodcastFeed.isNew($0, among: stored.feeds) }
                }
                startNext()
            }
        }
        if succeeded { stored.checked = .now }
        save()
        PhoneLink.shared.showFound()
        return succeeded
    }

    /// Nil when the feed cannot be read. Keeps the show notes and the podcast's own chapters for the episode's page.
    @concurrent private nonisolated static func check(_ feed: PodcastFeed) async -> [WatchState.Item]? {
        let request = URLRequest(url: feed.url, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 15)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
              let parsed = try? FeedParser.parse(data, limit: 5) else { return nil }
        let new = feed.new(in: parsed)
        for (item, episode) in new where PhoneLink.shared.storedExtras(of: item.id) == nil {
            var chapters = episode.chapters
            if chapters.isEmpty, let url = episode.chaptersURL, let (data, _) = try? await URLSession.shared.data(from: url) {
                chapters = (try? Chapter.fromJSON(data)) ?? []
            }
            if chapters.isEmpty { chapters = Chapter.fromNotes(episode.notes) }
            PhoneLink.store(EpisodeExtras(notes: episode.notes, chapters: ChapterList(chapters: chapters, points: [], prefersPodcast: true)), of: item.id)
        }
        return new.map(\.item)
    }

    private func save() {
        do { try JSONEncoder().encode(stored).write(to: Self.file, options: .atomic) } catch { print("Saving the feeds failed: \(error)") }
    }
}
