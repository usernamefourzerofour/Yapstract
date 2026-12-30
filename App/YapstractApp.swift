import SwiftData
import SwiftUI
import UIKit

@main
struct YapstractApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(Library.shared.container)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                Processor.shared.start()
                Processor.shared.continueWhenOpened()
                Task { await Library.shared.refresh() }
            case .background:
                Processor.shared.enterBackground()
                CloudBackup.shared.write()
            default: break
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Theme.setUpNavigationTitles()
        Processor.shared.registerBackgroundTasks()
        WatchBridge.shared.activate()
        Processor.shared.recover()
        Task { await Downloader.shared.resume() }
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        Downloader.shared.backgroundCompletion = completionHandler
        Task { await Downloader.shared.resume() }
    }
}
