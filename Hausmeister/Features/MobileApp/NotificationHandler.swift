import HACore
import UIKit
import UserNotifications
import WidgetKit

/// Shows Home Assistant's notifications and answers them, as the official app does:
/// local push is shown with the same content as remote push, a tap opens `url`, an
/// action fires `mobile_app_notification_action` (with `reply_text` for text input), and
/// command messages (`clear_notification`, `kiosk_reload`, …) run silently.
@MainActor
final class NotificationHandler: NSObject {
    static let shared = NotificationHandler()

    private let center = UNUserNotificationCenter.current()
    private static let askedKey = "mobileApp.notificationsAsked"

    func install() {
        center.delegate = self
    }

    /// Asked once, after the first registration (afterwards from the settings).
    func requestAuthorizationOnce() {
        guard !UserDefaults.standard.bool(forKey: Self.askedKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.askedKey)
        Task { await requestAuthorization() }
    }

    @discardableResult
    func requestAuthorization() async -> Bool {
        let granted = (try? await center.requestAuthorization(options: [.alert, .badge, .sound, .providesAppNotificationSettings])) ?? false
        if granted { UIApplication.shared.registerForRemoteNotifications() }
        return granted
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    /// A notification from the local push channel (or a remote command).
    func receive(_ notification: HANotification, raw: JSONValue) async {
        if notification.isCommand {
            await run(notification)
            return
        }
        let content = UNMutableNotificationContent()
        NotificationContentBuilder.apply(notification, raw: raw, to: content)
        await NotificationContentBuilder.enrich(content, notification: notification)
        // The tag replaces an earlier notification, as `apns-collapse-id` does remotely.
        let request = UNNotificationRequest(identifier: notification.tag ?? UUID().uuidString, content: content, trigger: nil)
        try? await center.add(request)
    }

    /// Silent remote push (`content-available`) from the push server.
    func receiveRemote(userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        guard let notification = NotificationContentBuilder.notification(userInfo: userInfo),
              notification.isCommand else { return .noData }
        await run(notification)
        return .newData
    }

    private func run(_ notification: HANotification) async {
        if let command = notification.kioskCommand {
            KioskController.shared.receive(command, home: notification.home)
        }
        switch notification.command {
        case nil:
            break
        case .clearNotification:
            guard let tag = notification.tag else { return }
            let delivered = await center.deliveredNotifications()
            let ids = delivered.map(\.request.identifier).filter { $0 == tag }
                + delivered.filter { NotificationContentBuilder.notification(userInfo: $0.request.content.userInfo)?.tag == tag }.map(\.request.identifier)
            center.removeDeliveredNotifications(withIdentifiers: ids)
            center.removePendingNotificationRequests(withIdentifiers: [tag])
        case .requestLocationUpdate:
            await MobileAppService.shared.requestLocationUpdate()
        case .updateSensors:
            await MobileAppService.shared.updateSensors(trigger: .pushNotification)
        case .updateWidgets:
            WidgetSync.reloadExtensions()
        }
    }

    /// Tap or action on one of our notifications.
    fileprivate func respond(actionIdentifier: String, replyText: String?, userInfo: [AnyHashable: Any]) async {
        guard let notification = NotificationContentBuilder.notification(userInfo: userInfo) else { return }
        switch actionIdentifier {
        case UNNotificationDefaultActionIdentifier:
            open(HANotification.destination(notification.url), home: notification.home)
        case UNNotificationDismissActionIdentifier:
            break
        default:
            guard let action = notification.actions.first(where: { $0.identifier == actionIdentifier }) else { return }
            if action.uri != nil { open(HANotification.destination(action.uri), home: notification.home) }
            await MobileAppService.shared.fireActionEvent(
                action.eventData(replyText: replyText, actionData: notification.actionData, tag: notification.tag),
                home: notification.home
            )
        }
    }

    private func open(_ destination: HANotification.Destination?, home: UUID?) {
        switch destination {
        case .web(let url): UIApplication.shared.open(url)
        case .deepLink(let link): DeepLinkRouter.shared.open(link, home: home)
        case nil: break
        }
    }
}

extension NotificationHandler: UNUserNotificationCenterDelegate {
    // Both methods use the completion handler on purpose: the system calls them on the main
    // thread and expects the answer there. The `async` versions answer from a background
    // thread, and UIKit then aborts the app if the tap has launched it.

    /// In the foreground: show it anyway (banner, list, sound).
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound, .badge])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let identifier = response.actionIdentifier
        let reply = (response as? UNTextInputNotificationResponse)?.userText
        // Only plist types: safe to hand to the main actor.
        nonisolated(unsafe) let userInfo = response.notification.request.content.userInfo
        // Only called on the main actor.
        nonisolated(unsafe) let completionHandler = completionHandler
        Task { @MainActor in
            await respond(actionIdentifier: identifier, replyText: reply, userInfo: userInfo)
            completionHandler()
        }
    }

    /// "Notification settings" link in iOS Settings → opens ours.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, openSettingsFor notification: UNNotification?) {
        Task { @MainActor in DeepLinkRouter.shared.handle(URL(string: "hausmeister://open")!) }
    }
}
