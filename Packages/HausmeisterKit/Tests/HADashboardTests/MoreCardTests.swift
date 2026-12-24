import Foundation
import HACore
import Testing
@testable import HADashboard

private func card(_ json: JSONValue) -> CardConfig {
    DashboardParser().parse(["views": [["sections": [["cards": [json]]]]]]).views[0].sections[0].cards[0]
}

@Suite("Grid sizes of the remaining standard cards")
struct MoreCardSizingTests {
    @Test func usesFrontendGridOptions() {
        #expect(CardSizing.size(of: card(["type": "statistic", "entity": "sensor.a"])) == CardGridSize(columns: .count(6), rows: .count(2)))
        #expect(CardSizing.size(of: card(["type": "map"])) == CardGridSize(columns: .full, rows: .count(4)))
        #expect(CardSizing.size(of: card(["type": "logbook"])) == CardGridSize(columns: .count(12), rows: .count(6)))
        #expect(CardSizing.size(of: card(["type": "date", "date_size": "large"])) == CardGridSize(columns: .count(12), rows: .count(3)))
        #expect(CardSizing.size(of: card(["type": "alert", "vertical": true])) == CardGridSize(columns: .count(6), rows: .count(2)))
        #expect(CardSizing.size(of: card(["type": "shortcut"])) == CardGridSize(columns: .count(6), rows: .count(1)))
        #expect(CardSizing.size(of: card(["type": "area", "area": "kueche"])) == CardGridSize(columns: .count(6), rows: .count(3)))
        #expect(CardSizing.size(of: card(["type": "area", "area": "kueche", "display_type": "compact"])) == CardGridSize(columns: .count(6), rows: .count(1)))
        #expect(CardSizing.size(of: card(["type": "glance", "entities": ["light.a"]])) == CardGridSize(columns: .count(12), rows: .auto))
    }

    @Test func conditionalTakesTheSizeOfItsCard() {
        let conditional = card(["type": "conditional", "conditions": [], "card": ["type": "tile", "entity": "light.a"]])
        #expect(conditional.children.count == 1)
        #expect(CardSizing.size(of: conditional) == CardSizing.size(of: card(["type": "tile", "entity": "light.a"])))
    }

    @Test func runtimeCardsHaveStableIDs() {
        let parent = card(["type": "entity-filter", "entities": ["light.a"]]).id
        let a = DashboardParser().card(from: ["type": "entities", "entities": ["light.a"]], parent: parent)
        let b = DashboardParser().card(from: ["type": "entities", "entities": ["light.a"]], parent: parent)
        #expect(a?.id == b?.id)
        #expect(a?.type == "entities")
    }
}

@Suite("Card data parsing")
struct CardDataTests {
    @Test func parsesStatisticsWithMillisecondsAndISODates() {
        let rows = HAStatisticPoint.parse([
            "sensor.energy": [
                ["start": 1_700_000_000_000, "change": 1.5, "sum": 10],
                ["start": "2023-11-14T23:00:00+00:00", "mean": 21.2, "min": 19, "max": 23],
                ["no_start": true],
            ],
        ])
        let energy = rows["sensor.energy"] ?? []
        #expect(energy.count == 2)
        #expect(energy[0].start == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(energy[0].value("change") == 1.5)
        #expect(energy[1].value("mean") == 21.2)
        #expect(energy[1].value("sum") == nil)
    }

    @Test func parsesLogbookNewestFirst() {
        let entries = HALogbookEntry.parse([
            ["when": 100, "entity_id": "light.a", "state": "on"],
            ["when": 200, "entity_id": "light.a", "state": "off", "name": "Lampe"],
            ["state": "missing when"],
        ])
        #expect(entries.map(\.state) == ["off", "on"])
        #expect(entries.first?.name == "Lampe")
    }

    @Test func parsesTodoItems() {
        let items = HATodoItem.parse(["items": [
            ["uid": "1", "summary": "Milch", "status": "needs_action"],
            ["uid": "2", "summary": "Brot", "status": "completed", "due": "2026-12-24"],
            ["summary": "ohne uid"],
        ]])
        #expect(items.map(\.summary) == ["Milch", "Brot"])
        #expect(items[1].isCompleted && items[1].due == "2026-12-24")
    }
}

@Suite("Area registry")
struct AreaRegistryTests {
    @Test func findsEntitiesByOwnOrDeviceArea() {
        let registry = HARegistry(
            entitiesForDisplay: ["entities": [
                ["ei": "light.decke", "di": "dev1"],
                ["ei": "sensor.temp", "ai": "kueche"],
                ["ei": "sensor.diag", "ai": "kueche", "ec": 1],
                ["ei": "light.flur", "ai": "flur"],
            ]],
            devices: [["id": "dev1", "name": "Deckenlampe", "area_id": "kueche"]],
            areas: [["area_id": "kueche", "name": "Küche", "icon": "mdi:stove", "picture": "/api/image/serve/x/512x512"]]
        )
        let ids = registry.entityIDs(inArea: "kueche", among: ["light.decke", "sensor.temp", "sensor.diag", "light.flur"])
        #expect(ids == ["light.decke", "sensor.temp"])
        #expect(registry.areaDetails["kueche"]?.icon == "mdi:stove")
    }
}
