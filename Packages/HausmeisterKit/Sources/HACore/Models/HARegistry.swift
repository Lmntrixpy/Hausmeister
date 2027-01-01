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
        /// Label ids (`lb`).
        public var labels: [String] = []
    }

    public struct Area: Sendable, Equatable {
        public let id: String
        public let name: String
        public let icon: String?
        public let picture: String?
        /// Sensors chosen for the area (`temperature_entity_id`, `humidity_entity_id`).
        public var temperatureEntityID: String? = nil
        public var humidityEntityID: String? = nil
        public var floorID: String? = nil
    }

    public struct Floor: Sendable, Equatable {
        public let id: String
        public let name: String
        public let icon: String?
        public let level: Int?

        public init(id: String, name: String, icon: String?, level: Int?) {
            self.id = id
            self.name = name
            self.icon = icon
            self.level = level
        }
    }

    /// A label of the label registry, assigned to entities, devices and areas.
    public struct Label: Sendable, Equatable, Identifiable {
        public let id: String
        public let name: String
        public let icon: String?
        /// Named colour (`light-green`) or hex value.
        public let color: String?
    }

    public struct Device: Sendable, Equatable {
        public let id: String
        public let name: String
        public let areaID: String?
        /// `service` for service-type devices, nil for physical ones.
        public var entryType: String? = nil
        /// True when the device has neither `name_by_user` nor `name`.
        public var isUnnamed: Bool = false
    }

    public private(set) var entities: [String: Entity] = [:]
    public private(set) var devices: [String: Device] = [:]
    public private(set) var areas: [String: String] = [:]
    public private(set) var areaDetails: [String: Area] = [:]
    /// Area ids in registry order (the order set in Home Assistant).
    public private(set) var areaOrder: [String] = []
    /// Floors in registry order.
    public private(set) var floors: [Floor] = []
    /// Labels sorted by name, like the frontend.
    public private(set) var labels: [Label] = []

    public static let empty = HARegistry()

    public init() {}

    public init(entitiesForDisplay: JSONValue, devices: JSONValue, areas: JSONValue, floors: JSONValue = .array([]), labels: JSONValue = .array([])) {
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
                isHidden: item["hb"]?.boolValue == true,
                labels: (item["lb"]?.arrayValue ?? []).compactMap(\.stringValue)
            )
        }
        for item in devices.arrayValue ?? [] {
            guard let id = item["id"]?.stringValue else { continue }
            let ownName = item["name_by_user"]?.stringValue ?? item["name"]?.stringValue
            self.devices[id] = Device(id: id, name: ownName ?? id, areaID: item["area_id"]?.stringValue,
                                      entryType: item["entry_type"]?.stringValue, isUnnamed: ownName == nil)
        }
        for item in areas.arrayValue ?? [] {
            if let id = item["area_id"]?.stringValue, let name = item["name"]?.stringValue {
                self.areas[id] = name
                areaDetails[id] = Area(id: id, name: name, icon: item["icon"]?.stringValue, picture: item["picture"]?.stringValue,
                                       temperatureEntityID: item["temperature_entity_id"]?.stringValue,
                                       humidityEntityID: item["humidity_entity_id"]?.stringValue,
                                       floorID: item["floor_id"]?.stringValue)
                areaOrder.append(id)
            }
        }
        for item in floors.arrayValue ?? [] {
            guard let id = item["floor_id"]?.stringValue, let name = item["name"]?.stringValue else { continue }
            self.floors.append(Floor(id: id, name: name, icon: item["icon"]?.stringValue, level: item["level"]?.intValue))
        }
        self.labels = (labels.arrayValue ?? []).compactMap { item in
            guard let id = item["label_id"]?.stringValue, let name = item["name"]?.stringValue else { return nil }
            return Label(id: id, name: name, icon: item["icon"]?.stringValue, color: item["color"]?.stringValue)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Labels some entity among `entityIDs` has, by name.
    public func usedLabels(by entityIDs: some Sequence<String>) -> [Label] {
        let used = Set(entityIDs.flatMap { entities[$0]?.labels ?? [] })
        return labels.filter { used.contains($0.id) }
    }

    /// Areas in registry order.
    public var orderedAreas: [Area] { areaOrder.compactMap { areaDetails[$0] } }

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
    /// Recurring events: the rule of the series and which of its events this is.
    public let rrule: String?
    public let recurrenceID: String?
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
        rrule = json["rrule"]?.stringValue
        recurrenceID = json["recurrence_id"]?.stringValue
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
