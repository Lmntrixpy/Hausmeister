import Foundation
import HACore
import Testing
@testable import HADashboard

private func card(_ json: JSONValue) -> CardConfig {
    DashboardParser().parse(["views": [["sections": [["cards": [json]]]]]]).views[0].sections[0].cards[0]
}

/// Registry shaped like the real server's `list_for_display` / `device_registry/list` answers.
private let registry = HARegistry(
    entitiesForDisplay: ["entities": [
        ["ei": "sensor.tankstelle_hauptstr_1_super_e10", "di": "dev-station", "en": "Super E10"],
        ["ei": "sensor.printer_progress", "di": "dev-printer", "tk": "print_progress", "pl": "bambu_lab"],
        ["ei": "light.printer_chamber", "di": "dev-printer", "tk": "chamber_light"],
        ["ei": "sensor.other_progress", "di": "dev-other", "tk": "print_progress"],
        ["ei": "light.kitchen", "ai": "kitchen"],
    ]],
    devices: [
        ["id": "dev-station", "name": "Tankstelle", "name_by_user": "Tankstelle Hauptstr. 1", "area_id": "street"],
        ["id": "dev-printer", "name": "Bambuheini A1"],
    ],
    areas: [["area_id": "kitchen", "name": "Küche"], ["area_id": "street", "name": "Straße"]]
)

@Suite("Entity naming")
struct EntityNamingTests {
    @Test func nameParts() {
        let parts: JSONValue = [["type": "text", "text": "Super E10"], ["type": "device"]]
        #expect(EntityNaming.name(parts, entityID: "sensor.tankstelle_hauptstr_1_super_e10", state: nil, registry: registry) == "Super E10 Tankstelle Hauptstr. 1")
        let entityAndArea: JSONValue = [["type": "entity"], ["type": "area"]]
        #expect(EntityNaming.name(entityAndArea, entityID: "sensor.tankstelle_hauptstr_1_super_e10", state: nil, registry: registry) == "Super E10 Straße")
        #expect(EntityNaming.name([["type": "area"]], entityID: "light.kitchen", state: nil, registry: registry) == "Küche")
    }

    @Test func plainAndFallback() {
        #expect(EntityNaming.name("Wohnzimmer", entityID: nil, state: nil, registry: .empty) == "Wohnzimmer")
        #expect(EntityNaming.name(nil, entityID: "light.x", state: nil, registry: registry) == nil)
        #expect(EntityNaming.displayName(nil, entityID: "light.x", state: nil, registry: registry) == "light.x")
        // Unknown device: part is dropped instead of failing the whole name.
        #expect(EntityNaming.name([["type": "text", "text": "A"], ["type": "device"]], entityID: "light.x", state: nil, registry: registry) == "A")
    }
}

@Suite("Gauge")
struct GaugeTests {
    @Test func legacySeverity() {
        // From the real dashboard: max 40, green 20 / yellow 10 / red 0.
        let model = GaugeModel(card(["type": "gauge", "entity": "sensor.t", "max": 40, "severity": ["green": 20, "yellow": 10, "red": 0]]))
        #expect(model.color(for: 5) == "red")
        #expect(model.color(for: 10) == "yellow")
        #expect(model.color(for: 39) == "green")
        #expect(model.fraction(20) == 0.5)
        #expect(model.fraction(80) == 1)
    }

    @Test func needleLevelsAndSegments() {
        let needle = GaugeModel(card(["type": "gauge", "min": 1, "max": 2.5, "needle": true, "severity": ["green": 0, "yellow": 1.7, "red": 1.95]]))
        #expect(needle.color(for: 2) == nil)
        #expect(needle.levels.map(\.from) == [0, 1.7, 1.95])
        let segments = GaugeModel(card(["type": "gauge", "segments": [["from": 50, "color": "#ff0000"], ["from": 0, "color": "#00ff00"]]]))
        #expect(segments.color(for: 10) == "#00ff00")
        #expect(segments.color(for: 70) == "#ff0000")
        #expect(GaugeModel(card(["type": "gauge"])).color(for: 50) == "normal")
    }
}

