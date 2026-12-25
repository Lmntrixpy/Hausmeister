import Foundation
import HACore

/// Converts raw Lovelace JSON into `DashboardConfig`.
///
/// The parser is deliberately lenient: a malformed view, section or card degrades to a
/// best-effort model (or is skipped) instead of failing the dashboard, and unknown
/// properties are retained in `raw`. Defaults and inference rules follow the official
/// frontend (`getViewType`, `ensureBadgeConfig`, `migrateLayoutToGridOptions`, ...).
public struct DashboardParser: Sendable {
    public init() {}

    // MARK: - Dashboard list

    /// Builds the dashboard list from `get_panels` (authoritative: already filtered for the
    /// user's admin status) enriched with `lovelace/dashboards/list` when available.
    public func parseDashboards(panels: JSONValue, dashboards: JSONValue? = nil) -> [DashboardSummary] {
        var listed: [String: JSONValue] = [:]
        for entry in dashboards?.arrayValue ?? [] {
            if let path = entry["url_path"]?.stringValue { listed[path] = entry }
        }

        var result: [DashboardSummary] = []
        for (key, panel) in panels.objectValue ?? [:] {
            if panel["component_name"]?.stringValue == "energy" {
                result.append(DashboardSummary(
                    urlPath: panel["url_path"]?.stringValue ?? key, title: String(localized: "Energie"), icon: "mdi:lightning-bolt",
                    mode: .energy, requireAdmin: panel["require_admin"]?.boolValue ?? false,
                    showInSidebar: panel["show_in_sidebar"]?.boolValue ?? true, defaultVisible: panel["default_visible"]?.boolValue ?? true))
                continue
            }
            if let component = panel["component_name"]?.stringValue, let title = Self.builtInPanelTitle(component) {
                result.append(DashboardSummary(
                    urlPath: panel["url_path"]?.stringValue ?? key, title: title, icon: panel["icon"]?.stringValue,
                    mode: .panel, requireAdmin: panel["require_admin"]?.boolValue ?? false,
                    showInSidebar: panel["show_in_sidebar"]?.boolValue ?? true, defaultVisible: panel["default_visible"]?.boolValue ?? true))
                continue
            }
            guard panel["component_name"]?.stringValue == "lovelace" else { continue }
            let urlPath = panel["url_path"]?.stringValue ?? key
            let extra = listed[urlPath]
            // Like the frontend: a lovelace panel without a mode has no dashboard behind it.
            let modeString = panel["config"]?["mode"]?.stringValue ?? extra?["mode"]?.stringValue
            guard let modeString else { continue }
            let title = panel["title"]?.stringValue ?? extra?["title"]?.stringValue
            result.append(DashboardSummary(
                urlPath: urlPath,
                title: title ?? (urlPath == "lovelace" ? String(localized: "Übersicht") : Self.titleCase(urlPath)),
                icon: panel["icon"]?.stringValue ?? extra?["icon"]?.stringValue,
                mode: DashboardSummary.Mode(rawValue: modeString) ?? .unknown,
                requireAdmin: panel["require_admin"]?.boolValue ?? extra?["require_admin"]?.boolValue ?? false,
                showInSidebar: panel["show_in_sidebar"]?.boolValue ?? extra?["show_in_sidebar"]?.boolValue ?? true,
                defaultVisible: panel["default_visible"]?.boolValue ?? true
            ))
        }
        return result.sorted { lhs, rhs in
            if (lhs.urlPath == "lovelace") != (rhs.urlPath == "lovelace") { return lhs.urlPath == "lovelace" }
            // Built-in panels come after the dashboards, in the order of the HA sidebar.
            let lhsRank = Self.builtInRank(lhs), rhsRank = Self.builtInRank(rhs)
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }

    /// Titles of the built-in strategy panels (the frontend's `panel.<name>` translations).
    static func builtInPanelTitle(_ component: String) -> String? {
        switch component {
        case "home": String(localized: "Übersicht")
        case "light": String(localized: "Beleuchtung")
        case "climate": String(localized: "Raumklima")
        case "security": String(localized: "Sicherheit")
        case "maintenance": String(localized: "Wartung")
        default: nil
        }
    }

    static let builtInOrder = ["home", "light", "climate", "security", "maintenance", "energy"]

    /// 0 for dashboards; built-in panels after them in sidebar order. The new Home panel
    /// comes first, before the dashboards, like in the HA sidebar.
    static func builtInRank(_ dashboard: DashboardSummary) -> Int {
        guard dashboard.mode == .panel || dashboard.mode == .energy else { return 1 }
        if dashboard.urlPath == "home" { return 0 }
        return 2 + (builtInOrder.firstIndex(of: dashboard.urlPath) ?? builtInOrder.count)
    }

    // MARK: - Dashboard config

    public func parse(_ json: JSONValue) -> DashboardConfig {
        let title = json["title"]?.stringValue
        let background = json["background"]
        if let strategy = json["strategy"], let type = strategy["type"]?.stringValue {
            if let generated = Self.expandDashboardStrategy(type: type, options: strategy) {
                var expanded = parse(generated)
                expanded = DashboardConfig(title: title ?? expanded.title, content: expanded.content, background: background, raw: json)
                return expanded
            }
            return DashboardConfig(title: title, content: .strategy(type: type, options: strategy), background: background, raw: json)
        }
        var usedViewIDs = Set<String>()
        let views = (json["views"]?.arrayValue ?? []).enumerated().compactMap { index, viewJSON -> ViewConfig? in
            guard viewJSON.objectValue != nil else {
                HALog.dashboard.error("View \(index) is not an object – skipped")
                return nil
            }
            return parseView(viewJSON, index: index, usedIDs: &usedViewIDs)
        }
        return DashboardConfig(title: title, content: .views(views), background: background, raw: json)
    }

    /// Default dashboard config used by HA when nothing is stored (`config_not_found`).
    public static let originalStatesStrategy = DashboardConfig(
        title: nil,
        content: .strategy(type: "original-states", options: ["type": "original-states"]),
        background: nil,
        raw: ["strategy": ["type": "original-states"]]
    )

    /// Strategies whose output is static and simple enough to generate natively, exactly as the
    /// frontend does (src/panels/lovelace/strategies/iframe). Others stay `.strategy`.
    static func expandDashboardStrategy(type: String, options: JSONValue) -> JSONValue? {
        switch type {
        case "iframe": return ["views": [["strategy": options]]]
        default: return nil
        }
    }

    static func expandViewStrategy(type: String, options: JSONValue) -> JSONValue? {
        switch type {
        case "iframe":
            guard let url = options["url"]?.stringValue else { return nil }
            var view: [String: JSONValue] = ["type": "panel", "cards": [["type": "iframe", "url": .string(url)]]]
            if let title = options["title"] { view["title"] = title }
            return .object(view)
        default: return nil
        }
    }

    func parseView(_ json: JSONValue, index: Int, usedIDs: inout Set<String>) -> ViewConfig {
        if let strategy = json["strategy"], let type = strategy["type"]?.stringValue,
           let generated = Self.expandViewStrategy(type: type, options: strategy) {
            // Keep the view's own path / icon / visibility next to the generated content.
            var merged = generated.objectValue ?? [:]
            for key in ["path", "icon", "visible", "subview", "back_path", "theme", "background"] where json[key] != nil {
                merged[key] = json[key]
            }
            if merged["title"] == nil, let title = json["title"] { merged["title"] = title }
            return parseView(.object(merged), index: index, usedIDs: &usedIDs)
        }
        let path = json["path"]?.stringCoerced.flatMap { $0.isEmpty ? nil : $0 }
        var idString = path.map { "view:\($0)" } ?? "view#\(index)"
        while usedIDs.contains(idString) { idString += "'" }
        usedIDs.insert(idString)
        let id = StableID(idString)

        let sectionsJSON = json["sections"]?.arrayValue
        let cardsJSON = json["cards"]?.arrayValue
        let layout = Self.layout(of: json)

        var sectionIndex = 0
        let sections = (sectionsJSON ?? []).compactMap { sectionJSON -> SectionConfig? in
            defer { sectionIndex += 1 }
            guard sectionJSON.objectValue != nil else { return nil }
            return parseSection(sectionJSON, id: id.appending("s\(sectionIndex)"))
        }

        var sidebar: ViewSidebarConfig?
        if let sidebarJSON = json["sidebar"], sidebarJSON.objectValue != nil {
            let sidebarID = id.appending("sidebar")
            sidebar = ViewSidebarConfig(
                sections: (sidebarJSON["sections"]?.arrayValue ?? []).enumerated().compactMap { i, s in
                    s.objectValue == nil ? nil : parseSection(s, id: sidebarID.appending("s\(i)"))
                },
                contentLabel: sidebarJSON["content_label"]?.stringValue,
                sidebarLabel: sidebarJSON["sidebar_label"]?.stringValue,
                visibility: sidebarJSON["visibility"]?.arrayValue ?? []
            )
        }

        var header: ViewHeaderConfig?
        if let headerJSON = json["header"], headerJSON.objectValue != nil {
            var gen = SiblingIDGenerator(parent: id.appending("header"))
            header = ViewHeaderConfig(
                card: headerJSON["card"].flatMap { parseCard($0, ids: &gen) },
                layout: headerJSON["layout"]?.stringValue ?? "center",
                badgesPosition: headerJSON["badges_position"]?.stringValue ?? "bottom",
                badgesWrap: headerJSON["badges_wrap"]?.stringValue ?? "wrap"
            )
        }

        let title = json["title"]?.stringCoerced ?? path.map(Self.titleCase) ?? String(index)
        return ViewConfig(
            id: id,
            index: index,
            title: title,
            path: path,
            icon: json["icon"]?.stringValue,
            layout: layout,
            theme: json["theme"]?.stringValue,
            isSubview: json["subview"]?.boolValue ?? false,
            backPath: json["back_path"]?.stringValue,
            visibility: Self.viewVisibility(json["visible"]),
            badges: parseBadges(json["badges"], parent: id.appending("badges")),
            cards: parseCards(cardsJSON, parent: id.appending("cards")),
            sections: sections,
            header: header,
            sidebar: sidebar,
            strategy: json["strategy"],
            background: json["background"],
            raw: json
        )
    }

    func parseSection(_ json: JSONValue, id: StableID) -> SectionConfig {
        var background: SectionBackground?
        switch json["background"] {
        case .bool(true)?:
            background = SectionBackground(color: nil, opacity: 50)
        case .object(let dict)?:
            background = SectionBackground(color: dict["color"]?.stringValue, opacity: dict["opacity"]?.doubleValue ?? 50)
        default:
            background = nil
        }
        return SectionConfig(
            id: id,
            type: json["type"]?.stringValue ?? "grid",
            title: json["title"]?.stringValue,
            columnSpan: max(1, json["column_span"]?.intValue ?? 1),
            rowSpan: json["row_span"]?.intValue,
            cards: parseCards(json["cards"]?.arrayValue, parent: id),
            badges: parseBadges(json["badges"], parent: id.appending("badges")),
            visibility: json["visibility"]?.arrayValue ?? [],
            background: background,
            theme: json["theme"]?.stringValue,
            isDisabled: json["disabled"]?.boolValue ?? false,
            strategy: json["strategy"],
            raw: json
        )
    }

    /// A card built at runtime from config JSON (e.g. the inner card of an entity-filter
    /// card), with ids derived from `parent` so they stay stable across renders.
    public func card(from json: JSONValue, parent: StableID) -> CardConfig? {
        var gen = SiblingIDGenerator(parent: parent)
        return parseCard(json, ids: &gen)
    }

    func parseCards(_ list: [JSONValue]?, parent: StableID) -> [CardConfig] {
        var gen = SiblingIDGenerator(parent: parent)
        return (list ?? []).compactMap { parseCard($0, ids: &gen) }
    }

    func parseCard(_ json: JSONValue, ids: inout SiblingIDGenerator) -> CardConfig? {
        guard json.objectValue != nil else { return nil }
        // A card without a type is invalid in the frontend too; keep it so an error card can be shown.
        let type = json["type"]?.stringValue ?? "unknown"
        let id = ids.next(kind: Self.idKind(type), content: json)

        var children: [CardConfig] = []
        if let cards = json["cards"]?.arrayValue {
            children = parseCards(cards, parent: id)
        } else if let card = json["card"], card.objectValue != nil {
            var gen = SiblingIDGenerator(parent: id)
            children = parseCard(card, ids: &gen).map { [$0] } ?? []
        }

        return CardConfig(
            id: id,
            type: type,
            entity: Self.entityID(json["entity"]),
            gridOptions: Self.gridOptions(of: json),
            visibility: json["visibility"]?.arrayValue ?? [],
            isDisabled: json["disabled"]?.boolValue ?? false,
            children: children,
            raw: json
        )
    }

    func parseBadges(_ json: JSONValue?, parent: StableID) -> [BadgeConfig] {
        var gen = SiblingIDGenerator(parent: parent)
        return (json?.arrayValue ?? []).compactMap { item in
            // `ensureBadgeConfig`: plain strings are entity badges; missing type means `entity`.
            let normalized: JSONValue
            switch item {
            case .string(let entity):
                normalized = ["type": "entity", "entity": .string(entity), "show_name": true]
            case .object(var dict):
                if dict["type"]?.stringValue?.isEmpty ?? true { dict["type"] = "entity" }
                normalized = .object(dict)
            default:
                return nil
            }
            let type = normalized["type"]?.stringValue ?? "entity"
            return BadgeConfig(
                id: gen.next(kind: Self.idKind(type), content: normalized),
                type: type,
                entity: Self.entityID(normalized["entity"]),
                visibility: normalized["visibility"]?.arrayValue ?? [],
                isDisabled: normalized["disabled"]?.boolValue ?? false,
                raw: normalized
            )
        }
    }

    // MARK: - Rules mirrored from the frontend

    /// `getViewType` in src/panels/lovelace/views/get-view-type.ts.
    static func layout(of view: JSONValue) -> ViewLayout {
        let type: String
        if let explicit = view["type"]?.stringValue, !explicit.isEmpty {
            type = explicit
        } else if view["panel"]?.boolValue == true {
            type = "panel"
        } else if view["sections"] != nil {
            type = "sections"
        } else if view["cards"] != nil {
            type = "masonry"
        } else {
            type = "sections"
        }
        switch type {
        case "sections":
            return .sections(
                maxColumns: max(1, view["max_columns"]?.intValue ?? 4),
                denseSectionPlacement: view["dense_section_placement"]?.boolValue ?? false,
                topMargin: view["top_margin"]?.boolValue ?? false
            )
        case "masonry": return .masonry
        case "panel": return .panel
        case "sidebar": return .sidebar
        default: return .unsupported(type)
        }
    }

    /// Grid options a custom card element reports: `{"grid_options": getGridOptions()}` or
    /// `{"layout_options": getLayoutOptions()}`; nil when the card has neither method.
    public static func reportedGridOptions(_ json: JSONValue) -> GridOptions? {
        guard json["grid_options"]?.objectValue != nil || json["layout_options"]?.objectValue != nil else { return nil }
        return gridOptions(of: json)
    }

    /// `grid_options`, falling back to legacy `layout_options` (columns × 3).
    static func gridOptions(of card: JSONValue) -> GridOptions {
        if let grid = card["grid_options"], grid.objectValue != nil {
            return GridOptions(
                columns: columns(grid["columns"], multiplier: 1),
                rows: rows(grid["rows"]),
                minColumns: grid["min_columns"]?.intValue,
                maxColumns: grid["max_columns"]?.intValue,
                minRows: grid["min_rows"]?.doubleValue,
                maxRows: grid["max_rows"]?.doubleValue
            )
        }
        if let legacy = card["layout_options"], legacy.objectValue != nil {
            return GridOptions(
                columns: columns(legacy["grid_columns"], multiplier: 3),
                rows: rows(legacy["grid_rows"]),
                minColumns: legacy["grid_min_columns"]?.intValue.map { $0 * 3 },
                maxColumns: legacy["grid_max_columns"]?.intValue.map { $0 * 3 },
                minRows: legacy["grid_min_rows"]?.doubleValue,
                maxRows: legacy["grid_max_rows"]?.doubleValue
            )
        }
        return GridOptions()
    }

    private static func columns(_ value: JSONValue?, multiplier: Int) -> GridOptions.Columns? {
        if value?.stringValue == "full" { return .full }
        return value?.intValue.map { .count($0 * multiplier) }
    }

    private static func rows(_ value: JSONValue?) -> GridOptions.Rows? {
        if value?.stringValue == "auto" { return .auto }
        return value?.doubleValue.map { .count($0) }
    }

    static func viewVisibility(_ value: JSONValue?) -> ViewVisibility {
        switch value {
        case .bool(false)?: return .hidden
        case .array(let entries)?: return .users(entries.compactMap { $0["user"]?.stringValue })
        default: return .visible
        }
    }

    /// `entity` is usually a string but some cards accept `{entity: ...}` objects.
    static func entityID(_ value: JSONValue?) -> String? {
        if let string = value?.stringValue, !string.isEmpty { return string }
        return value?["entity"]?.stringValue
    }

    static func idKind(_ type: String) -> String {
        type.replacingOccurrences(of: "/", with: "_")
    }

    static func titleCase(_ text: String) -> String {
        text.split(whereSeparator: { $0 == "-" || $0 == "_" })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }
}
