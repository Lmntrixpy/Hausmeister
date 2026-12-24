import Foundation
import HACore
import Testing
@testable import HADashboard

@Suite("Energy panel strategy")
struct EnergyStrategyTests {
    private let prefs = EnergyPreferences(json: ["energy_sources": [
        ["type": "solar", "stat_energy_from": "sensor.pv_energy", "stat_rate": "sensor.pv_power"],
        ["type": "grid", "stat_energy_from": "sensor.grid_in", "stat_energy_to": "sensor.grid_out", "power_config": ["stat_rate": "sensor.grid_power"]],
    ], "device_consumption": [["stat_consumption": "sensor.fridge_energy", "stat_rate": "sensor.fridge_power"]]])

    private func cardTypes(_ view: ViewConfig) -> [String] {
        view.sections.flatMap { $0.cards.map(\.type) }
    }

    @Test func listsTheEnergyPanelAfterDashboards() {
        let list = DashboardParser().parseDashboards(panels: [
            "energy": ["component_name": "energy", "url_path": "energy", "title": "energy"],
            "lovelace": ["component_name": "lovelace", "url_path": "lovelace", "config": ["mode": "storage"]],
            "zimmer-buero": ["component_name": "lovelace", "url_path": "zimmer-buero", "title": "Büro", "config": ["mode": "storage"]],
            "history": ["component_name": "history", "url_path": "history"],
        ])
        #expect(list.map(\.urlPath) == ["lovelace", "zimmer-buero", "energy"])
        #expect(list.last?.mode == .energy && list.last?.title == "Energie")
    }

    @Test func buildsViewsFromTheCardCatalog() {
        let config = DashboardParser().parse(EnergyStrategy.config(prefs))
        #expect(config.views.map(\.path) == ["overview", "electricity", "now"])
        let electricity = config.views[1]
        let types = cardTypes(electricity)
        #expect(types.prefix(2) == ["energy-date-selection", "energy-compare"])
        for expected in ["energy-distribution", "energy-grid-balance", "energy-grid-neutrality-gauge", "energy-solar-consumed-gauge",
                         "energy-self-sufficiency-gauge", "energy-carbon-consumed-gauge", "energy-usage-graph", "energy-solar-graph",
                         "energy-sources-table", "energy-devices-detail-graph", "energy-devices-graph", "energy-sankey"] {
            #expect(types.contains(expected), "\(expected)")
        }
        #expect(cardTypes(config.views[2]) == ["power-sources-graph", "power-sankey"])
        #expect(config.views[2].sections.first?.cards.first?["collection_key"]?.stringValue == EnergyStrategy.powerCollectionKey)
    }

    @Test func showsASetupHintWithoutConfiguration() {
        let config = DashboardParser().parse(EnergyStrategy.config(.empty))
        #expect(config.views.count == 1)
        #expect(config.views[0].cards.first?.type == "markdown")
    }

    @Test func addsGasAndWaterViews() {
        let prefs = EnergyPreferences(json: ["energy_sources": [
            ["type": "gas", "stat_energy_from": "sensor.gas"], ["type": "water", "stat_energy_from": "sensor.water"],
        ]])
        let config = DashboardParser().parse(EnergyStrategy.config(prefs))
        #expect(config.views.map(\.path) == ["overview", "gas", "water"])
    }
}
