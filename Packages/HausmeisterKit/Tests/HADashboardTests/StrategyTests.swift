import Foundation
import Testing
@testable import HACore
@testable import HADashboard

private func state(_ id: String, _ value: String = "on", _ attributes: [String: JSONValue] = [:]) -> HAEntityState {
    HAEntityState(json: ["entity_id": .string(id), "state": .string(value), "attributes": .object(attributes)])!
}

private func makeContext(_ states: [HAEntityState], entities: [JSONValue], devices: [JSONValue] = [], areas: [JSONValue] = [], floors: [JSONValue] = []) -> StrategyContext {
    let registry = HARegistry(entitiesForDisplay: ["entities": .array(entities)], devices: .array(devices), areas: .array(areas), floors: .array(floors))
    return StrategyContext(states: Dictionary(uniqueKeysWithValues: states.map { ($0.entityID, $0) }), registry: registry,
                           translations: HATranslations(language: "en", resources: ["component.light.title": "Light", "component.sensor.title": "Sensor", "component.switch.title": "Switch"]))
}

@Suite("Strategies")
struct StrategyTests {
    let living: JSONValue = ["area_id": "living_room", "name": "Living Room", "floor_id": "ground"]
    let kitchen: JSONValue = ["area_id": "kitchen", "name": "Kitchen"]

    @Test func originalStatesGroupsByAreaDomainAndDevice() async throws {
        let context = makeContext(
            [state("light.ceiling", "on", ["friendly_name": "Ceiling"]), state("sensor.outside", "4", ["friendly_name": "Outside"]),
             state("switch.kettle", "off", ["friendly_name": "Kettle"]), state("sensor.kettle_power", "0", ["friendly_name": "Kettle Power"]),
             state("light.desk", "off", ["friendly_name": "Desk"]), state("automation.morning"), state("sensor.diag")],
            entities: [["ei": "light.ceiling", "ai": "living_room"], ["ei": "switch.kettle", "di": "dev1"], ["ei": "sensor.kettle_power", "di": "dev1"],
                       ["ei": "sensor.outside"], ["ei": "light.desk"], ["ei": "sensor.diag", "ec": 1]],
            devices: [["id": "dev1", "name": "Kettle"]], areas: [living]
        )
        let config = await StrategyExpander.expand(["strategy": ["type": "original-states"]], context: context)
        let cards = config["views"]?[0]?["cards"]?.arrayValue ?? []
        let titles = cards.compactMap { $0["title"]?.stringValue }
        // Areas first, then domains (sorted by translated name), then area-less devices.
        #expect(titles == ["Living Room", "Light", "Sensor", "Kettle"])
        #expect(cards[0]["entities"] == ["light.ceiling"])
        // Device cards name rows by the entity part only.
        #expect(cards[3]["entities"]?[0]?["name"] == ["type": "entity"])
        // Automations and diagnostic entities are left out.
        #expect(!"\(config)".contains("automation.morning") && !"\(config)".contains("sensor.diag"))
    }

    @Test func originalStatesSortsControlsBeforeSensorsAndBuildsFooter() {
        let context = makeContext([state("sensor.a", "1", ["friendly_name": "A"]), state("switch.b", "on", ["friendly_name": "B"]), state("scene.c")], entities: [])
        let cards = OriginalStatesStrategy.computeCards(["sensor.a", "switch.b", "scene.c"], options: ["title": "X"], context: context)
        #expect(cards.count == 1)
        #expect(cards[0]["entities"] == ["switch.b", "sensor.a"])
        #expect(cards[0]["footer"]?["type"] == "buttons")
    }

    @Test func originalStatesSpecialDomainsBecomeOwnCardsInGrid() {
        let context = makeContext([state("climate.hall", "heat", ["hvac_modes": ["off", "heat"]]), state("light.a")], entities: [])
        let cards = OriginalStatesStrategy.computeCards(["climate.hall", "light.a"], options: [:], context: context)
        #expect(cards.count == 1 && cards[0]["type"] == "grid")
        #expect(cards[0]["cards"]?[1]?["type"] == "thermostat")
        #expect(cards[0]["cards"]?[1]?["features"]?[0]?["type"] == "climate-hvac-modes")
    }

    @Test func emptyInstanceShowsEmptyState() async {
        let config = await StrategyExpander.expand(["strategy": ["type": "original-states"]], context: makeContext([], entities: []))
        #expect(config["views"]?[0]?["type"] == "panel")
        #expect(config["views"]?[0]?["cards"]?[0]?["type"] == "empty-state")
    }

    @Test func areasDashboardHasOverviewAndSubviews() async {
        let context = makeContext([state("light.ceiling", "on", ["supported_color_modes": ["brightness"]]), state("cover.blind", "open", ["device_class": "blind", "supported_features": 3])],
                                  entities: [["ei": "light.ceiling", "ai": "living_room"], ["ei": "cover.blind", "ai": "living_room"]],
                                  areas: [living, kitchen], floors: [["floor_id": "ground", "name": "Ground Floor", "level": 0]])
        let config = await StrategyExpander.expand(["strategy": ["type": "areas"]], context: context)
        let views = config["views"]?.arrayValue ?? []
        #expect(views.count == 3)
        #expect(views[1]["path"] == "areas-living_room" && views[1]["subview"] == true)
        // Overview: one section per floor plus "other areas"; area cards with area controls.
        let sections = views[0]["sections"]?.arrayValue ?? []
        #expect(sections.count == 2)
        #expect(sections[0]["cards"]?[0]?["heading"] == "Ground Floor")
        #expect(sections[0]["cards"]?[0]?["icon"] == "mdi:home-floor-0")
        #expect(sections[0]["cards"]?[1]?["features"]?[0]?["controls"] == ["light", "cover-blind"])
        // Area view: lights and covers groups with fitting tile features.
        let areaSections = views[1]["sections"]?.arrayValue ?? []
        #expect(areaSections.count == 2)
        #expect(areaSections[0]["cards"]?[1]?["features"]?[0]?["type"] == "light-brightness")
        #expect(areaSections[1]["cards"]?[1]?["features"]?[0]?["type"] == "cover-open-close")
    }

