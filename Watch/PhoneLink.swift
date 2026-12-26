import Foundation
import Observation
import YapstractCore
import WatchConnectivity

/// Receives the feed from the iPhone and sends playback commands back.
@Observable
final class PhoneLink: NSObject, WCSessionDelegate, @unchecked Sendable {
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

    private func receive(_ context: [String: Any]) {
        guard let data = context["state"] as? Data, let new = try? JSONDecoder().decode(WatchState.self, from: data) else { return }
        Task { @MainActor in state = new }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        // The last state the iPhone sent is still there after a restart.
        receive(session.receivedApplicationContext)
    }

    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) { receive(context) }
}
