import Foundation

/// An iBeacon that marks a zone. Home Assistant has no setting for it: like the official app,
/// Hausmeister reads the zone's `beacon` attribute (`uuid`, optionally `major` and `minor`),
/// which is set with `customize:`.
public struct HAZoneBeacon: Sendable, Hashable {
    public let uuid: UUID
    public let major: UInt16?
    /// Only counts together with `major`.
    public let minor: UInt16?

    public init(uuid: UUID, major: UInt16? = nil, minor: UInt16? = nil) {
        self.uuid = uuid
        self.major = major
        self.minor = major == nil ? nil : minor
    }

    public init?(json: JSONValue) {
        guard let uuid = json["uuid"]?.stringValue.flatMap({ UUID(uuidString: $0.trimmingCharacters(in: .whitespaces)) }) else { return nil }
        // YAML may hold the numbers as text.
        func number(_ key: String) -> UInt16? { json[key]?.stringCoerced.flatMap(Double.init).flatMap { UInt16(exactly: $0) } }
        self.init(uuid: uuid, major: number("major"), minor: number("minor"))
    }

    /// UUID, major and minor as one line.
    public var text: String {
        ([uuid.uuidString] + [major, minor].compactMap { $0.map(String.init) }).joined(separator: " · ")
    }
}

/// A zone as the device tracker needs it.
public struct HAZone: Sendable, Equatable, Identifiable {
    /// Entity id, e.g. `zone.home`.
    public let id: String
    public let name: String
    public let latitude: Double
    public let longitude: Double
    public let radius: Double
    /// Passive zones only serve automations and never become the device's location.
    public let isPassive: Bool
    public let beacon: HAZoneBeacon?

    /// nil for zones without a position, or that are not meant for this device (`track_ios: false`).
    public init?(state: HAEntityState) {
        guard let latitude = state.attributes["latitude"]?.doubleValue, let longitude = state.attributes["longitude"]?.doubleValue,
              state.attributes["track_ios"]?.boolValue != false else { return nil }
        id = state.entityID
        name = state.friendlyName
        self.latitude = latitude
        self.longitude = longitude
        radius = state.attributes["radius"]?.doubleValue ?? 100
        isPassive = state.attributes["passive"]?.boolValue ?? false
        beacon = state.attributes["beacon"].flatMap(HAZoneBeacon.init(json:))
    }

    /// The device is at this zone's beacon. A beacon knows no position, so the zone's center
    /// counts. The name decides where zones overlap (Home Assistant would take the smallest).
    public func location(battery: Int?) -> HAMobileAppLocation {
        HAMobileAppLocation(latitude: latitude, longitude: longitude, accuracy: radius, battery: battery,
                            locationName: id == "zone.home" ? "home" : name)
    }

    /// Whether a fix may still be at the zone's beacon. Indoors GPS is often off by more than it
    /// admits, which is why people use beacons. Farther away, the beacon's exit was missed.
    public func isPlausible(distance: Double, accuracy: Double) -> Bool {
        distance <= radius + max(accuracy, 0) + 300
    }
}

/// Names the region iOS watches for a zone: the zone, its home, and whether it is the beacon
/// (a zone can have both).
public struct HAZoneRegionID: Sendable, Hashable {
    public let zone: HAScopedID
    public let isBeacon: Bool

    private static let beaconPrefix = "beacon:"

    public init(zone: HAScopedID, isBeacon: Bool) {
        self.zone = zone
        self.isBeacon = isBeacon
    }

    public init(_ text: String) {
        isBeacon = text.hasPrefix(Self.beaconPrefix)
        zone = HAScopedID(isBeacon ? String(text.dropFirst(Self.beaconPrefix.count)) : text)
    }

    public var text: String { (isBeacon ? Self.beaconPrefix : "") + zone.text }
}

public extension HAMobileAppDevice {
    /// Data of the events the official app fires for zones (`ios.zone_entered`, `ios.zone_exited`).
    static func zoneEvent(entered: Bool, zone: String, deviceID: String, deviceName: String) -> (type: String, data: [String: JSONValue]) {
        (entered ? "ios.zone_entered" : "ios.zone_exited", [
            "zone": .string(zone), "sourceDeviceID": .string(deviceID), "sourceDevicePermanentID": .string(deviceID),
            "sourceDeviceName": .string(deviceName),
        ])
    }
}
