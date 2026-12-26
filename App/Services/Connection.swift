import Foundation
import Network
import Observation

/// The network the phone is on, and whether automatic downloads may use cellular data.
@MainActor @Observable
final class Connection {
    static let shared = Connection()

    private(set) var isExpensive = false
    var usesCellularData = UserDefaults.standard.bool(forKey: "usesCellularData") {
        didSet {
            UserDefaults.standard.set(usesCellularData, forKey: "usesCellularData")
            Task { await Downloader.shared.restartAutomaticDownloads() }
        }
    }

    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { path in
            let isExpensive = path.isExpensive
            Task { @MainActor in Connection.shared.isExpensive = isExpensive }
        }
        monitor.start(queue: .main)
    }
}
