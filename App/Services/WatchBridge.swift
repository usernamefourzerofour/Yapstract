import Foundation
import YapstractCore
import SwiftData
import WatchConnectivity

/// Sends the feed with summaries to the watch and carries out what the watch asks for.
final class WatchBridge: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchBridge()
    @MainActor private var pending: Task<Void, Never>?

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
            send()
        }
    }

    @MainActor private func send() {
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        var descriptor = FetchDescriptor<Episode>(predicate: #Predicate { !$0.isPlayed && !$0.isHidden },
                                                  sortBy: [SortDescriptor(\.published, order: .reverse)])
        descriptor.fetchLimit = 100
        let episodes = Library.ranked((try? Library.shared.context.fetch(descriptor)) ?? []).prefix(25)
        let sent = Set(episodes.map(\.id))
        let queue = Library.shared.queue.prefix(30).map { episode in
            var item = Self.item(episode)
            // The watch has the summary from the feed; twice would take up the little space there is.
            if sent.contains(episode.id) { (item.overview, item.keyPoints) = (nil, []) }
            return item
        }
        let state = WatchState(items: episodes.map(Self.item), nowPlaying: Player.shared.episode.map(Self.item),
                               isPlaying: Player.shared.isPlaying, rate: Player.shared.rate,
                               queue: queue)
        do {
            try session.updateApplicationContext(["state": state.encoded()])
        } catch {
            print("Watch update failed: \(error)")
        }
    }

    @MainActor private static func item(_ episode: Episode) -> WatchState.Item {
        let summary = episode.summary
        return WatchState.Item(id: episode.id, title: episode.title, podcast: episode.podcast?.title ?? "",
                               status: episode.statusText, overview: summary?.overview, keyPoints: summary?.keyPoints ?? [],
                               audioURL: episode.audioURL, position: episode.position)
    }

    @MainActor private func perform(_ command: WatchCommand) {
        switch command {
        case .play(let id, let start):
            if let episode = Library.shared.episode(id: id) { Player.shared.play(episode, at: start) }
        case .togglePlayback: Player.shared.toggle()
        case .skip(let seconds): Player.shared.skip(seconds)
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
            receive(message)
            replyHandler([:])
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
