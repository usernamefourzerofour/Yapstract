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
        var descriptor = FetchDescriptor<Episode>(predicate: #Predicate { !$0.isPlayed },
                                                  sortBy: [SortDescriptor(\.published, order: .reverse)])
        descriptor.fetchLimit = 100
        let episodes = Library.ranked((try? Library.shared.context.fetch(descriptor)) ?? []).prefix(25)
        let state = WatchState(items: episodes.map(Self.item), nowPlaying: Player.shared.episode.map(Self.item),
                               isPlaying: Player.shared.isPlaying)
        do {
            try session.updateApplicationContext(["state": state.encoded()])
        } catch {
            print("Watch update failed: \(error)")
        }
    }

    @MainActor private static func item(_ episode: Episode) -> WatchState.Item {
        let summary = episode.summary
        return WatchState.Item(id: episode.id, title: episode.title, podcast: episode.podcast?.title ?? "",
                               status: episode.statusText, overview: summary?.overview, keyPoints: summary?.keyPoints ?? [])
    }

    @MainActor private func perform(_ command: WatchCommand) {
        switch command {
        case .play(let id, let start):
            if let episode = Library.shared.episode(id: id) { Player.shared.play(episode, at: start) }
        case .togglePlayback: Player.shared.toggle()
        case .skip(let seconds): Player.shared.skip(seconds)
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in update() }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    func sessionWatchStateDidChange(_ session: WCSession) { Task { @MainActor in update() } }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        let command = (message["command"] as? Data).flatMap { try? JSONDecoder().decode(WatchCommand.self, from: $0) }
        Task { @MainActor in
            if let command { perform(command) }
            replyHandler([:])
        }
    }
}
