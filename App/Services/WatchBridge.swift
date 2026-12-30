import Foundation
import YapstractCore
import SwiftData
import UIKit
import WatchConnectivity

/// Sends the feed with summaries to the watch and carries out what the watch asks for.
final class WatchBridge: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchBridge()
    @MainActor private var pending: Task<Void, Never>?
    @MainActor private var pendingFeeds: Task<Void, Never>?
    /// What the watch did with episodes that it found before this app did.
    @MainActor private var early = (UserDefaults.standard.array(forKey: "earlyCommands") as? [Data]) ?? [] {
        didSet { UserDefaults.standard.set(early, forKey: "earlyCommands") }
    }
    /// Nil until the app has been on the screen.
    @MainActor var isLight = UserDefaults.standard.object(forKey: "isLight") as? Bool {
        didSet {
            guard isLight != oldValue else { return }
            UserDefaults.standard.set(isLight, forKey: "isLight")
            update()
        }
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Called on every change; collects changes that come close together.
    @MainActor func update() {
        guard WCSession.isSupported() else { return }
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await send()
        }
    }

    @MainActor private func send() async {
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        do {
            let data = try await Self.encode(Self.state())
            guard !Task.isCancelled, session.activationState == .activated else { return }
            try session.updateApplicationContext(["state": data])
        } catch {
            print("Watch update failed: \(error)")
        }
    }

    /// The subscriptions, so the watch can look for new episodes itself. Called when they or their newest episodes may have changed.
    @MainActor func updateFeeds() {
        guard WCSession.isSupported() else { return }
        pendingFeeds?.cancel()
        pendingFeeds = Task {
            try? await Task.sleep(for: .seconds(1))
            let session = WCSession.default
            guard !Task.isCancelled, session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
                  let data = await Self.feeds(in: Library.shared.container), !Task.isCancelled else { return }
            // Kept by watch, as a new one or a new installation has none.
            let key = "sentFeeds " + (session.watchDirectoryURL?.path() ?? "")
            guard UserDefaults.standard.data(forKey: key) != data else { return }
            session.outstandingUserInfoTransfers.filter { $0.userInfo["feeds"] != nil }.forEach { $0.cancel() }
            session.transferUserInfo(["feeds": data])
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    @concurrent nonisolated private static func feeds(in container: ModelContainer) async -> Data? {
        let context = ModelContext(container)
        guard let podcasts = try? context.fetch(FetchDescriptor<Podcast>()) else { return nil }
        let feeds = podcasts.map { podcast in
            let id = podcast.persistentModelID
            var newest = FetchDescriptor<Episode>(predicate: #Predicate { $0.podcast?.persistentModelID == id },
                                                  sortBy: [SortDescriptor(\.published, order: .reverse)])
            newest.fetchLimit = 1
            return PodcastFeed(url: podcast.feedURL, isFavorite: podcast.isFavorite, latest: (try? context.fetch(newest))?.first?.published)
        }
        return try? PodcastFeed.encoded(feeds.sorted { ($0.isFavorite ? 0 : 1, $0.url.absoluteString) < ($1.isFavorite ? 0 : 1, $1.url.absoluteString) })
    }

    @MainActor private static func state() -> WatchState {
        var descriptor = FetchDescriptor<Episode>(predicate: #Predicate { !$0.isPlayed && !$0.isHidden },
                                                  sortBy: [SortDescriptor(\.published, order: .reverse)])
        descriptor.fetchLimit = 100
        let episodes = Library.ranked((try? Library.shared.context.fetch(descriptor)) ?? []).prefix(25)
        var sent = Set(episodes.map(\.id))
        func items(_ episodes: some Sequence<Episode>) -> [WatchState.Item] {
            episodes.map { episode in
                var item = Self.item(episode)
                // Each summary is sent once; more would take up the little space there is.
                if !sent.insert(episode.id).inserted { (item.overview, item.longText, item.keyPoints) = (nil, nil, []) }
                return item
            }
        }
        let queue = items(Library.shared.queue.prefix(30))
        var savedDescriptor = FetchDescriptor<Episode>(predicate: #Predicate { $0.isSaved }, sortBy: [SortDescriptor(\.published, order: .reverse)])
        savedDescriptor.fetchLimit = 20
        let saved = items((try? Library.shared.context.fetch(savedDescriptor)) ?? [])
        return WatchState(items: episodes.map(Self.item), nowPlaying: Player.shared.episode.map(Self.item),
                          isPlaying: Player.shared.isPlaying, rate: Player.shared.rate,
                          queue: queue, saved: saved,
                          savedCount: try? Library.shared.context.fetchCount(FetchDescriptor<Episode>(predicate: #Predicate { $0.isSaved })),
                          isLight: shared.isLight)
    }

    @concurrent private static func encode(_ state: WatchState) async throws -> Data {
        try state.encoded()
    }

    @MainActor private static func item(_ episode: Episode) -> WatchState.Item {
        let summary = episode.summary
        // The watch follows the choice of chapters made on the iPhone.
        let hidesPoints = summary != nil && Library.shared.timestamps == .podcast && !episode.chapters.isEmpty
        let points = hidesPoints ? [] : summary?.keyPoints ?? []
        return WatchState.Item(id: episode.id, title: episode.title, podcast: episode.podcast?.title ?? "",
                               status: episode.statusText, overview: summary?.overview, keyPoints: points,
                               audioURL: episode.audioURL, position: episode.position, artworkURL: episode.podcast?.artworkURL,
                               published: episode.published, duration: episode.duration, isFavorite: episode.podcast?.isFavorite,
                               longText: summary?.details, canSummarize: episode.canSummarize)
    }

    /// For the podcast's page on the watch.
    @MainActor private static func latestEpisodes(ofPodcastWith id: String) async -> Data {
        guard let podcast = Library.shared.episode(id: id)?.podcast else { return Data() }
        let episodes = podcast.episodes.filter { !$0.isPlayed && !$0.isHidden }
            .sorted { $0.published > $1.published }.prefix(20)
        return (try? await encode(WatchState(items: episodes.map(item)))) ?? Data()
    }

    /// Show notes and chapters, for an episode's page on the watch.
    @MainActor private static func extras(ofEpisodeWith id: String) async -> Data {
        guard let episode = Library.shared.episode(id: id) else { return Data() }
        await ChapterLoader.load(for: episode)
        guard !episode.isDeleted, episode.modelContext != nil else { return Data() }
        return (try? EpisodeExtras(notes: episode.notes, chapters: episode.chapterList(with: episode.chapters)).encoded()) ?? Data()
    }

    /// Looks for new episodes when the feed is pulled down on the watch, which wakes this app in the background.
    /// Answers with what there is after 20 seconds, as iOS does not keep the app awake much longer.
    @MainActor private static func refresh() async -> Data {
        let id = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(id) }
        Task { await Library.shared.refresh() }
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(500))
            if !Library.shared.isRefreshing { break }
        }
        return (try? await encode(state())) ?? Data()
    }

    /// After a check for new episodes, which may have brought the ones that the watch knew first.
    @MainActor func performEarly() {
        let waiting = early
        guard !waiting.isEmpty else { return }
        early = []
        waiting.forEach { receive(["command": $0], isEarly: true) }
    }

    @MainActor private func perform(_ command: WatchCommand) {
        switch command {
        case .pause: Player.shared.pause()
        case .progress(let id, let position):
            if let episode = Library.shared.episode(id: id) { Player.shared.adopt(position, for: episode) }
        case .finished(let id):
            if let episode = Library.shared.episode(id: id) { Player.shared.markPlayed(episode) }
        case .queue(let id):
            if let episode = Library.shared.episode(id: id), episode.queuePosition == nil { Library.shared.addToQueue(episode) }
        case .unqueue(let id):
            Library.shared.episode(id: id)?.queuePosition = nil
            Library.shared.save()
        case .save(let id), .unsave(let id):
            Library.shared.episode(id: id)?.isSaved = command == .save(id: id)
            Library.shared.save()
        case .favourite(let id), .unfavourite(let id):
            let isFavourite = command == .favourite(id: id)
            if let podcast = Library.shared.episode(id: id)?.podcast, podcast.isFavorite != isFavourite {
                Library.shared.setFavourite(isFavourite, podcast)
            }
        case .summarize(let id):
            // It may have been asked for twice, or be ready by now.
            if let episode = Library.shared.episode(id: id), episode.canSummarize { Library.shared.download(episode) }
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            update()
            updateFeeds()
        }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            update()
            updateFeeds()
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in
            if let id = message["podcastOf"] as? String {
                replyHandler(["state": await Self.latestEpisodes(ofPodcastWith: id)])
            } else if let id = message["extrasOf"] as? String {
                replyHandler(["extras": await Self.extras(ofEpisodeWith: id)])
            } else if message["refresh"] != nil {
                replyHandler(["state": await Self.refresh()])
            } else {
                receive(message)
                replyHandler([:])
            }
        }
    }

    /// Progress from the watch, queued by the system while the two were apart.
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        Task { @MainActor in receive(userInfo) }
    }

    @MainActor private func receive(_ message: [String: Any], isEarly: Bool = false) {
        guard let data = message["command"] as? Data,
              let command = try? JSONDecoder().decode(WatchCommand.self, from: data) else { return }
        if let id = command.episode, Library.shared.episode(id: id) == nil {
            guard Library.shared.allPodcasts().contains(where: { id.hasPrefix($0.feedURL.absoluteString + "|") }) else { return }
            early = (early + [data]).suffix(50)
            if !isEarly { Task { await Library.shared.refresh() } }
        } else {
            perform(command)
        }
    }
}
