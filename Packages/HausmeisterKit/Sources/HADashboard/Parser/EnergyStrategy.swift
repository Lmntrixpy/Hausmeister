import Foundation
import HACore

/// The energy panel's dashboard (`energy-dashboard-strategy` and its view strategies of
/// the frontend): views and cards derived from the energy preferences, using the same card
/// catalog (`energy-cards.ts`). The views are laid out for one column of sections, with the
/// period selection on top (the frontend puts it in a footer and the gauges in a sidebar
/// on large screens).
public enum EnergyStrategy {
    public static let collectionKey = "energy_dashboard"
    public static let powerCollectionKey = "energy_dashboard_now"

    // Applicability helpers of `energy-cards.ts`.
    static func hasGrid(_ p: EnergyPreferences) -> Bool { p.sources(.grid).contains { $0.statEnergyFrom != nil || $0.statEnergyTo != nil } }
    static func hasReturn(_ p: EnergyPreferences) -> Bool { p.sources(.grid).contains { $0.statEnergyTo != nil } }
    static func hasSolar(_ p: EnergyPreferences) -> Bool { !p.sources(.solar).isEmpty }
    static func hasHome(_ p: EnergyPreferences) -> Bool { !p.sources(.home).isEmpty }
    static func hasBattery(_ p: EnergyPreferences) -> Bool { p.hasBattery }
    static func hasEnergy(_ p: EnergyPreferences) -> Bool { hasGrid(p) || hasSolar(p) || hasBattery(p) || hasHome(p) }
    static func hasGas(_ p: EnergyPreferences) -> Bool { !p.sources(.gas).isEmpty }
    static func hasWater(_ p: EnergyPreferences) -> Bool { !p.sources(.water).isEmpty }
    static func hasPowerSources(_ p: EnergyPreferences) -> Bool {
        p.sources.contains { [.home, .solar, .battery, .grid].contains($0.type) && $0.statRate != nil }
    }
    static func hasPowerDevices(_ p: EnergyPreferences) -> Bool { p.devices.contains { $0.statRate != nil } }
    static func hasNowContent(_ p: EnergyPreferences) -> Bool {
        hasPowerSources(p) || hasPowerDevices(p) || p.waterDevices.contains { $0.statRate != nil } || p.gasDevices.contains { $0.statRate != nil }
            || p.sources(.water).contains { $0.statRate != nil } || p.sources(.gas).contains { $0.statRate != nil }
    }

    /// The generated dashboard config (`lovelace/config` shape).
    public static func config(_ prefs: EnergyPreferences) -> JSONValue {
        let hasDevices = !prefs.devices.isEmpty
        let gas = hasGas(prefs) || !prefs.gasDevices.isEmpty
        let water = hasWater(prefs) || !prefs.waterDevices.isEmpty
        guard hasEnergy(prefs) || hasDevices || gas || water else {
            return ["title": .string(String(localized: "Energie")), "views": [[
                "title": .string(String(localized: "Energie")), "path": "setup", "type": "panel",
                "cards": [["type": "markdown", "content": .string(String(localized: "Das Energie-Dashboard ist noch nicht eingerichtet. Richte es in Home Assistant unter **Einstellungen → Dashboards → Energie** ein."))]],
            ]]]
        }
        var views: [JSONValue] = []
        if hasPowerSources(prefs) || [hasEnergy(prefs), gas, water].filter({ $0 }).count > 1 {
            views.append(overview(prefs))
        }
        if hasEnergy(prefs) || hasDevices { views.append(electricity(prefs)) }
        if gas { views.append(meterView(prefs, type: .gas)) }
        if water { views.append(meterView(prefs, type: .water)) }
        if hasNowContent(prefs) { views.append(now(prefs)) }
        return ["title": .string(String(localized: "Energie")), "views": .array(views)]
    }

    private static func card(_ type: String, title: String? = nil, key: String = collectionKey, extra: [String: JSONValue] = [:]) -> JSONValue {
        var card: [String: JSONValue] = ["type": .string(type), "collection_key": .string(key)]
        if let title { card["title"] = .string(title) }
        card["grid_options"] = ["columns": "full"]
        return .object(card.merging(extra) { _, new in new })
    }

    private static func section(_ cards: [JSONValue], span: Int = 1) -> JSONValue {
        ["type": "grid", "column_span": .number(Double(span)), "cards": .array(cards)]
    }

    private static func view(_ title: String, path: String, icon: String, sections: [JSONValue], key: String = collectionKey, combinable: Bool = false) -> JSONValue {
        let selector: [JSONValue] = key == collectionKey ? [section([card("energy-date-selection", key: key, extra: combinable ? ["show_combine_sources": true] : [:]), card("energy-compare", key: key)], span: 3)] : []
        return ["title": .string(title), "path": .string(path), "icon": .string(icon), "type": "sections",
                "max_columns": 3, "dense_section_placement": true, "sections": .array(selector + sections)]
    }

