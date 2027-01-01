import Foundation

/// A notification of Home Assistant itself (`persistent_notification`), shown until someone
/// dismisses it.
public struct HAPersistentNotification: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String?
    /// Markdown.
    public let message: String
    public let created: Date?

    public init(id: String, title: String?, message: String, created: Date?) {
        self.id = id
        self.title = title
        self.message = message
        self.created = created
    }

    public init?(json: JSONValue) {
        guard let id = json["notification_id"]?.stringValue else { return nil }
        self.init(id: id, title: json["title"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 },
                  message: json["message"]?.stringCoerced ?? "", created: json["created_at"]?.stringValue.flatMap(HADate.parse))
    }

    /// Applies one `persistent_notification/subscribe` event (`{type, notifications: {id: …}}`).
    /// `current` is a full snapshot and comes again after every reconnect.
    public static func apply(_ event: JSONValue, to current: [HAPersistentNotification]) -> [HAPersistentNotification] {
        let changed = (event["notifications"]?.objectValue ?? [:]).values.compactMap(HAPersistentNotification.init(json:))
        let ids = Set(changed.map(\.id))
        let result: [HAPersistentNotification]
        switch event["type"]?.stringValue {
        case "current": result = changed
        case "added", "updated": result = current.filter { !ids.contains($0.id) } + changed
        case "removed": result = current.filter { !ids.contains($0.id) }
        default: return current
        }
        return result.sorted { ($0.created ?? .distantPast, $0.id) > ($1.created ?? .distantPast, $1.id) }
    }
}

extension HomeAssistantClient {
    /// The notification disappears from `notifications` once Home Assistant confirms it.
    public func dismissNotification(_ id: String) async throws {
        try await callService(HAServiceCall(domain: "persistent_notification", service: "dismiss", data: ["notification_id": .string(id)], target: [:]))
    }

    public func dismissAllNotifications() async throws {
        try await callService(HAServiceCall(domain: "persistent_notification", service: "dismiss_all", data: [:], target: [:]))
    }
}
