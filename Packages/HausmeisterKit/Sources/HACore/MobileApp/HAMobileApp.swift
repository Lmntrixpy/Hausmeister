import Foundation

// Home Assistant's `mobile_app` integration, as the official Companion apps use it
// (https://developers.home-assistant.io/docs/api/native-app-integration): the app
// registers itself as a device, then reports sensors and location and receives
// notifications through a per-device webhook that needs no access token.

/// What the app tells Home Assistant about this device when registering.
public struct HAMobileAppDevice: Sendable, Equatable {
    public var deviceID: String
    public var appID: String
    public var appName: String
    public var appVersion: String
    public var deviceName: String
    public var manufacturer: String
    public var model: String
    public var osName: String
    public var osVersion: String
    /// `push_url` / `push_token` (remote notifications), `push_websocket_channel` (local push).
    public var appData: [String: JSONValue]

    public init(deviceID: String, appID: String, appName: String, appVersion: String, deviceName: String,
                manufacturer: String, model: String, osName: String, osVersion: String, appData: [String: JSONValue]) {
        self.deviceID = deviceID
        self.appID = appID
        self.appName = appName
        self.appVersion = appVersion
        self.deviceName = deviceName
        self.manufacturer = manufacturer
        self.model = model
        self.osName = osName
        self.osVersion = osVersion
        self.appData = appData
    }

    /// Body of `POST /api/mobile_app/registrations`.
    public var registrationBody: JSONValue {
        [
            "device_id": .string(deviceID),
            "app_id": .string(appID),
            "app_name": .string(appName),
            "app_version": .string(appVersion),
            "device_name": .string(deviceName),
            "manufacturer": .string(manufacturer),
            "model": .string(model),
            "os_name": .string(osName),
            "os_version": .string(osVersion),
            "supports_encryption": false,
            "app_data": .object(appData),
        ]
    }

    /// Data of the `update_registration` webhook (everything that may change).
    public var updateRegistrationData: JSONValue {
        [
            "app_data": .object(appData),
            "app_version": .string(appVersion),
            "device_name": .string(deviceName),
            "manufacturer": .string(manufacturer),
            "model": .string(model),
            "os_version": .string(osVersion),
        ]
    }
}

/// Home Assistant's answer to a registration; stored per server.
public struct HAMobileAppRegistration: Codable, Sendable, Equatable {
    public let webhookID: String
    /// Nabu Casa cloud webhook, reachable from anywhere (only with Home Assistant Cloud).
    public let cloudhookURL: URL?
    public let remoteUIURL: URL?
    /// The device as registered; compared to detect when `update_registration` is due.
    public var registeredDevice: [String: String]

    public init(webhookID: String, cloudhookURL: URL?, remoteUIURL: URL?, registeredDevice: [String: String] = [:]) {
        self.webhookID = webhookID
        self.cloudhookURL = cloudhookURL
        self.remoteUIURL = remoteUIURL
        self.registeredDevice = registeredDevice
    }

    public init?(json: JSONValue) {
        guard let webhookID = json["webhook_id"]?.stringValue, !webhookID.isEmpty else { return nil }
        self.init(
            webhookID: webhookID,
            cloudhookURL: json["cloudhook_url"]?.stringValue.flatMap(URL.init(string:)),
            remoteUIURL: json["remote_ui_url"]?.stringValue.flatMap(URL.init(string:))
        )
    }
}

public extension HAMobileAppDevice {
    /// Fingerprint of the fields `update_registration` sends (stored with the registration).
    var fingerprint: [String: String] {
        var result = [
            "app_version": appVersion, "device_name": deviceName, "model": model, "os_version": osVersion,
        ]
        if let data = try? JSONValue.object(appData).serializedString(sortedKeys: true) { result["app_data"] = data }
        return result
    }
}

public extension HARESTClient {
    /// `POST /api/mobile_app/registrations`. Home Assistant replaces earlier registrations
    /// with the same `device_id`, so registering again is safe.
    func registerMobileApp(_ device: HAMobileAppDevice) async throws -> HAMobileAppRegistration {
        let json = try await request("api/mobile_app/registrations", method: "POST", body: device.registrationBody)
        guard var registration = HAMobileAppRegistration(json: json) else {
            throw HAError.invalidResponse("mobile_app registration without webhook_id")
        }
        registration.registeredDevice = device.fingerprint
        return registration
    }
}

public enum HAMobileAppError: Error, Equatable, LocalizedError {
    /// The device was deleted in Home Assistant (webhook answers 410): register again.
    case registrationRemoved
    case http(Int)

    public var errorDescription: String? {
        switch self {
        case .registrationRemoved: String(localized: "Das Gerät wurde in Home Assistant entfernt.")
        case .http(let status): String(localized: "HTTP-Fehler \(status).")
        }
    }
}

/// Calls the device's webhook (`POST /api/webhook/<id>`, no access token). Tries the
/// server's active address first, then the Nabu Casa cloudhook.
public struct HAMobileAppWebhook: Sendable {
    public let registration: HAMobileAppRegistration
    private let transport: any HTTPTransport
    private let baseURL: @Sendable () async throws -> URL

    public init(registration: HAMobileAppRegistration, transport: any HTTPTransport,
                baseURL: @escaping @Sendable () async throws -> URL) {
        self.registration = registration
        self.transport = transport
        self.baseURL = baseURL
    }

