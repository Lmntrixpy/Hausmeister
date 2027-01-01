import Foundation
import HACore
import Testing
@testable import HADashboard

@Suite("Grid auto placement")
struct GridAutoPlacementTests {
    typealias Item = GridAutoPlacement.Item

    @Test func fillsRowsLeftToRight() {
        let placements = GridAutoPlacement.place([Item(columnSpan: 6), Item(columnSpan: 6), Item(columnSpan: 12)], columns: 12)
        #expect(placements == [
            GridPlacement(column: 0, row: 0, columnSpan: 6, rowSpan: 1),
            GridPlacement(column: 6, row: 0, columnSpan: 6, rowSpan: 1),
            GridPlacement(column: 0, row: 1, columnSpan: 12, rowSpan: 1),
        ])
    }

    @Test func multiRowItemsLeaveRoomBeside() {
        // tile (6×1), sensor (6×2), tile (6×1) → the second tile goes below the first.
        let placements = GridAutoPlacement.place([Item(columnSpan: 6), Item(columnSpan: 6, rowSpan: 2), Item(columnSpan: 6)], columns: 12)
        #expect(placements[2] == GridPlacement(column: 0, row: 1, columnSpan: 6, rowSpan: 1))
    }

    @Test func sparseFlowLeavesHolesDenseFillsThem() {
        let items = [Item(columnSpan: 8), Item(columnSpan: 8), Item(columnSpan: 4)]
        let sparse = GridAutoPlacement.place(items, columns: 12)
        #expect(sparse[2] == GridPlacement(column: 8, row: 1, columnSpan: 4, rowSpan: 1))
        let dense = GridAutoPlacement.place(items, columns: 12, dense: true)
        #expect(dense[2] == GridPlacement(column: 8, row: 0, columnSpan: 4, rowSpan: 1))
    }

    @Test func clampsSpansAndHandlesFullWidth() {
        let placements = GridAutoPlacement.place([Item(columnSpan: 3), Item(columnSpan: 30), Item(columnSpan: 1, fullWidth: true)], columns: 12)
        #expect(placements[1] == GridPlacement(column: 0, row: 1, columnSpan: 12, rowSpan: 1))
        #expect(placements[2] == GridPlacement(column: 0, row: 2, columnSpan: 12, rowSpan: 1))
    }
}

@Suite("Card sizing")
struct CardSizingTests {
    func card(_ json: JSONValue) -> CardConfig {
        DashboardParser().parse(["views": [["sections": [["cards": [json]]]]]]).views[0].sections[0].cards[0]
    }

    @Test func usesFrontendDefaults() {
        #expect(CardSizing.size(of: card(["type": "tile", "entity": "light.a"])) == CardGridSize(columns: .count(6), rows: .count(1)))
        #expect(CardSizing.size(of: card(["type": "tile", "entity": "light.a", "vertical": true])) == CardGridSize(columns: .count(6), rows: .count(2)))
        #expect(CardSizing.size(of: card(["type": "heading"])) == CardGridSize(columns: .full, rows: .auto))
        #expect(CardSizing.size(of: card(["type": "entities"])) == CardGridSize(columns: .count(12), rows: .auto))
        #expect(CardSizing.size(of: card(["type": "sensor", "entity": "sensor.a"])) == CardGridSize(columns: .count(6), rows: .count(2)))
        #expect(CardSizing.size(of: card(["type": "button", "entity": "light.a"])) == CardGridSize(columns: .count(6), rows: .count(2)))
        #expect(CardSizing.size(of: card(["type": "button", "show_name": false, "show_state": false])) == CardGridSize(columns: .count(3), rows: .count(1)))
        #expect(CardSizing.size(of: card(["type": "thermostat", "entity": "climate.a"])) == CardGridSize(columns: .count(12), rows: .count(5)))
        #expect(CardSizing.size(of: card(["type": "custom:whatever"])) == CardSizing.defaultSize)
    }

    @Test func configOverridesKeyByKeyAndIsClamped() {
        // Only columns overridden: rows keep the tile default.
        #expect(CardSizing.size(of: card(["type": "tile", "grid_options": ["columns": 12]])) == CardGridSize(columns: .count(12), rows: .count(1)))
        // min_columns of a tile is 6 → 3 is clamped up.
        #expect(CardSizing.size(of: card(["type": "tile", "grid_options": ["columns": 3]])).columns == .count(6))
        #expect(CardSizing.size(of: card(["type": "sensor", "grid_options": ["columns": 12, "rows": 2]])) == CardGridSize(columns: .count(12), rows: .count(2)))
        #expect(CardSizing.size(of: card(["type": "entities", "grid_options": ["columns": "full"]])).columns == .full)
    }
}

@Suite("Sections view metrics")
struct SectionsViewMetricsTests {
    @Test func phoneShowsOneColumnWithNarrowGap() {
        let metrics = SectionsViewMetrics(width: 393, maxColumns: 4, totalSectionSpan: 4)
        #expect(metrics.columnCount == 1)
        #expect(metrics.columnGap == 8)
    }

