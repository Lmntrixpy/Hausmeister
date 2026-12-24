import Foundation

/// Entity, device and area registries as far as cards need them (names, device membership,
/// translation keys). Loaded with commands available to non-admin users:
/// `config/entity_registry/list_for_display`, `config/device_registry/list`, `config/area_registry/list`.
public struct HARegistry: Sendable, Equatable {
    public struct Entity: Sendable, Equatable {
        public let entityID: String
        public let deviceID: String?
        public let areaID: String?
        public let platform: String?
        public let translationKey: String?
        /// Entity name without the device part (`en`), nil when the entity uses the device name.
        public let name: String?
        /// Display precision (`dp`) for numeric states.
        public let displayPrecision: Int?
        /// Config / diagnostic entity (`ec`) or hidden (`hb`): left out of summaries.
        public var isAuxiliary: Bool = false
        /// `config` / `diagnostic`, nil for normal entities (`entity_category`).
        public var entityCategory: String? = nil
        /// Hidden in the registry (`hb`).
        public var isHidden: Bool = false
    }

    public struct Area: Sendable, Equatable {
        public let id: String
        public let name: String
        public let icon: String?
        public let picture: String?
        /// Sensors chosen for the area (`temperature_entity_id`, `humidity_entity_id`).
        public var temperatureEntityID: String? = nil
        public var humidityEntityID: String? = nil
    }

    public struct Device: Sendable, Equatable {
        public let id: String
        public let name: String
        public let areaID: String?
    }

    public private(set) var entities: [String: Entity] = [:]
    public private(set) var devices: [String: Device] = [:]
    public private(set) var areas: [String: String] = [:]
    public private(set) var areaDetails: [String: Area] = [:]

    public static let empty = HARegistry()

    public init() {}

    public init(entitiesForDisplay: JSONValue, devices: JSONValue, areas: JSONValue) {
        // `ec` indexes `entity_categories` ({"0": "config", "1": "diagnostic"}).
        let categories = entitiesForDisplay["entity_categories"]?.objectValue ?? [:]
        for item in entitiesForDisplay["entities"]?.arrayValue ?? [] {
            guard let id = item["ei"]?.stringValue else { continue }
            entities[id] = Entity(
                entityID: id,
                deviceID: item["di"]?.stringValue,
                areaID: item["ai"]?.stringValue,
                platform: item["pl"]?.stringValue,
                translationKey: item["tk"]?.stringValue,
                name: item["en"]?.stringValue,
                displayPrecision: item["dp"]?.intValue,
                isAuxiliary: item["ec"] != nil || item["hb"]?.boolValue == true,
                entityCategory: item["ec"].flatMap { $0.stringCoerced }.map { categories[$0]?.stringValue ?? ($0 == "0" ? "config" : "diagnostic") },
                isHidden: item["hb"]?.boolValue == true
            )
        }
        for item in devices.arrayValue ?? [] {
            guard let id = item["id"]?.stringValue else { continue }
            let name = item["name_by_user"]?.stringValue ?? item["name"]?.stringValue ?? id
            self.devices[id] = Device(id: id, name: name, areaID: item["area_id"]?.stringValue)
        }
        for item in areas.arrayValue ?? [] {
            if let id = item["area_id"]?.stringValue, let name = item["name"]?.stringValue {
                self.areas[id] = name
                areaDetails[id] = Area(id: id, name: name, icon: item["icon"]?.stringValue, picture: item["picture"]?.stringValue,
                                       temperatureEntityID: item["temperature_entity_id"]?.stringValue,
                                       humidityEntityID: item["humidity_entity_id"]?.stringValue)
            }
        }
    }

    /// Area of an entity: its own, else its device's (like the frontend).
    public func areaID(of entityID: String) -> String? {
        entities[entityID]?.areaID ?? device(of: entityID)?.areaID
    }

    /// Visible entities in an area, among `known` entity ids.
    public func entityIDs(inArea area: String, among known: [String]) -> [String] {
        known.filter { id in
            guard let entry = entities[id], !entry.isAuxiliary else { return false }
            return areaID(of: id) == area
        }
    }

    public func device(of entityID: String) -> Device? {
        entities[entityID]?.deviceID.flatMap { devices[$0] }
    }

    public func areaName(of entityID: String) -> String? {
        let entity = entities[entityID]
        let areaID = entity?.areaID ?? entity?.deviceID.flatMap { devices[$0]?.areaID }
        return areaID.flatMap { areas[$0] }
    }

    /// The entity of a device with a given translation key (and optionally domain),
    /// e.g. the `print_progress` sensor of a 3D printer.
    public func entity(device deviceID: String, translationKey: String, domain: String? = nil) -> String? {
        entities.values.first {
            $0.deviceID == deviceID && $0.translationKey == translationKey && (domain == nil || HAEntityID.domain(of: $0.entityID) == domain)
        }?.entityID
    }
}

/// A calendar event from `GET /api/calendars/<entity_id>`.
public struct HACalendarEvent: Sendable, Equatable, Identifiable {
    public let uid: String?
    public let summary: String
    public let start: Date
    public let end: Date
    public let isAllDay: Bool
    public let location: String?
    public let description: String?
    public let calendar: String
    public var id: String { "\(calendar)|\(uid ?? summary)|\(start.timeIntervalSince1970)" }

    /// Parses `{"date": "2026-12-31"}` (all-day, local midnight) or `{"dateTime": "…"}`.
    public init?(json: JSONValue, calendar entityID: String, timeZone: TimeZone = .current) {
        guard let summary = json["summary"]?.stringValue,
              let start = Self.date(json["start"], timeZone: timeZone),
              let end = Self.date(json["end"], timeZone: timeZone) else { return nil }
        self.summary = summary
        self.start = start.date
        self.end = end.date
        isAllDay = start.allDay
        uid = json["uid"]?.stringValue
        location = json["location"]?.stringValue
        description = json["description"]?.stringValue
        calendar = entityID
    }

    static func date(_ json: JSONValue?, timeZone: TimeZone) -> (date: Date, allDay: Bool)? {
        if let text = json?["dateTime"]?.stringValue, let date = HADate.parse(text) { return (date, false) }
        if let text = json?["date"]?.stringValue {
            let parts = text.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3 else { return nil }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            guard let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
            return (date, true)
        }
        return nil
    }
}
