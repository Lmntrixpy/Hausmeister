import Foundation

/// A bus event delivered through `subscribe_events`.
public struct HAEvent: Sendable, Equatable {
    public let eventType: String
    public let data: JSONValue
    public let timeFired: Date?

    public init(eventType: String, data: JSONValue, timeFired: Date? = nil) {
        self.eventType = eventType
        self.data = data
        self.timeFired = timeFired
    }

    public init?(json: JSONValue) {
        guard let type = json["event_type"]?.stringValue else { return nil }
        eventType = type
        data = json["data"] ?? .null
        timeFired = json["time_fired"]?.stringValue.flatMap(HADate.parse)
    }
}

/// Payload of a `state_changed` event. `newState == nil` means the entity was removed.
public struct HAStateChange: Sendable, Equatable {
    public let entityID: String
    public let newState: HAEntityState?

    public init(entityID: String, newState: HAEntityState?) {
        self.entityID = entityID
        self.newState = newState
    }

    public init?(event: HAEvent) {
        guard event.eventType == "state_changed", let id = event.data["entity_id"]?.stringValue else { return nil }
        entityID = id
        newState = event.data["new_state"].flatMap(HAEntityState.init(json:))
    }
}
