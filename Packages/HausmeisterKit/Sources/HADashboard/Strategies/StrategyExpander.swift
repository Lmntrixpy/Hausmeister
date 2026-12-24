import Foundation
import HACore

/// Expands strategies of a raw dashboard config the way the frontend's
/// `expandLovelaceConfigStrategies` does: dashboard → views → sections, each merged as
/// `{...base, ...generated}`. The result is a plain Lovelace config for `DashboardParser`.
/// Strategies that need no hass data (iframe) are still handled by the parser.
public enum StrategyExpander {
    static let dashboardTypes: Set<String> = ["original-states", "map", "areas", "home"]
    static let viewTypes: Set<String> = ["original-states", "map", "areas-overview", "area", "light", "climate", "security", "maintenance",
                                         "home-overview", "home-area", "home-media-players", "home-other-devices"]
    static let sectionTypes: Set<String> = ["common-controls", "device", "entities"]

    /// True when the config contains a strategy this expander generates.
    public static func needsExpansion(_ json: JSONValue) -> Bool {
        if let type = json["strategy"]?["type"]?.stringValue, dashboardTypes.contains(type) { return true }
        for view in json["views"]?.arrayValue ?? [] {
            if let type = view["strategy"]?["type"]?.stringValue, viewTypes.contains(type) { return true }
            for section in view["sections"]?.arrayValue ?? [] {
                if let type = section["strategy"]?["type"]?.stringValue, sectionTypes.contains(type) { return true }
            }
        }
        return false
    }

    public static func expand(_ json: JSONValue, context: StrategyContext) async -> JSONValue {
        var config = json.objectValue ?? [:]
        if let strategy = config["strategy"], let type = strategy["type"]?.stringValue, dashboardTypes.contains(type) {
            config["strategy"] = nil
            let generated = await dashboard(type: type, options: strategy, context: context)
            config.merge(generated.objectValue ?? [:]) { _, new in new }
        }
        var views: [JSONValue] = []
        for view in config["views"]?.arrayValue ?? [] {
            views.append(await expandView(view, context: context))
        }
        if config["views"] != nil { config["views"] = .array(views) }
        return .object(config)
    }

    static func expandView(_ json: JSONValue, context: StrategyContext) async -> JSONValue {
        var view = json.objectValue ?? [:]
        if let strategy = view["strategy"], let type = strategy["type"]?.stringValue, viewTypes.contains(type) {
            view["strategy"] = nil
            let generated = await self.view(type: type, options: strategy, context: context)
            view.merge(generated.objectValue ?? [:]) { _, new in new }
        }
        if let sections = view["sections"]?.arrayValue {
            var expanded: [JSONValue] = []
            for section in sections { expanded.append(await expandSection(section, context: context)) }
            view["sections"] = .array(expanded)
        }
        return .object(view)
    }

    static func expandSection(_ json: JSONValue, context: StrategyContext) async -> JSONValue {
        var section = json.objectValue ?? [:]
        guard let strategy = section["strategy"], let type = strategy["type"]?.stringValue, sectionTypes.contains(type) else { return json }
        section["strategy"] = nil
        let generated = await self.section(type: type, options: strategy, context: context)
        section.merge(generated.objectValue ?? [:]) { _, new in new }
        return .object(section)
    }

    // MARK: - Registry of built-in strategies

    static func dashboard(type: String, options: JSONValue, context: StrategyContext) async -> JSONValue {
        switch type {
        case "original-states": OriginalStatesStrategy.dashboard(options)
        case "map": MapStrategy.dashboard(options)
        case "areas": AreasStrategy.dashboard(options, context: context)
        case "home": HomeStrategy.dashboard(options, context: context)
        default: ["views": []]
        }
    }

    static func view(type: String, options: JSONValue, context: StrategyContext) async -> JSONValue {
        switch type {
        case "original-states": await OriginalStatesStrategy.view(options, context: context)
        case "map": MapStrategy.view()
        case "areas-overview": AreasStrategy.overview(options, context: context)
        case "area": AreasStrategy.areaView(options, context: context)
        case "light": PanelStrategies.light(context: context)
        case "climate": PanelStrategies.climate(context: context)
        case "security": PanelStrategies.security(options, context: context)
        case "maintenance": PanelStrategies.maintenance(context: context)
        case "home-overview": await HomeStrategy.overview(options, context: context)
        case "home-area": HomeStrategy.areaView(options, context: context)
        case "home-media-players": HomeStrategy.mediaPlayers(context: context)
        case "home-other-devices": HomeStrategy.otherDevices(context: context)
        default: ["cards": []]
        }
    }

    static func section(type: String, options: JSONValue, context: StrategyContext) async -> JSONValue {
        switch type {
        case "common-controls": await HomeStrategy.commonControls(options, context: context)
        case "device": SectionStrategies.device(options, context: context)
        case "entities": SectionStrategies.entities(options, context: context)
        default: ["cards": []]
        }
    }
}
