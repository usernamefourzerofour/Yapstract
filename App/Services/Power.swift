import Foundation
import Observation
import UIKit

/// Whether the phone has power to spare. Transcribing and summarising run on the phone and use a lot of it.
@MainActor @Observable
final class Power {
    static let shared = Power()

    private(set) var isCharging = false
    private(set) var isLow = false
    private(set) var isHot = false
    /// Transcribing and summarising.
    var onlyWhenCharging = UserDefaults.standard.bool(forKey: "onlyWhenCharging") {
        didSet { changed("onlyWhenCharging", to: onlyWhenCharging) }
    }
    /// Until it is chosen, the same as for the summaries.
    var downloadsOnlyWhenCharging = UserDefaults.standard.object(forKey: "downloadsOnlyWhenCharging") as? Bool
        ?? UserDefaults.standard.bool(forKey: "onlyWhenCharging") {
        didSet { changed("downloadsOnlyWhenCharging", to: downloadsOnlyWhenCharging) }
    }
    var pausesInLowPowerMode = UserDefaults.standard.object(forKey: "pausesInLowPowerMode") as? Bool ?? true {
        didSet { changed("pausesInLowPowerMode", to: pausesInLowPowerMode) }
    }

    private func changed(_ key: String, to value: Bool) {
        UserDefaults.standard.set(value, forKey: key)
        // From here on it no longer follows the other one.
        UserDefaults.standard.set(downloadsOnlyWhenCharging, forKey: "downloadsOnlyWhenCharging")
        Processor.shared.powerChanged()
    }

    /// Low Power Mode is on, and the user wants the app to respect it.
    var isPausedByLowPowerMode: Bool { isLow && pausesInLowPowerMode }
    /// Transcripts and summaries. Work the user has started runs in any case.
    var allowsAutomaticWork: Bool { !isPausedByLowPowerMode && (isCharging || !onlyWhenCharging) }
    var allowsAutomaticDownloads: Bool { !isPausedByLowPowerMode && (isCharging || !downloadsOnlyWhenCharging) }

    private init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        read()
        for name in [UIDevice.batteryStateDidChangeNotification, .NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    Power.shared.read()
                    Processor.shared.powerChanged()
                }
            }
        }
    }

    /// Also for when the app has slept, and may have missed a change.
    func read() {
        isCharging = [.charging, .full].contains(UIDevice.current.batteryState)
        isLow = ProcessInfo.processInfo.isLowPowerModeEnabled
        isHot = [.serious, .critical].contains(ProcessInfo.processInfo.thermalState)
    }
}
