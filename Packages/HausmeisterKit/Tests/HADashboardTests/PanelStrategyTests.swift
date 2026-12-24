import Foundation
import Testing
@testable import HACore
@testable import HADashboard

private func state(_ id: String, _ value: String = "on", _ attributes: [String: JSONValue] = [:]) -> HAEntityState {
    HAEntityState(json: ["entity_id": .string(id), "state": .string(value), "attributes": .object(attributes)])!
}

private func context(_ states: [HAEntityState], entities: [JSONValue], devices: [JSONValue] = [], areas: [JSONValue] = [],
                     floors: [JSONValue] = [], panels: Set<String> = ["home", "light", "climate", "security", "maintenance"]) -> StrategyContext {
    let registry = HARegistry(entitiesForDisplay: ["entities": .array(entities)], devices: .array(devices), areas: .array(areas), floors: .array(floors))
    return StrategyContext(states: Dictionary(uniqueKeysWithValues: states.map { ($0.entityID, $0) }), registry: registry, panels: panels)
}

private func cardTypes(_ view: JSONValue) -> [String] {
    (view["sections"]?.arrayValue ?? []).flatMap { ($0["cards"]?.arrayValue ?? []).compactMap { $0["type"]?.stringValue } }
}

@Suite("Built-in panel strategies")
struct PanelStrategyTests {
    let living: JSONValue = ["area_id": "living", "name": "Living", "temperature_entity_id": "sensor.living_temp"]
    var sample: StrategyContext {
        context([state("light.ceiling", "on"), state("light.lamp", "off"), state("sensor.living_temp", "21", ["device_class": "temperature", "unit_of_measurement": "°C"]),
                 state("media_player.tv", "off"), state("sensor.plug_battery", "15", ["device_class": "battery", "unit_of_measurement": "%"]),
                 state("switch.plug", "on"), state("scene.movie", "unknown"), state("automation.lights", "on"), state("zone.home", "0"),
                 state("switch.garage", "off")],
                entities: [["ei": "light.ceiling", "ai": "living"], ["ei": "light.lamp", "ai": "living"], ["ei": "sensor.living_temp", "ai": "living"],
                           ["ei": "media_player.tv", "ai": "living"], ["ei": "switch.plug", "di": "plug"], ["ei": "sensor.plug_battery", "di": "plug"],
                           ["ei": "scene.movie", "ai": "living"], ["ei": "automation.lights", "ai": "living"], ["ei": "switch.garage", "di": "garage"]],
                devices: [["id": "plug", "name": "Plug", "area_id": "living"], ["id": "garage", "name": "Garage Door"]],
                areas: [living])
    }

    @Test func homeDashboardHasOverviewAreaAndHelperViews() async {
        let config = await StrategyExpander.expand(["strategy": ["type": "home", "home_panel": true]], context: sample)
        let views = config["views"]?.arrayValue ?? []
        #expect(views.map { $0["path"]?.stringValue } == ["overview", "areas-living", "media-players", "other-devices"])
        #expect(views.dropFirst().allSatisfy { $0["subview"] == true })
        let overview = views[0]
        #expect(overview["type"] == "sections" && overview["max_columns"] == 3)
        // Summary cards in the order of the default shortcuts; admin cards first, hidden when empty.
        let summaries = overview["sidebar"]?["sections"]?[0]?["cards"]?.arrayValue ?? []
        #expect(summaries.compactMap { $0["summary"]?.stringValue } == ["light", "climate", "media_players", "maintenance"])
        #expect(summaries[1]["type"] == "repairs" && summaries[1]["hide_empty"] == true)
        // The area card navigates to the area subview; the unassigned device shows a "devices" tile.
        let types = cardTypes(overview)
        #expect(types.contains("area"))
        #expect("\(overview)".contains("\"other-devices\""))
        #expect(overview["header"]?["card"]?["content"]?.stringValue?.contains("{{ user }}") == true)
    }

    @Test func homeAreaViewGroupsBySummaryAndDevice() {
        let view = HomeStrategy.areaView(["area": "living"], context: sample)
        let headings = (view["sections"]?.arrayValue ?? []).compactMap { $0["cards"]?[0]?["heading"]?.stringValue }
        // The area temperature sensor is a view badge and lands with the other entities of the area.
        #expect(headings == ["Beleuchtung", "Mediaplayer", "Szenen", "", "Plug", "Andere", "Automationen"])
        #expect(view["badges"]?[0]?["entity"] == "sensor.living_temp")
        // The device's battery becomes a heading badge, not a tile.
        let plug = (view["sections"]?.arrayValue ?? []).first { $0["cards"]?[0]?["heading"] == "Plug" }
        #expect(plug?["cards"]?[0]?["badges"]?[0]?["entity"] == "sensor.plug_battery")
        #expect(plug?["cards"]?.arrayValue?.count == 2)
        // Light heading badges switch the whole area.
        let lightBadges = view["sections"]?[0]?["cards"]?[0]?["badges"]?.arrayValue ?? []
        #expect(lightBadges.map { $0["tap_action"]?["perform_action"] } == ["light.turn_on", "light.turn_off"])
    }

