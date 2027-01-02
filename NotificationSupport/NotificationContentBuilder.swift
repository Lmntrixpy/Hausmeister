import Foundation
import HACore
import UniformTypeIdentifiers
import UserNotifications

/// Turns a Home Assistant notification (`HANotification`) into what iOS shows: text,
/// sound, grouping, action buttons and an attachment. Used by the app for local push
/// (WebSocket) and by the notification service extension for remote push.
///
/// The original payload is kept in `userInfo["hausmeister"]`, so a tap or an action can
/// find its URL, actions and `action_data` again.
nonisolated enum NotificationContentBuilder {
    static let payloadKey = "hausmeister"

    /// The notification a push (or local push) carries; `nil` if it is not one of ours.
    static func notification(userInfo: [AnyHashable: Any]) -> HANotification? {
        guard let raw = userInfo[payloadKey] else { return nil }
        return HANotification(json: JSONValue(foundation: raw))
    }

    /// Fills `content` (remote push: already has text and sound from APNs).
    static func apply(_ notification: HANotification, raw: JSONValue, to content: UNMutableNotificationContent) {
        if let title = notification.title { content.title = title }
        if let subtitle = notification.subtitle { content.subtitle = subtitle }
        content.body = notification.message
        if let threadID = notification.threadID { content.threadIdentifier = threadID }
        if let badge = notification.badge { content.badge = NSNumber(value: badge) }
        content.sound = sound(notification)
        content.interruptionLevel = interruptionLevel(notification)
        if let category = notification.categoryIdentifier { content.categoryIdentifier = category }
        var userInfo = content.userInfo
        userInfo[payloadKey] = raw.foundationObject
        content.userInfo = userInfo
    }

    static func sound(_ notification: HANotification) -> UNNotificationSound? {
        guard let name = notification.sound, name.lowercased() != "none" else {
            return notification.sound == nil ? .default : nil
        }
        // Critical alerts need an entitlement Apple grants on request; without it they are
        // shown as time-sensitive with the default sound.
        if name.lowercased() == "default" || notification.isCritical { return .default }
        return UNNotificationSound(named: UNNotificationSoundName(name))
    }

    static func interruptionLevel(_ notification: HANotification) -> UNNotificationInterruptionLevel {
        switch notification.interruptionLevel {
        case "passive": .passive
        case "time-sensitive", "critical": .timeSensitive
        default: .active
        }
    }

    // MARK: - Actions

    static func category(_ notification: HANotification) -> UNNotificationCategory? {
        guard let identifier = notification.categoryIdentifier else { return nil }
        let actions: [UNNotificationAction] = notification.actions.map { action in
            var options: UNNotificationActionOptions = []
            if action.destructive { options.insert(.destructive) }
            if action.authenticationRequired { options.insert(.authenticationRequired) }
            if action.foreground { options.insert(.foreground) }
            if action.behavior == .textInput {
                return UNTextInputNotificationAction(
                    identifier: action.identifier, title: action.title, options: options,
                    textInputButtonTitle: action.textInputButtonTitle ?? String(localized: "Senden"),
                    textInputPlaceholder: action.textInputPlaceholder ?? ""
                )
            }
            return UNNotificationAction(identifier: action.identifier, title: action.title, options: options)
        }
        return UNNotificationCategory(identifier: identifier, actions: actions, intentIdentifiers: [], options: [])
    }

    /// iOS only shows actions of registered categories: adds this one (keeps up to 50
    /// recent ones, the rest are from notifications long gone).
    static func register(_ category: UNNotificationCategory) async {
        let center = UNUserNotificationCenter.current()
        var categories = await center.notificationCategories()
        guard !categories.contains(where: { $0.identifier == category.identifier }) else { return }
        let ours = categories.filter { $0.identifier.hasPrefix("HAUSMEISTER_ACTIONS_") }
        if ours.count >= 50, let oldest = ours.first { categories.remove(oldest) }
        categories.insert(category)
        center.setNotificationCategories(categories)
        // Reading them back makes sure they are registered before the notification shows.
        _ = await center.notificationCategories()
    }

    // MARK: - Attachments

    /// Downloads the attachment (relative paths from Home Assistant with the user's token)
    /// and stores it where iOS can read it.
    static func attachment(_ notification: HANotification) async -> UNNotificationAttachment? {
        guard let attachment = notification.attachment else { return nil }
        let data: Data
        do {
            if let url = URL(string: attachment.url), url.scheme != nil {
                data = try await URLSessionHTTPTransport().send(URLRequest(url: url)).0
            } else {
                let session = try await HAExtensionSession.home(notification.home)
                data = try await session.rest.download(path: attachment.url)
            }
        } catch {
            return nil
        }
        let type = fileType(data: data, attachment: attachment)
        let file = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString)
            .appendingPathExtension(type.preferredFilenameExtension ?? "dat")
        do {
            try data.write(to: file)
            var options: [String: Any] = [UNNotificationAttachmentOptionsTypeHintKey: type.identifier]
            if attachment.hideThumbnail { options[UNNotificationAttachmentOptionsThumbnailHiddenKey] = true }
            return try UNNotificationAttachment(identifier: "attachment", url: file, options: options)
        } catch {
            return nil
        }
    }

    static func fileType(data: Data, attachment: HANotification.Attachment) -> UTType {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return .png }
        if bytes.starts(with: [0x47, 0x49, 0x46]) { return .gif }
        if bytes.starts(with: [0xFF, 0xD8]) { return .jpeg }
        if let ext = URL(string: attachment.url)?.pathExtension, !ext.isEmpty, let type = UTType(filenameExtension: ext) {
            return type
        }
        if let contentType = attachment.contentType, let type = UTType(filenameExtension: contentType) { return type }
        return switch attachment.kind {
        case .video: .mpeg4Movie
        case .audio: .mp3
        case .image, .file: .jpeg
        }
    }

    /// Everything for a complete notification: actions, attachment.
    static func enrich(_ content: UNMutableNotificationContent, notification: HANotification) async {
        if let category = category(notification) {
            await register(category)
            content.categoryIdentifier = category.identifier
        }
        if let attachment = await attachment(notification) {
            content.attachments = [attachment]
        }
    }
}
