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