    @Test func otherDevicesListsUnassignedDevices() {
        let view = HomeStrategy.otherDevices(context: sample)
        let sections = view["sections"]?.arrayValue ?? []
        #expect(sections.count == 1)
        #expect(sections[0]["cards"]?[0]?["heading"] == "Garage Door")
        #expect(sections[0]["cards"]?[1]?["entities"]?[0]?["entity"] == "switch.garage")
        #expect(sections[0]["column_span"] == 2)
    }

    @Test func emptyHomeShowsWelcome() async {
        let view = await HomeStrategy.overview([:], context: context([], entities: []))
        #expect(view["type"] == "panel")
        #expect(view["cards"]?[0]?["type"] == "empty-state")
    }

    @Test func lightPanelGroupsLightsByArea() {
        let view = PanelStrategies.light(context: sample)
        let types = cardTypes(view)
        #expect(types.filter { $0 == "tile" }.count == 2)
        #expect("\(view)".contains("light.ceiling"))
    }

    @Test func shortcutsKeepSavedOrderAndAppendDefaults() {
        let items = HomeStrategy.resolvedShortcuts([["type": "summary", "key": "energy"], ["type": "custom", "path": "/x"], ["type": "summary", "key": "energy"], ["type": "summary", "key": "unknown"]])
        #expect(items.compactMap { $0["key"]?.stringValue ?? $0["path"]?.stringValue } == ["energy", "/x", "light", "climate", "security", "media_players", "maintenance", "weather"])
    }

    @Test func deviceSectionSplitsCategories() {
        let ctx = context([state("switch.plug", "on"), state("sensor.plug_power", "5"), state("sensor.plug_battery", "80", ["device_class": "battery"]),
                           state("number.plug_led", "1")],
                          entities: [["ei": "switch.plug", "di": "plug"], ["ei": "sensor.plug_power", "di": "plug"], ["ei": "sensor.plug_battery", "di": "plug"],
                                     ["ei": "number.plug_led", "di": "plug", "ec": 0]],
                          devices: [["id": "plug", "name": "Plug"]])
        let section = SectionStrategies.device(["device_id": "plug", "group_by_category": true, "categories": ["control", "sensor", "config"]], context: ctx)
        let cards = section["cards"]?.arrayValue ?? []
        #expect(cards[0]["heading"] == "Plug" && cards[0]["badges"]?[0]?["entity"] == "sensor.plug_battery")
        #expect(cards.compactMap { $0["heading_style"] == "subtitle" ? $0["heading"]?.stringValue : nil }.count == 3)
        #expect(cards.compactMap { $0["entity"]?.stringValue } == ["switch.plug", "sensor.plug_power", "number.plug_led"])
    }

    @Test func entitiesSectionResolvesTargetAndTypes() {
        let ctx = context([state("light.a"), state("light.b"), state("switch.c"), state("binary_sensor.door", "off", ["device_class": "door"])],
                          entities: [["ei": "light.a", "ai": "living"], ["ei": "light.b", "di": "lamp"], ["ei": "switch.c", "ai": "living"],
                                     ["ei": "binary_sensor.door", "ai": "living"]],
                          devices: [["id": "lamp", "name": "Lamp", "area_id": "living"]], areas: [living])
        let section = SectionStrategies.entities(["target": ["area_id": "living"], "entity_types": ["light", "binary_sensor/door"], "group_by": "type"], context: ctx)
        let tiles = (section["cards"]?.arrayValue ?? []).compactMap { $0["entity"]?.stringValue }
        #expect(tiles == ["light.a", "light.b", "binary_sensor.door"])
        let missing = SectionStrategies.entities(["entity_types": ["light"]], context: ctx)
        #expect(missing["cards"]?[0]?["type"] == "markdown")
    }

    @Test func builtInPanelsAreListedAfterDashboards() {
        let panels: JSONValue = [
            "lovelace": ["component_name": "lovelace", "url_path": "lovelace", "config": ["mode": "storage"]],
            "light": ["component_name": "light", "url_path": "light", "icon": "mdi:lamps"],
            "home": ["component_name": "home", "url_path": "home", "icon": "mdi:home"],
            "energy": ["component_name": "energy", "url_path": "energy"],
            "history": ["component_name": "history", "url_path": "history"],
        ]
        let list = DashboardParser().parseDashboards(panels: panels)
        #expect(list.map(\.urlPath) == ["lovelace", "home", "light", "energy"])
        #expect(list[1].mode == .panel)
    }
}