    static func overview(_ p: EnergyPreferences) -> JSONValue {
        var sections: [JSONValue] = []
        if hasGrid(p) || hasBattery(p) || hasSolar(p) { sections.append(section([card("energy-distribution", title: String(localized: "Energieverteilung"))])) }
        if !p.sources.isEmpty { sections.append(section([card("energy-sources-table", title: String(localized: "Energiequellen"), extra: ["show_only_totals": true])])) }
        if hasPowerSources(p) { sections.append(section([card("power-sources-graph", title: String(localized: "Leistung"), extra: ["show_legend": false])])) }
        if hasGrid(p) || hasBattery(p) || hasHome(p) { sections.append(section([card("energy-usage-graph", title: String(localized: "Energieverbrauch"), extra: ["combine_sources": true])])) }
        if hasGas(p) || !p.gasDevices.isEmpty {
            sections.append(section([hasGas(p) ? card("energy-gas-graph", title: String(localized: "Gasverbrauch"), extra: ["combine_sources": true]) : card("gas-sankey", title: String(localized: "Gasfluss"))]))
        }
        if hasWater(p) || !p.waterDevices.isEmpty {
            sections.append(section([hasWater(p) ? card("energy-water-graph", title: String(localized: "Wasserverbrauch"), extra: ["combine_sources": true]) : card("water-sankey", title: String(localized: "Wasserfluss"))]))
        }
        return view(String(localized: "Übersicht"), path: "overview", icon: "mdi:view-dashboard", sections: sections)
    }

    static func electricity(_ p: EnergyPreferences) -> JSONValue {
        var sections: [JSONValue] = []
        if hasGrid(p) || hasBattery(p) || hasSolar(p) { sections.append(section([card("energy-distribution", title: String(localized: "Energieverteilung"))])) }
        if hasGrid(p) && hasReturn(p) { sections.append(section([card("energy-grid-balance")])) }
        var gauges: [JSONValue] = []
        if hasReturn(p) { gauges.append(card("energy-grid-neutrality-gauge")) }
        if hasSolar(p) && hasReturn(p) { gauges.append(card("energy-solar-consumed-gauge")) }
        if hasSolar(p) && hasGrid(p) { gauges.append(card("energy-self-sufficiency-gauge")) }
        if hasGrid(p) { gauges.append(card("energy-carbon-consumed-gauge")) }
        if !gauges.isEmpty {
            let sized = gauges.count == 1 ? gauges : gauges.map { gauge -> JSONValue in
                guard var object = gauge.objectValue else { return gauge }
                object["grid_options"] = ["columns": 6, "rows": 3]
                return .object(object)
            }
            sections.append(section(sized))
        }
        var main: [JSONValue] = []
        if hasGrid(p) || hasBattery(p) || hasHome(p) { main.append(card("energy-usage-graph", title: String(localized: "Energieverbrauch"))) }
        if hasSolar(p) { main.append(card("energy-solar-graph", title: String(localized: "Solarproduktion"))) }
        if hasEnergy(p) { main.append(card("energy-sources-table", title: String(localized: "Energiequellen"))) }
        if !p.devices.isEmpty {
            main.append(card("energy-devices-detail-graph", title: String(localized: "Verbrauch der Geräte im Verlauf")))
            main.append(card("energy-devices-graph", title: String(localized: "Verbrauch der Geräte")))
            main.append(card("energy-sankey", title: String(localized: "Energiefluss")))
        }
        if !main.isEmpty { sections.append(section(main, span: 3)) }
        return view(String(localized: "Strom"), path: "electricity", icon: "mdi:lightning-bolt", sections: sections, combinable: p.hasCombinableSources([.grid, .solar, .battery]))
    }

    static func meterView(_ p: EnergyPreferences, type: EnergyPreferences.SourceType) -> JSONValue {
        let isGas = type == .gas
        var cards: [JSONValue] = []
        if isGas ? hasGas(p) : hasWater(p) {
            cards.append(card(isGas ? "energy-gas-graph" : "energy-water-graph", title: isGas ? String(localized: "Gasverbrauch") : String(localized: "Wasserverbrauch")))
            cards.append(card("energy-sources-table", title: isGas ? String(localized: "Gasquellen") : String(localized: "Wasserquellen"), extra: ["types": .array([.string(type.rawValue)])]))
        }
        if !(isGas ? p.gasDevices : p.waterDevices).isEmpty {
            cards.append(card(isGas ? "gas-sankey" : "water-sankey", title: isGas ? String(localized: "Gasfluss") : String(localized: "Wasserfluss")))
        }
        return view(isGas ? String(localized: "Gas") : String(localized: "Wasser"), path: type.rawValue, icon: isGas ? "mdi:fire" : "mdi:water", sections: [section(cards, span: 3)],
                    combinable: p.hasCombinableSources([type]))
    }

    static func now(_ p: EnergyPreferences) -> JSONValue {
        let key = powerCollectionKey
        var cards: [JSONValue] = []
        if hasPowerSources(p) { cards.append(card("power-sources-graph", title: String(localized: "Leistung"), key: key)) }
        if hasPowerDevices(p) { cards.append(card("power-sankey", title: String(localized: "Aktueller Leistungsfluss"), key: key)) }
        if p.waterDevices.contains(where: { $0.statRate != nil }) { cards.append(card("water-flow-sankey", title: String(localized: "Aktueller Wasserfluss"), key: key)) }
        if p.gasDevices.contains(where: { $0.statRate != nil }) { cards.append(card("gas-flow-sankey", title: String(localized: "Aktueller Gasfluss"), key: key)) }
        return view(String(localized: "Jetzt"), path: "now", icon: "mdi:flash", sections: [section(cards, span: 3)], key: key)
    }
}