    @Test func tabletAndDesktopColumns() {
        #expect(SectionsViewMetrics(width: 1024, maxColumns: 4, totalSectionSpan: 4).columnCount == 2)
        #expect(SectionsViewMetrics(width: 1366, maxColumns: 4, totalSectionSpan: 4).columnCount == 3)
        #expect(SectionsViewMetrics(width: 2000, maxColumns: 4, totalSectionSpan: 6).columnCount == 4)
        // Never more columns than max_columns or than there are sections.
        #expect(SectionsViewMetrics(width: 2000, maxColumns: 2, totalSectionSpan: 6).columnCount == 2)
        #expect(SectionsViewMetrics(width: 2000, maxColumns: 4, totalSectionSpan: 1).columnCount == 1)
        #expect(SectionsViewMetrics(width: 1366, maxColumns: 4, totalSectionSpan: 4).maxContentWidth == 3 * 500 + 2 * 32)
    }

    @Test func masonryMatchesFrontend() {
        #expect(MasonryDistribution.columnCount(width: 390) == 1)
        #expect(MasonryDistribution.columnCount(width: 820) == 2)
        #expect(MasonryDistribution.columnCount(width: 1366) == 4)
        // First column with size < 5, else the smallest column.
        #expect(MasonryDistribution.distribute(sizes: [3, 3, 2, 4], columns: 3) == [[0, 1], [2, 3]])
        #expect(MasonryDistribution.distribute(sizes: [6, 6, 6, 1], columns: 3) == [[0, 3], [1], [2]])
        #expect(MasonryDistribution.distribute(sizes: [1], columns: 4) == [[0]])
    }
}

@Suite("Visibility conditions")
struct VisibilityConditionTests {
    let states: [String: HAEntityState] = [
        "switch.printer": HAEntityState(entityID: "switch.printer", state: "on"),
        "sensor.temp": HAEntityState(entityID: "sensor.temp", state: "21.5", attributes: ["unit": "°C"]),
        "sensor.limit": HAEntityState(entityID: "sensor.limit", state: "20"),
        "light.a": HAEntityState(entityID: "light.a", state: "off", attributes: ["brightness": 10]),
    ]

    func context(width: Double = 390, user: String? = "u1", columns: Int? = 1, now: Date = Date()) -> ConditionContext {
        let states = states
        return ConditionContext(state: { states[$0] }, userID: user, screenWidth: width, viewColumns: columns, now: now, calendar: Calendar(identifier: .gregorian))
    }

    func check(_ json: JSONValue, _ context: ConditionContext? = nil) -> Bool {
        VisibilityCondition.allMet(VisibilityCondition.parse([json]), in: context ?? self.context())
    }

    @Test func stateConditions() {
        #expect(check(["condition": "state", "entity": "switch.printer", "state": "on"]))
        #expect(!check(["condition": "state", "entity": "switch.printer", "state": "off"]))
        #expect(check(["condition": "state", "entity": "switch.printer", "state_not": ["off", "unavailable"]]))
        #expect(check(["condition": "state", "entity": "light.a", "attribute": "brightness", "state": "10"]))
        #expect(!check(["condition": "state", "entity": "sensor.missing", "state": "on"]))
        // Legacy conditional-card syntax.
        #expect(check(["entity": "switch.printer", "state": "on"]))
    }

    @Test func numericStateConditions() {
        #expect(check(["condition": "numeric_state", "entity": "sensor.temp", "above": 20, "below": 22]))
        #expect(!check(["condition": "numeric_state", "entity": "sensor.temp", "above": 22]))
        #expect(check(["condition": "numeric_state", "entity": "sensor.temp", "above": "sensor.limit"]))
        #expect(!check(["condition": "numeric_state", "entity": "switch.printer", "above": 0]))
    }

    @Test func screenUserAndColumns() {
        let mobile: JSONValue = ["condition": "screen", "media_query": "(max-width: 767px)"]
        let desktop: JSONValue = ["condition": "screen", "media_query": "(min-width: 1024px)"]
        #expect(check(mobile))
        #expect(!check(desktop))
        #expect(check(desktop, context(width: 1366)))
        #expect(check(["condition": "user", "users": ["u1"]]))
        #expect(!check(["condition": "user", "users": ["u2"]]))
        #expect(check(["condition": "view_columns", "max": 1]))
        #expect(!check(["condition": "view_columns", "min": 2]))
    }

    @Test func logicalConditions() {
        let on: JSONValue = ["condition": "state", "entity": "switch.printer", "state": "on"]
        let off: JSONValue = ["condition": "state", "entity": "switch.printer", "state": "off"]
        #expect(check(["condition": "or", "conditions": [off, on]]))
        #expect(!check(["condition": "and", "conditions": [off, on]]))
        #expect(check(["condition": "not", "conditions": [off]]))
        #expect(check(["condition": "sun", "after": "sunset"])) // unsupported → visible
    }

