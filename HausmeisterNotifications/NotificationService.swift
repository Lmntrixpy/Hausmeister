import HACore
import UserNotifications

/// Runs for every remote notification from the push server before iOS shows it: adds the
/// action buttons (`data.actions`) and downloads the attachment (`data.image`, camera, …),
/// as the official app's notification service does.
final class NotificationService: UNNotificationServiceExtension {
    /// The handler and the content are only touched from the system's calls and the one
    /// task below, never at the same time.
    private final class Delivery: @unchecked Sendable {
        let content: UNMutableNotificationContent
        private var handler: ((UNNotificationContent) -> Void)?
        private let lock = NSLock()

        init(content: UNMutableNotificationContent, handler: @escaping (UNNotificationContent) -> Void) {
            self.content = content
            self.handler = handler
        }

        func deliver() {
            let handler = lock.withLock {
                defer { self.handler = nil }
                return self.handler
            }
            handler?(content)
        }
    }

    private var delivery: Delivery?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent,
              let notification = NotificationContentBuilder.notification(userInfo: request.content.userInfo) else {
            contentHandler(request.content)
            return
        }
        let delivery = Delivery(content: content, handler: contentHandler)
        self.delivery = delivery
        Task {
            await NotificationContentBuilder.enrich(delivery.content, notification: notification)
            delivery.deliver()
        }
    }

    /// Out of time (slow download): show what we have.
    override func serviceExtensionTimeWillExpire() {
        delivery?.deliver()
    }
}