    @Test func parserAcceptsExpandedConfig() async {
        let context = makeContext([state("light.a")], entities: [["ei": "light.a", "ai": "kitchen"]], areas: [kitchen])
        let raw: JSONValue = ["strategy": ["type": "original-states"]]
        #expect(StrategyExpander.needsExpansion(raw))
        let parsed = DashboardParser().parse(await StrategyExpander.expand(raw, context: context))
        #expect(parsed.views.count == 1)
        #expect(parsed.views[0].cards.count == 1)
    }

    @Test func featureSupportFollowsSupportedFeatures() {
        #expect(CardFeatureSupport.supports("cover-position", state("cover.a", "open", ["supported_features": 4])))
        #expect(!CardFeatureSupport.supports("cover-position", state("cover.a", "open", ["supported_features": 3])))
        #expect(CardFeatureSupport.supports("light-brightness", state("light.a", "on", ["supported_color_modes": ["color_temp"]])))
        #expect(!CardFeatureSupport.supports("light-brightness", state("light.a", "on", ["supported_color_modes": ["onoff"]])))
        #expect(CardFeatureSupport.supports("trend-graph", state("sensor.t", "3", ["unit_of_measurement": "°C"])))
    }
}

/// Optional: strategies generated from a real instance (`HAUSMEISTER_STRATEGY_FIXTURE` with
/// states and registries). Prints a summary; never committed.
@Suite("Real strategy fixture", .enabled(if: ProcessInfo.processInfo.environment["HAUSMEISTER_STRATEGY_FIXTURE"] != nil))
struct RealStrategyFixtureTests {
    @Test func generatesFromRealInstance() async throws {
        let url = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HAUSMEISTER_STRATEGY_FIXTURE"]!)
        let json = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
        let states = (json["states"]?.arrayValue ?? []).compactMap(HAEntityState.init(json:))
        let registry = HARegistry(entitiesForDisplay: json["entities"] ?? [:], devices: json["devices"] ?? [], areas: json["areas"] ?? [], floors: json["floors"] ?? [])
        let context = StrategyContext(states: Dictionary(uniqueKeysWithValues: states.map { ($0.entityID, $0) }), registry: registry,
                                      translations: HATranslations(language: "de", json: json["titles"] ?? [:]), config: HAConfig(json: json["config"] ?? [:]))
        var full = context
        full.panels = ["home", "light", "climate", "security", "maintenance", "energy"]
        let configs: [(String, JSONValue)] = [("original-states", ["strategy": ["type": "original-states"]]), ("areas", ["strategy": ["type": "areas"]]),
                                              ("home", ["strategy": ["type": "home", "home_panel": true]])]
            + ["light", "climate", "security", "maintenance"].map { ($0, ["views": [["strategy": ["type": .string($0)]]]]) }
        for (type, raw) in configs {
            let expanded = await StrategyExpander.expand(raw, context: full)
            let parsed = DashboardParser().parse(expanded)
            print("== \(type): \(parsed.views.count) views")
            for view in parsed.views.prefix(4) {
                let cards = view.cards.map { "\($0.type)" } + view.sections.map { "section(\($0.cards.count))" }
                print("  \(view.title) [\(view.layout)]: \(cards.prefix(30).joined(separator: ", "))")
            }
            #expect(!parsed.views.isEmpty)
        }
    }
}

private func featureCard(_ json: JSONValue) -> CardConfig {
    DashboardParser().parse(["views": [["sections": [["cards": [json]]]]]]).views[0].sections[0].cards[0]
}

@Suite("Card features")
struct CardFeatureLayoutTests {
    @Test func inlineFeatureLayoutMatchesFrontend() {
        let inline = featureCard(["type": "tile", "features_position": "inline", "features": [["type": "a"], ["type": "b"], ["type": "c"]]])
        let layout = FeatureLayout(inline)
        #expect(layout.inlineCount == 1 && layout.belowCount == 2 && layout.columns == 2 && layout.rowsBelow == 1)
        #expect(CardSizing.defaultOptions(for: inline).rows == .count(2))
        let bottom = featureCard(["type": "tile", "features": [["type": "a"], ["type": "b"]]])
        #expect(CardSizing.defaultOptions(for: bottom).rows == .count(3))
        // Vertical tiles always place features at the bottom.
        let vertical = featureCard(["type": "tile", "vertical": true, "features_position": "inline", "features": [["type": "a"]]])
        #expect(FeatureLayout(vertical).position == "bottom")
    }

    @Test func areaCardSizeWithInlineControls() {
        let card = featureCard(["type": "area", "display_type": "compact", "features_position": "inline", "features": [["type": "area-controls"]]])
        let options = CardSizing.defaultOptions(for: card)
        #expect(options.rows == .count(1) && options.columns == .count(12))
    }
}
