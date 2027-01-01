import Foundation

/// What only administrators of the demo home see or change: labels and categories, edits of the
/// entity registry, the system log and backups.
struct DemoSystem: Sendable {
    let language: DemoLanguage
    let labels: JSONValue
    /// Scope → categories.
    let categories: JSONValue
    var log: [JSONValue]
    var backups: [JSONValue]
    /// NFC tags by id, as `tag/list` returns them.
    private(set) var tags: [String: [String: JSONValue]] = [:]
    /// Changed registry fields per entity, in the format of `config/entity_registry/update`.
    var edits: [String: [String: JSONValue]] = [:]

    init(_ language: DemoLanguage, tags entities: [HAEntityState] = [], now: Date = Date()) {
        self.language = language
        for entity in entities {
            guard let id = entity.attributes["tag_id"]?.stringValue else { continue }
            tags[id] = ["id": .string(id), "name": .string(entity.friendlyName)]
        }
        labels = language.json(Self.labelsJSON)
        categories = language.json(Self.categoriesJSON)
        let time = now.timeIntervalSince1970
        log = (language.json(Self.logJSON).arrayValue ?? []).map { entry in
            var entry = entry.objectValue ?? [:]
            entry["timestamp"] = .number(time - (entry.removeValue(forKey: "age")?.doubleValue ?? 0))
            entry["first_occurred"] = .number(time - (entry.removeValue(forKey: "first")?.doubleValue ?? 0))
            return .object(entry)
        }
        backups = [1.0, 2, 3, 8].map { days in
            Self.backup(language, date: Self.night(now, daysAgo: days), automatic: days < 8, size: 148_000_000 - days * 1_350_000)
        }
    }

    // MARK: Tags

    /// Adds the tag, or changes the given fields.
    mutating func saveTag(_ id: String, _ fields: [String: JSONValue]) {
        tags[id] = (tags[id] ?? ["id": .string(id)]).merging(fields) { _, new in new }
    }

    mutating func deleteTag(_ id: String) { tags[id] = nil }

    /// 04:45 in the night, when automatic backups run.
    private static func night(_ now: Date, daysAgo: Double) -> Date {
        let today = Calendar.current.startOfDay(for: now).addingTimeInterval(4.75 * 3600)
        return today.addingTimeInterval((today > now ? -86400 : 0) - (daysAgo - 1) * 86400)
    }

    static func backup(_ language: DemoLanguage, date: Date, automatic: Bool, size: Double) -> JSONValue {
        let name = automatic ? "‹Automatic backup|Automatisches Backup|Sauvegarde automatique›" : "‹Manual backup|Manuelles Backup|Sauvegarde manuelle›"
        return [
            "backup_id": .string(String(DemoNoise.hash("\(date.timeIntervalSince1970)"), radix: 16)), "date": .string(HADate.format(date)),
            "name": .string("\(language.resolve(name)) \(DemoServer.version)"), "with_automatic_settings": .bool(automatic),
            "agents": ["backup.local": ["size": .number(size), "protected": .bool(automatic)]], "failed_agent_ids": [],
            "homeassistant_included": true, "database_included": true, "homeassistant_version": .string(DemoServer.version),
        ]
    }

    func info(isRunning: Bool, now: Date = Date()) -> JSONValue {
        let automatic = backups.filter { $0["with_automatic_settings"]?.boolValue == true }.compactMap { $0["date"] }
        let last = automatic.max { ($0.stringValue ?? "") < ($1.stringValue ?? "") } ?? .null
        return [
            "backups": .array(backups), "agent_errors": [:], "last_attempted_automatic_backup": last, "last_completed_automatic_backup": last,
            "next_automatic_backup": .string(HADate.format(Self.night(now, daysAgo: 0))), "state": isRunning ? "create_backup" : "idle",
        ]
    }

    // MARK: Registry

    /// An entry of `list_for_display` with the user's changes.
    func displayEntry(_ entry: JSONValue) -> JSONValue {
        guard var result = entry.objectValue, let id = result["ei"]?.stringValue else { return entry }
        let edit = edits[id] ?? [:]
        let labels = edit["labels"] ?? .array((Self.assignedLabels[id] ?? []).map(JSONValue.string))
        if labels.arrayValue?.isEmpty == false { result["lb"] = labels }
        if let area = edit["area_id"] { result["ai"] = area.isNull ? nil : area }
        if let name = edit["name"], !name.isNull { result["en"] = name }
        if let hidden = edit["hidden_by"], !hidden.isNull { result["hb"] = true }
        if let icon = edit["icon"], !icon.isNull { result["ic"] = icon }
        return .object(result)
    }

