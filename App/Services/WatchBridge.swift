import Foundation
import YapstractCore
import SwiftData
import WatchConnectivity

/// Sends the feed with summaries to the watch and carries out what the watch asks for.
final class WatchBridge: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchBridge()
    @MainActor private var pending: Task<Void, Never>?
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
        let state = WatchState(items: episodes.map(Self.item), nowPlaying: Player.shared.episode.map(Self.item),
                               isPlaying: Player.shared.isPlaying, rate: Player.shared.rate,
                               queue: queue, saved: saved,
                               savedCount: try? Library.shared.context.fetchCount(FetchDescriptor<Episode>(predicate: #Predicate { $0.isSaved })),
                               isLight: isLight)
        do {
            let data = try await Self.encode(state)
            guard !Task.isCancelled, session.activationState == .activated else { return }
            try session.updateApplicationContext(["state": data])
        } catch {
            print("Watch update failed: \(error)")
        }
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
                               longText: summary?.details)
    }

    /// For the podcast's page on the watch.
    @MainActor private static func latestEpisodes(ofPodcastWith id: String) async -> Data {
        let episodes = (Library.shared.episode(id: id)?.podcast?.episodes ?? []).filter { !$0.isPlayed && !$0.isHidden }
            .sorted { $0.published > $1.published }.prefix(20)
        return (try? await encode(WatchState(items: episodes.map(item)))) ?? Data()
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
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in update() }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    func sessionWatchStateDidChange(_ session: WCSession) { Task { @MainActor in update() } }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in
            if let id = message["podcastOf"] as? String {
                replyHandler(["state": await Self.latestEpisodes(ofPodcastWith: id)])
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

    @MainActor private func receive(_ message: [String: Any]) {
        guard let data = message["command"] as? Data,
              let command = try? JSONDecoder().decode(WatchCommand.self, from: data) else { return }
        perform(command)
    }
}
