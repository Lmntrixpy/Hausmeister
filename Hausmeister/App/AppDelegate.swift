import BackgroundTasks
import CarPlay
import HACore
import UIKit
import os

/// UIKit entry points SwiftUI has no API for: quick actions, APNs device tokens, silent
/// pushes, background refresh, and launching the Mobile App integration early enough
/// for background launches (location events, notification actions).
final class AppDelegate: NSObject, UIApplicationDelegate {
    static let sensorTaskSuffix = ".sensors"

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        AppModel.adoptSingleHome()
        NotificationHandler.shared.install()
        BackgroundRefresh.register()
        MobileAppService.shared.launch()
        // Token for remote notifications (the push server); asks no permission by itself.
        application.registerForRemoteNotifications()
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if connectingSceneSession.role == .carTemplateApplication {
            let configuration = UISceneConfiguration(name: nil, sessionRole: .carTemplateApplication)
            configuration.sceneClass = CPTemplateApplicationScene.self
            configuration.delegateClass = CarPlaySceneDelegate.self
            return configuration
        }
        if let item = options.shortcutItem { QuickActionManager.handle(item) }
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = QuickActionSceneDelegate.self
        return configuration
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        MobileAppService.shared.didReceiveDeviceToken(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        HALog.entities.error("No APNs token: \(error.localizedDescription, privacy: .public)")
    }

    /// Commands from Home Assistant (`request_location_update`, `clear_notification`, …).
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async
        -> UIBackgroundFetchResult {
        await NotificationHandler.shared.receiveRemote(userInfo: userInfo)
    }
}

/// Sends the sensors about every 15 minutes in the background (iOS decides when).
enum BackgroundRefresh {
    static var identifier: String { (Bundle.main.bundleIdentifier ?? "Hausmeister") + AppDelegate.sensorTaskSuffix }

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            schedule()
            let work = Task { @MainActor in
                await MobileAppService.shared.updateSensors(trigger: .backgroundFetch)
            }
            task.expirationHandler = { work.cancel() }
            Task { @MainActor in
                await work.value
                task.setTaskCompleted(success: !work.isCancelled)
            }
        }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = .now.addingTimeInterval(15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
