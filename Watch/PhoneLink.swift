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
        if case .progress(_, let position) = command {
            UserDefaults.standard.set(["id": id, "position": position], forKey: "heard")
        } else {
            UserDefaults.standard.removeObject(forKey: "heard")
        }
        WCSession.default.outstandingUserInfoTransfers.filter { $0.userInfo["id"] as? String == id }.forEach { $0.cancel() }
        WCSession.default.transferUserInfo(["id": id, "command": data])
    }

    /// Prefers what was heard here, until the iPhone has sent a newer state.
    @MainActor func position(of item: WatchState.Item) -> TimeInterval {
        if let heard = UserDefaults.standard.dictionary(forKey: "heard"), heard["id"] as? String == item.id,
           let position = heard["position"] as? TimeInterval { return position }
        return item.position ?? 0
    }

    private func receive(_ context: [String: Any]) {
        guard let data = context["state"] as? Data, let new = try? JSONDecoder().decode(WatchState.self, from: data) else { return }
        Task { @MainActor in
            if new.isPlaying, !state.isPlaying { WatchPlayer.shared.pause() }
            state = new
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        // The last state the iPhone sent is still there after a restart.
        receive(session.receivedApplicationContext)
    }

    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        // While reports are still queued, the iPhone does not know the latest position.
        if session.outstandingUserInfoTransfers.isEmpty { UserDefaults.standard.removeObject(forKey: "heard") }
        receive(context)
    }
}
