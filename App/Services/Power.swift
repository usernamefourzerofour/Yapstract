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
    var onlyWhenCharging = UserDefaults.standard.bool(forKey: "onlyWhenCharging") {
        didSet {
            UserDefaults.standard.set(onlyWhenCharging, forKey: "onlyWhenCharging")
            Processor.shared.powerChanged()
        }
    }

    /// Downloads, transcripts and summaries. Work the user has started runs in any case.
    var allowsAutomaticWork: Bool { !isLow && (isCharging || !onlyWhenCharging) }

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