    /// The full entry (`get`, `get_entries`, the result of `update`).
    func fullEntry(_ entry: JSONValue) -> JSONValue {
        let id = entry["ei"]?.stringValue ?? ""
        let shown = displayEntry(entry), edit = edits[id] ?? [:]
        let domain = HAEntityID.domain(of: id)
        var categories = Self.assignedCategories[id].map { [domain: JSONValue.string($0)] } ?? [:]
        for (scope, category) in edit["categories"]?.objectValue ?? [:] { categories[scope] = category.isNull ? nil : category }
        return [
            "id": .string(id), "entity_id": .string(id), "platform": "demo", "device_id": entry["di"] ?? .null,
            "area_id": shown["ai"] ?? .null, "labels": shown["lb"] ?? [], "categories": .object(categories),
            "name": edit["name"] ?? .null, "original_name": entry["en"] ?? .null, "icon": edit["icon"] ?? .null, "original_icon": nil,
            "hidden_by": edit["hidden_by"] ?? .null, "disabled_by": nil, "options": [:],
        ]
    }

    mutating func edit(_ id: String, _ message: JSONValue) {
        var edit = edits[id] ?? [:]
        for key in ["name", "icon", "area_id", "labels", "hidden_by"] { if let value = message[key] { edit[key] = value } }
        if let changes = message["categories"]?.objectValue {
            edit["categories"] = .object((edit["categories"]?.objectValue ?? [:]).merging(changes) { _, new in new })
        }
        edits[id] = edit
    }

    private static let assignedLabels: [String: [String]] = [
        "light.floor_lamp": ["evening"], "light.tv_backlight": ["evening"], "light.garden_path": ["evening"],
        "automation.evening_lights": ["evening"], "scene.movie_night": ["evening"], "scene.relax": ["evening"],
        "lock.front_door": ["security"], "alarm_control_panel.home": ["security"], "camera.garden": ["security"],
        "camera.driveway": ["security"], "script.leave_home": ["security", "saving"],
        "climate.living_room": ["saving"], "automation.motion_hallway": ["saving"],
    ]
    private static let assignedCategories = [
        "automation.evening_lights": "light", "automation.motion_hallway": "light", "automation.morning_blinds": "comfort",
        "scene.movie_night": "mood", "scene.relax": "mood", "scene.bright": "everyday", "scene.good_night": "everyday",
    ]

    private static let labelsJSON = """
    [
      {"label_id":"evening","name":"‹Evening|Abend|Soir›","icon":"mdi:weather-night","color":"indigo","description":null},
      {"label_id":"saving","name":"‹Saves energy|Energiesparen|Économie d'énergie›","icon":"mdi:leaf","color":"green","description":null},
      {"label_id":"security","name":"‹Security|Sicherheit|Sécurité›","icon":"mdi:shield-home","color":"red","description":null}
    ]
    """

    private static let categoriesJSON = """
    {
      "automation":[{"category_id":"light","name":"‹Light|Licht|Lumière›","icon":"mdi:lightbulb"},{"category_id":"comfort","name":"‹Comfort|Komfort|Confort›","icon":"mdi:sofa"}],
      "scene":[{"category_id":"mood","name":"‹Mood|Stimmung|Ambiance›","icon":"mdi:palette"},{"category_id":"everyday","name":"‹Everyday|Alltag|Quotidien›","icon":"mdi:home"}]
    }
    """

    /// Log messages are English on every server. `age` and `first` are seconds ago.
    private static let logJSON = """
    [
      {"name":"homeassistant.components.demo.sensor","message":["Battery of bedroom sensor is at 12 %, replace it soon"],"level":"WARNING","source":["components/demo/sensor.py",118],"exception":"","count":6,"age":1500,"first":93000},
      {"name":"homeassistant.components.weather","message":["Timeout while fetching the forecast, trying again in 60 seconds","The forecast service answered with status 503"],"level":"ERROR","source":["components/weather/coordinator.py",87],"exception":"Traceback (most recent call last):\\n  File \\"/usr/src/homeassistant/homeassistant/components/weather/coordinator.py\\", line 87, in _async_update_data\\n    return await self.api.forecast()\\nTimeoutError\\n","count":3,"age":9200,"first":52000},
      {"name":"custom_components.demo_heat_pump","message":["Unknown operating mode 7"],"level":"WARNING","source":["custom_components/demo_heat_pump/climate.py",42],"exception":"","count":1,"age":30500,"first":30500},
      {"name":"homeassistant.components.recorder","message":["The system could not validate that the sqlite3 database was shutdown cleanly"],"level":"WARNING","source":["components/recorder/util.py",353],"exception":"","count":1,"age":172000,"first":172000}
    ]
    """
}