@Suite("Sensor graph")
struct SensorGraphTests {
    @Test func bucketsHoldValuesBetweenChanges() {
        let start = Date(timeIntervalSince1970: 0)
        let end = start.addingTimeInterval(4 * 3600)
        let points = [
            HAHistoryPoint(state: "10", lastChanged: start.addingTimeInterval(-60)),
            HAHistoryPoint(state: "20", lastChanged: start.addingTimeInterval(3600 + 10)),
            HAHistoryPoint(state: "30", lastChanged: start.addingTimeInterval(3600 + 20)),
            HAHistoryPoint(state: "unavailable", lastChanged: start.addingTimeInterval(3 * 3600)),
        ]
        #expect(SensorGraphModel.buckets(points, start: start, end: end, hoursToShow: 4, detail: 1) == [10, 25, 25, 25])
        #expect(SensorGraphModel.buckets(points, start: start, end: end, hoursToShow: 4, detail: 2).count == 24)
    }

    @Test func yRangeHonoursLimits() {
        let range = SensorGraphModel.yRange([10, 20], limitMin: 0, limitMax: nil)
        #expect(range.lowerBound == 0)
        #expect(range.upperBound == 22)
        #expect(SensorGraphModel.yRange([5, 5], limitMin: nil, limitMax: nil).contains(5))
    }

    @Test func compressedHistory() {
        let json: JSONValue = ["sensor.a": [["s": "21.5", "lu": 1_798_041_630.5], ["s": "22", "lc": 1_798_041_700, "lu": 1_798_041_800]]]
        let parsed = HAHistoryPoint.parseCompressed(json)["sensor.a"]
        #expect(parsed?.map(\.state) == ["21.5", "22"])
        #expect(parsed?.last?.lastChanged == Date(timeIntervalSince1970: 1_798_041_700))
    }
}

@Suite("Registry & data cards")
struct RegistryCardTests {
    @Test func bambuEntitiesByTranslationKey() {
        let printer = BambuPrinterEntities(deviceID: "dev-printer", registry: registry)
        #expect(printer.progress == "sensor.printer_progress")
        #expect(printer.chamberLight == "light.printer_chamber")
        #expect(printer.camera == nil)
        #expect(registry.device(of: "sensor.printer_progress")?.name == "Bambuheini A1")
    }

    @Test func calendarEvents() {
        let berlin = TimeZone(identifier: "Europe/Berlin")!
        let allDay = HACalendarEvent(json: ["summary": "Restmüll", "start": ["date": "2026-12-28"], "end": ["date": "2026-12-29"], "uid": "1"], calendar: "calendar.muell", timeZone: berlin)
        #expect(allDay?.isAllDay == true)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = berlin
        #expect(allDay.map { calendar.dateComponents([.day, .hour], from: $0.start) } == DateComponents(day: 28, hour: 0))
        let timed = HACalendarEvent(json: ["summary": "Termin", "start": ["dateTime": "2026-12-28T10:00:00+01:00"], "end": ["dateTime": "2026-12-28T11:00:00+01:00"]], calendar: "calendar.a")
        #expect(timed?.isAllDay == false)
        #expect(timed.map { $0.end.timeIntervalSince($0.start) } == 3600)
        #expect(HACalendarEvent(json: ["start": ["date": "2026-12-28"]], calendar: "c") == nil)
    }

    @Test func clockAndCalendarSizes() {
        #expect(CardSizing.size(of: card(["type": "clock", "clock_size": "large"])) == CardGridSize(columns: .count(6), rows: .count(2)))
        #expect(CardSizing.size(of: card(["type": "clock", "clock_size": "large", "grid_options": ["columns": 12, "rows": 3]])) == CardGridSize(columns: .count(12), rows: .count(3)))
        #expect(CardSizing.size(of: card(["type": "calendar"])) == CardGridSize(columns: .count(12), rows: .count(6)))
    }
}

@Suite("Display precision")
struct DisplayPrecisionTests {
    @Test func registryPrecisionRoundsNumbers() throws {
        let state = try #require(HAEntityState(json: ["entity_id": "sensor.lux", "state": "1.471457", "attributes": ["unit_of_measurement": "lx"], "last_changed": "2026-12-24T08:00:00+00:00", "last_updated": "2026-12-24T08:00:00+00:00"]))
        let registry = HARegistry(entitiesForDisplay: ["entities": [["ei": "sensor.lux", "dp": 1]]], devices: [], areas: [])
        let translations = HATranslations.empty
        let german = Locale(identifier: "de_DE")
        #expect(translations.displayState(state, precision: registry.entities["sensor.lux"]?.displayPrecision, locale: german) == "1,5 lx")
        #expect(translations.displayState(state, locale: german) == "1,471457 lx")
    }
}
