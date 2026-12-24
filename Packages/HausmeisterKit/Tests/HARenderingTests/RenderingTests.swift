import Foundation
import HACore
import HADashboard
import Testing
@testable import HARendering

@Suite("Navigation paths")
struct NavigationTests {
    @Test func parsesDashboardPaths() {
        #expect(DashboardNavigationRequest(path: "/zimmer-buero/1", currentDashboard: "lovelace") == DashboardNavigationRequest(dashboard: "zimmer-buero", view: "1"))
        #expect(DashboardNavigationRequest(path: "/dashboard-kueche", currentDashboard: "lovelace")?.view == nil)
        #expect(DashboardNavigationRequest(path: "/config/automation", currentDashboard: "lovelace") == nil)
        #expect(DashboardNavigationRequest(path: "/lovelace/wohnen#popup", currentDashboard: "lovelace")?.view == "wohnen")
    }
}

@Suite("Markdown blocks")
struct MarkdownTests {
    @Test func splitsBlocks() {
        let blocks = MarkdownText.blocks("# Hallo Tablet\nWas geht\n\n- eins\n- zwei\n> Zitat<br>---")
        #expect(blocks.count == 6)
        if case .heading(let level, let text) = blocks[0] {
            #expect(level == 1)
            #expect(text == "Hallo Tablet")
        } else {
            Issue.record("expected heading")
        }
    }

    @Test func stripsHTML() {
        #expect(MarkdownText.stripHTML("<center><ha-icon icon=\"mdi:home\"></ha-icon> Hi</center>") == " Hi")
    }
}

@MainActor
@Suite("Card registry")
struct CardRegistryTests {
    @Test func registersPriorityOneCards() {
        let registry = CardRegistry.standard
        for type in ["tile", "heading", "entities", "button", "markdown", "grid", "vertical-stack", "horizontal-stack"] {
            #expect(registry.isSupported(type), "\(type)")
        }
        for type in ["custom:mushroom-light-card", "custom:mushroom-media-player-card", "custom:mushroom-climate-card",
                     "custom:mushroom-select-card", "custom:mushroom-chips-card", "custom:mushroom-template-card", "custom:bubble-card"] {
            #expect(registry.isSupported(type), "\(type)")
        }
        #expect(registry.isSupported("custom:firemote-card"))
        #expect(registry.isSupported("gauge") && registry.isSupported("calendar") && registry.isSupported("custom:ha-bambulab-print_status-card"))
        #expect(!registry.isSupported("custom:some-unknown-card"))
    }
}

@Suite("Translations")
struct TranslationTests {
    let translations = HATranslations(language: "de", resources: [
        "component.light.entity_component._.state.on": "Ein",
        "component.binary_sensor.entity_component.window.state.on": "Geöffnet",
        "component.binary_sensor.entity_component._.state.on": "Ein",
    ])

    @Test func translatesStates() {
        #expect(translations.displayState(HAEntityState(entityID: "light.a", state: "on")) == "Ein")
        #expect(translations.displayState(HAEntityState(entityID: "binary_sensor.w", state: "on", attributes: ["device_class": "window"])) == "Geöffnet")
        #expect(translations.displayState(HAEntityState(entityID: "light.a", state: "unavailable")) == "Nicht verfügbar")
        #expect(translations.displayState(HAEntityState(entityID: "sensor.t", state: "21.50", attributes: ["unit_of_measurement": "°C"]), locale: Locale(identifier: "de_DE")) == "21,50 °C")
        #expect(translations.displayState(HAEntityState(entityID: "sensor.h", state: "48", attributes: ["unit_of_measurement": "%"]), locale: Locale(identifier: "de_DE")) == "48 %")
    }
}

@Suite("Relative navigation")
struct RelativeNavigationTests {
    @Test func relativePathsTargetTheCurrentDashboard() {
        #expect(DashboardNavigationRequest(path: "areas-living", currentDashboard: "home") == DashboardNavigationRequest(dashboard: nil, view: "areas-living"))
        #expect(DashboardNavigationRequest(path: "media-players?historyBack=1", currentDashboard: "home")?.view == "media-players")
        #expect(DashboardNavigationRequest(path: "/light?historyBack=1", currentDashboard: "home") == DashboardNavigationRequest(dashboard: "light", view: nil))
        #expect(DashboardNavigationRequest(path: "/home/areas-living", currentDashboard: "light") == DashboardNavigationRequest(dashboard: "home", view: "areas-living"))
    }
}

@Suite("Entity rows and badges")
struct RowsAndBadgesTests {
    private func state(_ id: String, _ value: String, _ attributes: [String: JSONValue] = [:]) -> HAEntityState {
        HAEntityState(json: ["entity_id": .string(id), "state": .string(value), "attributes": .object(attributes)])!
    }

    @Test func rowTypeForcesDomainBehaviour() {
        #expect(EntityRowKind.domain(type: nil, entityID: "light.a") == "light")
        #expect(EntityRowKind.domain(type: "input-number-entity", entityID: "sensor.a") == "input_number")
        #expect(EntityRowKind.domain(type: "simple-entity", entityID: "light.a") == "simple")
        #expect(EntityRowKind.toggleDomains.contains("vacuum") && !EntityRowKind.toggleDomains.contains("valve"))
    }

    @Test func timerAndTimestampFormatting() {
        #expect(RowFormat.seconds("0:05:30") == 330)
        #expect(RowFormat.duration(330) == "5:30")
        #expect(RowFormat.duration(3725) == "1:02:05")
    }

    @Test func alertStatesFollowTheFrontend() {
        #expect(AlertBadge.activeStates("lock.door") == ["jammed", "unlocked", "open"])
        #expect(AlertBadge.activeStates("binary_sensor.smoke") == ["on"])
    }

    @Test func powerTotalPrefersHomeRateElseBalance() {
        var prefs = EnergyPreferences(json: ["energy_sources": [
            ["type": "grid", "stat_energy_from": "sensor.grid_in", "stat_rate": "sensor.grid_power"],
            ["type": "solar", "stat_energy_from": "sensor.solar", "stat_rate": "sensor.solar_power"],
        ]])
        let states = ["sensor.grid_power": state("sensor.grid_power", "-0.2", ["unit_of_measurement": "kW"]),
                      "sensor.solar_power": state("sensor.solar_power", "900", ["unit_of_measurement": "W"])]
        #expect(EnergyTotalBadge.totalPower(prefs) { states[$0] } == 700)
        prefs = EnergyPreferences(json: ["energy_sources": [["type": "water", "stat_rate": "sensor.a"], ["type": "water", "stat_rate": "sensor.b"]]])
        let flows = ["sensor.a": state("sensor.a", "6", ["unit_of_measurement": "L/min"]), "sensor.b": state("sensor.b", "0.06", ["unit_of_measurement": "m³/h"])]
        let total = EnergyTotalBadge.totalFlow(.water, prefs) { flows[$0] }
        #expect(abs(total.0 - 7) < 0.0001 && total.1 == "L/min")
    }
}