    public func send(_ type: String, data: JSONValue? = nil) async throws -> JSONValue {
        var body: [String: JSONValue] = ["type": .string(type)]
        if let data { body["data"] = data }
        var urls: [URL] = []
        if let base = try? await baseURL() { urls.append(base.appending(path: "api/webhook/\(registration.webhookID)")) }
        if let cloudhook = registration.cloudhookURL { urls.append(cloudhook) }
        guard !urls.isEmpty else { throw HAError.notConnected }
        var lastError: Error = HAError.notConnected
        for url in urls {
            do {
                let (data, response) = try await transport.send(try URLRequest.json(url, body: .object(body)))
                switch response.statusCode {
                case 200..<300: return data.isEmpty ? .null : (try? JSONValue.parse(data)) ?? .null
                case 410: throw HAMobileAppError.registrationRemoved
                default: lastError = HAMobileAppError.http(response.statusCode)
                }
            } catch let error as HAMobileAppError where error == .registrationRemoved {
                throw error
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    // MARK: Typed calls

    public func updateRegistration(_ device: HAMobileAppDevice) async throws {
        _ = try await send("update_registration", data: device.updateRegistrationData)
    }

    public func registerSensor(_ sensor: HAMobileAppSensor) async throws {
        _ = try await send("register_sensor", data: sensor.registrationData)
    }

    /// Sends states; returns the unique ids Home Assistant does not know (register them).
    public func updateSensors(_ sensors: [HAMobileAppSensor]) async throws -> [String] {
        guard !sensors.isEmpty else { return [] }
        let result = try await send("update_sensor_states", data: .array(sensors.map(\.updateData)))
        return sensors.map(\.uniqueID).filter { id in
            result[id]?["error"]?["code"]?.stringValue == "not_registered"
        }
    }

    public func updateLocation(_ location: HAMobileAppLocation) async throws {
        _ = try await send("update_location", data: location.data)
    }

    /// Zone entities (`zone.*` states) for region monitoring.
    public func zones() async throws -> [HAEntityState] {
        try await send("get_zones").arrayValue?.compactMap(HAEntityState.init(json:)) ?? []
    }

    public func fireEvent(_ eventType: String, data: [String: JSONValue]) async throws {
        _ = try await send("fire_event", data: ["event_type": .string(eventType), "event_data": .object(data)])
    }
}

/// A sensor of the device (battery, storage, …) as `register_sensor` / `update_sensor_states`
/// expect it.
public struct HAMobileAppSensor: Sendable, Equatable {
    public enum Kind: String, Sendable { case sensor, binarySensor = "binary_sensor" }

    public var uniqueID: String
    public var name: String
    public var kind: Kind
    public var state: JSONValue
    public var icon: String?
    public var deviceClass: String?
    public var unit: String?
    public var stateClass: String?
    public var entityCategory: String?
    public var attributes: [String: JSONValue]

    public init(uniqueID: String, name: String, kind: Kind = .sensor, state: JSONValue, icon: String? = nil,
                deviceClass: String? = nil, unit: String? = nil, stateClass: String? = nil,
                entityCategory: String? = nil, attributes: [String: JSONValue] = [:]) {
        self.uniqueID = uniqueID
        self.name = name
        self.kind = kind
        self.state = state
        self.icon = icon
        self.deviceClass = deviceClass
        self.unit = unit
        self.stateClass = stateClass
        self.entityCategory = entityCategory
        self.attributes = attributes
    }

    public var registrationData: JSONValue {
        var data: [String: JSONValue] = [
            "unique_id": .string(uniqueID),
            "name": .string(name),
            "type": .string(kind.rawValue),
            "state": state,
            "attributes": .object(attributes),
        ]
        if let icon { data["icon"] = .string(icon) }
        if let deviceClass { data["device_class"] = .string(deviceClass) }
        if let unit { data["unit_of_measurement"] = .string(unit) }
        if let stateClass { data["state_class"] = .string(stateClass) }
        if let entityCategory { data["entity_category"] = .string(entityCategory) }
        return .object(data)
    }

    public var updateData: JSONValue {
        var data: [String: JSONValue] = [
            "unique_id": .string(uniqueID),
            "type": .string(kind.rawValue),
            "state": state,
            "attributes": .object(attributes),
        ]
        if let icon { data["icon"] = .string(icon) }
        return .object(data)
    }
}

/// Data of `update_location` (the device tracker).
public struct HAMobileAppLocation: Sendable, Equatable {
    public var latitude: Double
    public var longitude: Double
    public var accuracy: Double
    public var altitude: Double?
    public var verticalAccuracy: Double?
    public var speed: Double?
    public var course: Double?
    public var battery: Int?
    /// Where the device is, if something other than the position says so (a beacon).
    public var locationName: String?

    public init(latitude: Double, longitude: Double, accuracy: Double, altitude: Double? = nil,
                verticalAccuracy: Double? = nil, speed: Double? = nil, course: Double? = nil, battery: Int? = nil,
                locationName: String? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
        self.altitude = altitude
        self.verticalAccuracy = verticalAccuracy
        self.speed = speed
        self.course = course
        self.battery = battery
        self.locationName = locationName
    }

    public var data: JSONValue {
        var data: [String: JSONValue] = [
            "gps": [.number(latitude), .number(longitude)],
            "gps_accuracy": .number(accuracy.rounded()),
        ]
        // CoreLocation reports invalid values as negative numbers.
        if let altitude, (verticalAccuracy ?? 0) >= 0 { data["altitude"] = .number(altitude) }
        if let verticalAccuracy, verticalAccuracy >= 0 { data["vertical_accuracy"] = .number(verticalAccuracy.rounded()) }
        if let speed, speed >= 0 { data["speed"] = .number(speed) }
        if let course, course >= 0 { data["course"] = .number(course) }
        if let battery { data["battery"] = .number(Double(battery)) }
        if let locationName { data["location_name"] = .string(locationName) }
        return .object(data)
    }
}
