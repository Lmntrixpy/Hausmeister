import Foundation

/// A service ("action") invocation, e.g. `light.turn_on` with `brightness_pct`.
public struct HAServiceCall: Sendable, Equatable {
    public var domain: String
    public var service: String
    public var data: [String: JSONValue]
    /// `entity_id`, `device_id`, `area_id`, `floor_id`, `label_id` targets.
    public var target: [String: JSONValue]

    public init(domain: String, service: String, data: [String: JSONValue] = [:], target: [String: JSONValue] = [:]) {
        self.domain = domain
        self.service = service
        self.data = data
        self.target = target
    }

    public init(domain: String, service: String, entityID: String, data: [String: JSONValue] = [:]) {
        self.init(domain: domain, service: service, data: data, target: ["entity_id": .string(entityID)])
    }

    /// Message body for the WebSocket `call_service` command.
    var webSocketCommand: [String: JSONValue] {
        var message: [String: JSONValue] = [
            "type": "call_service",
            "domain": .string(domain),
            "service": .string(service),
        ]
        if !data.isEmpty { message["service_data"] = .object(data) }
        if !target.isEmpty { message["target"] = .object(target) }
        return message
    }

    /// JSON body for `POST /api/services/<domain>/<service>` (targets are merged into the data there).
    var restBody: JSONValue {
        .object(data.merging(target) { current, _ in current })
    }
}
