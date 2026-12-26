import Foundation
import Observation
import YapstractCore
import WatchConnectivity

/// Receives the feed from the iPhone and sends playback commands and progress back.
@Observable
final class PhoneLink: NSObject, WCSessionDelegate, @unchecked Sendable {
    @MainActor static let shared = PhoneLink()

    @MainActor private(set) var state = WatchState()
    @MainActor var isUnreachable = false

    override init() {
        super.init()
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    @MainActor func send(_ command: WatchCommand) {
        guard let data = try? JSONEncoder().encode(command) else { return }
        WCSession.default.sendMessage(["command": data], replyHandler: { _ in }) { [weak self] _ in
            Task { @MainActor in self?.isUnreachable = true }
        }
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
        if case .progress(_, let position) = command { heard[id] = position } else { heard[id] = nil }
        self.heard = heard
        state.apply(command)
        transfer(data, replacing: id)
    }

    @MainActor func isQueued(_ id: String) -> Bool { state.queue?.contains { $0.id == id } == true }

    @MainActor func setQueued(_ isQueued: Bool, id: String) {
        let command = isQueued ? WatchCommand.queue(id: id) : .unqueue(id: id)
        guard let data = try? JSONEncoder().encode(command) else { return }
        state.apply(command)
        transfer(data, replacing: "queue " + id)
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

    /// Prefers what was heard here, until the iPhone has sent a newer state.
    @MainActor func position(of item: WatchState.Item) -> TimeInterval {
        let current = state.items.first { $0.id == item.id } ?? WatchDownloads.shared.download(of: item.id)?.item ?? item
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
            waiting.forEach { state.apply($0) }
            WatchDownloads.shared.update(from: new)
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        // The last state the iPhone sent is still there after a restart.
        receive(session.receivedApplicationContext)
    }

    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        // While reports are still queued, the iPhone does not know the latest position.
        if session.outstandingUserInfoTransfers.isEmpty { heard = [:] }
        receive(context)
    }
}
