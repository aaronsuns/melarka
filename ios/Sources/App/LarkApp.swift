import SwiftUI
import UIKit

@main struct LarkApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var services = AppServices.shared
    @UIApplicationDelegateAdaptor(LarkAppDelegate.self) private var appDelegate

    init() {
        AppServices.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView(services: services)
                .onChange(of: scenePhase) { _, phase in services.scenePhaseChanged(phase) }
        }
    }
}

/// Only for what SwiftUI has no hook for: the system waking the app to report background downloads.
final class LarkAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        MainActor.assumeIsolated { AppServices.shared.episodeDownloadsWoke(identifier: identifier, completion: completionHandler) }
    }
}

enum BuildInfo { static let bundleID = "io.github.aaronsuns.melarka" }