    @Test func timeCondition() throws {
        var components = DateComponents(year: 2026, month: 12, day: 24, hour: 22, minute: 30) // Thursday
        components.timeZone = .current
        let date = try #require(Calendar(identifier: .gregorian).date(from: components))
        #expect(check(["condition": "time", "after": "22:00", "before": "06:00"], context(now: date)))
        #expect(!check(["condition": "time", "after": "08:00", "before": "20:00"], context(now: date)))
        #expect(check(["condition": "time", "weekdays": ["thu"]], context(now: date)))
        #expect(!check(["condition": "time", "weekdays": ["mon", "tue"]], context(now: date)))
    }
}

@Suite("Card actions")
struct CardActionTests {
    @Test func parsesActions() {
        #expect(CardAction.parse(["action": "toggle"]).kind == .toggle)
        #expect(CardAction.parse(["action": "assist", "pipeline_id": "last_used", "start_listening": true]).kind
            == .assist(pipeline: "last_used", startsListening: true))
        #expect(CardAction.parse(nil, fallback: CardAction(kind: .moreInfo(entity: nil))).kind == .moreInfo(entity: nil))
        #expect(CardAction.parse(["action": "navigate", "navigation_path": "/lovelace/1"]).kind == .navigate(path: "/lovelace/1"))
        #expect(CardAction.parse(["action": "perform-action", "perform_action": "light.turn_on", "data": ["brightness_pct": 50], "target": ["entity_id": "light.a"]]).kind
            == .performAction(domain: "light", service: "turn_on", data: ["brightness_pct": 50], target: ["entity_id": "light.a"]))
        // Legacy call-service syntax.
        #expect(CardAction.parse(["action": "call-service", "service": "script.turn_on", "service_data": ["entity_id": "script.x"]]).kind
            == .performAction(domain: "script", service: "turn_on", data: ["entity_id": "script.x"], target: [:]))
        #expect(CardAction.parse(["action": "none"]).isNone)
        #expect(CardAction.parse(["action": "navigate"]).isNone) // incomplete
    }

    @Test func confirmationExemptions() {
        let action = CardAction.parse(["action": "toggle", "confirmation": ["text": "Sicher?", "exemptions": [["user": "admin"]]]])
        #expect(action.requiresConfirmation(for: "tablet"))
        #expect(!action.requiresConfirmation(for: "admin"))
        #expect(!CardAction.parse(["action": "toggle"]).requiresConfirmation(for: nil))
    }

    @Test func togglesLikeTheFrontend() {
        let services: [String: Set<String>] = ["light": ["turn_on", "turn_off", "toggle"], "lock": ["lock", "unlock"], "cover": ["open_cover", "close_cover"]]
        #expect(ToggleResolver.serviceCall(for: "light.a", currentState: "on", services: services) == HAServiceCall(domain: "light", service: "toggle", entityID: "light.a"))
        #expect(ToggleResolver.serviceCall(for: "lock.door", currentState: "locked", services: services).service == "unlock")
        #expect(ToggleResolver.serviceCall(for: "lock.door", currentState: "unlocked", services: services).service == "lock")
        #expect(ToggleResolver.serviceCall(for: "cover.blind", currentState: "open", services: services).service == "close_cover")
        #expect(ToggleResolver.serviceCall(for: "scene.movie", currentState: "x", services: [:]).service == "turn_on")
        #expect(ToggleResolver.serviceCall(for: "button.restart", currentState: "x", services: [:]).service == "press")
        let group = ToggleResolver.serviceCall(for: "group.lights", currentState: "off", services: [:])
        #expect(group.domain == "homeassistant" && group.service == "turn_on")
        #expect(ToggleResolver.supportsDefaultIconToggle("switch.x"))
        #expect(ToggleResolver.supportsDefaultIconToggle("scene.x"))
        #expect(!ToggleResolver.supportsDefaultIconToggle("sensor.x"))
    }
}

@Suite("Real dashboard fixture", .enabled(if: ProcessInfo.processInfo.environment["HAUSMEISTER_FIXTURE"] != nil))
struct FixtureTests {
    /// Parses a dump of real `lovelace/config` results (kept outside the repository).
    @Test func parsesAllDashboardsOfFixture() throws {
        let url = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HAUSMEISTER_FIXTURE"]!)
        let json = try JSONValue.parse(Data(contentsOf: url))
        var cards = 0
        for (_, response) in json["configs"]?.objectValue ?? [:] {
            guard let result = response["result"] else { continue }
            let config = DashboardParser().parse(result)
            for view in config.views {
                for section in view.sections {
                    for card in section.cards {
                        cards += 1
                        _ = CardSizing.size(of: card)
                        _ = VisibilityCondition.parse(card.visibility)
                    }
                    let sizes = section.cards.map { CardSizing.size(of: $0) }
                    let placements = GridAutoPlacement.place(sizes.map { GridAutoPlacement.Item(columnSpan: 12, rowSpan: $0.rows == .auto ? 1 : 1) }, columns: 12)
                    #expect(placements.count == section.cards.count)
                }
            }
        }
        #expect(cards > 0)
    }
}
