import CryptoKit
import Foundation
import Observation
import YapstractCore
import WatchConnectivity

/// Receives the feed from the iPhone and sends progress and changes to the queue back.
@Observable
final class PhoneLink: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = PhoneLink()

    @MainActor private(set) var state = WatchState()
    /// Played on this watch since the app started.
    @MainActor private(set) var finished: Set<String> = []

    /// The episodes whose summary was asked for here, until the iPhone has started on them.
    @MainActor private(set) var asked: Set<String> = []

    override init() {
        super.init()
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Two devices should not play at once. Says nothing when the iPhone is away.
    @MainActor func pausePhone() {
        guard state.isPlaying, let data = try? JSONEncoder().encode(WatchCommand.pause) else { return }
        WCSession.default.sendMessage(["command": data], replyHandler: { _ in }) { _ in }
    }

    /// Queued by the system, so it arrives even if the iPhone is out of reach now. Only the latest per episode counts.
    @MainActor func report(_ command: WatchCommand, for id: String) {
        guard let data = try? JSONEncoder().encode(command) else { return }
        var heard = heard
        if case .progress(_, let position) = command {
            heard[id] = position
            finished.remove(id)
        } else {
            heard[id] = nil
            finished.insert(id)
            WatchFeeds.shared.finish(id)
        }
        self.heard = heard
        state.apply(command)
        transfer(data, replacing: id)
    }

    @MainActor func isQueued(_ id: String) -> Bool { state.queue?.contains { $0.id == id } == true }

    @MainActor func setQueued(_ isQueued: Bool, _ item: WatchState.Item) {
        change(isQueued ? .queue(id: item.id) : .unqueue(id: item.id), item, replacing: "queue " + item.id)
    }

    @MainActor func isSaved(_ id: String) -> Bool { state.saved?.contains { $0.id == id } == true }

    @MainActor func setSaved(_ isSaved: Bool, _ item: WatchState.Item) {
        change(isSaved ? .save(id: item.id) : .unsave(id: item.id), item, replacing: "saved " + item.id)
    }

    /// The podcast that the episode is from.
    @MainActor func setFavourite(_ isFavourite: Bool, _ item: WatchState.Item) {
        change(isFavourite ? .favourite(id: item.id) : .unfavourite(id: item.id), item, replacing: "favourite " + item.podcast)
    }

    /// A message wakes the iPhone at once. When it is away, the system brings it the request later.
    @MainActor func summarize(_ id: String) {
        guard let data = try? JSONEncoder().encode(WatchCommand.summarize(id: id)) else { return }
        asked.insert(id)
        WCSession.default.sendMessage(["command": data], replyHandler: { _ in }) { _ in
            self.transfer(data, replacing: "summary " + id)
        }
    }

    @MainActor private func change(_ command: WatchCommand, _ item: WatchState.Item, replacing key: String) {
        guard let data = try? JSONEncoder().encode(command) else { return }
        state.apply(command, to: item)
        transfer(data, replacing: key)
    }

    /// The part of the iPhone's answer with this name, or nil when it is away.
    private nonisolated func ask(_ message: [String: Any], for key: String) async -> Data? {
        await withCheckedContinuation { answer in
            WCSession.default.sendMessage(message) { answer.resume(returning: $0[key] as? Data) }
                errorHandler: { _ in answer.resume(returning: nil) }
        }
    }

    /// Lets the iPhone look for new episodes, or the watch itself when it is away. False when neither could.
    nonisolated func refresh() async -> Bool {
        guard let data = await ask(["refresh": true], for: "state"), !data.isEmpty else { return await WatchFeeds.shared.refresh() }
        receive(["state": data])
        return true
    }

    /// Show notes and chapters as the watch last got them, which also works without the iPhone.
    nonisolated func storedExtras(of id: String) -> EpisodeExtras? {
        (try? Data(contentsOf: Self.extrasFile(id))).flatMap { try? JSONDecoder().decode(EpisodeExtras.self, from: $0) }
    }

    /// Show notes and chapters from the iPhone, kept for later. Nil when it is away.
    @discardableResult
    nonisolated func loadExtras(of id: String) async -> EpisodeExtras? {
        guard let data = await ask(["extrasOf": id], for: "extras"),
              let extras = try? JSONDecoder().decode(EpisodeExtras.self, from: data) else { return nil }
        try? data.write(to: Self.extrasFile(id), options: .atomic)
        return extras
    }

    nonisolated static func store(_ extras: EpisodeExtras, of id: String) {
        try? JSONEncoder().encode(extras).write(to: extrasFile(id), options: .atomic)
    }

    /// Adds what the watch has found itself to the feed.
    @MainActor func showFound() { state.add(WatchFeeds.shared.found) }

    private nonisolated static func extrasFile(_ id: String) -> URL {
        let name = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        return URL.cachesDirectory.appending(path: "extras-\(name)")
    }

    /// The podcast's latest episodes from the iPhone, or nil when it is away.
    nonisolated func episodes(ofPodcastWith id: String) async -> [WatchState.Item]? {
        await ask(["podcastOf": id], for: "state").flatMap { try? JSONDecoder().decode(WatchState.self, from: $0) }?.items
    }

    /// A newer report takes the place of an older one with the same key that has not left the watch yet.
    private func transfer(_ data: Data, replacing key: String) {
        WCSession.default.outstandingUserInfoTransfers.filter { $0.userInfo["id"] as? String == key }.forEach { $0.cancel() }
        WCSession.default.transferUserInfo(["id": key, "command": data])
    }

    /// The positions reached on this watch that the iPhone may not know yet, by episode.
    private var heard: [String: TimeInterval] {
        get { UserDefaults.standard.dictionary(forKey: "positions") as? [String: TimeInterval] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "positions") }
    }

    /// Where the iPhone has got to, unless the watch has gone further since.
    @MainActor func phonePosition(of id: String) -> TimeInterval? { heard[id] == nil ? state.item(id)?.position : nil }

    /// Prefers what was heard here, until the iPhone has sent a newer state.
    @MainActor func position(of item: WatchState.Item) -> TimeInterval {
        let current = state.item(item.id) ?? WatchDownloads.shared.download(of: item.id)?.item ?? item
        return heard[item.id] ?? current.position ?? 0
    }

    private func receive(_ context: [String: Any]) {
        guard let data = context["state"] as? Data, let new = try? JSONDecoder().decode(WatchState.self, from: data) else { return }
        // Changes made here that the iPhone had not seen when it sent this.
        let waiting = WCSession.default.outstandingUserInfoTransfers.compactMap { $0.userInfo["command"] as? Data }
            .compactMap { try? JSONDecoder().decode(WatchCommand.self, from: $0) }
        Task { @MainActor in
            if new.isPlaying, !state.isPlaying { WatchPlayer.shared.pause() }
            state = new
            asked = asked.filter { new.item($0).map { $0.canSummarize == true } ?? true }
            state.add(WatchFeeds.shared.found)
            waiting.forEach { state.apply($0) }
            WatchPlayer.shared.followPhone()
            WatchDownloads.shared.update(from: new)
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        // The last state the iPhone sent is still there after a restart.
        receive(session.receivedApplicationContext)
    }

    /// The subscriptions, sent when they change.
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let data = userInfo["feeds"] as? Data, let feeds = try? JSONDecoder().decode([PodcastFeed].self, from: data) else { return }
        Task { @MainActor in WatchFeeds.shared.update(feeds) }
    }

    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        // While reports are still queued, the iPhone does not know the latest position.
        if session.outstandingUserInfoTransfers.isEmpty { heard = [:] }
        receive(context)
    }
}
