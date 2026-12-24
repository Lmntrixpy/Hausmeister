import Foundation
import HACore

/// Appearance options shared by all Mushroom cards (src/utils/appearance.ts).
public struct MushroomAppearance: Sendable, Equatable {
    public enum Layout: String, Sendable { case `default`, vertical, horizontal }

    public let layout: Layout
    public let fillContainer: Bool
    /// `name`, `state`, `last-changed`, `last-updated`, `none`.
    public let primaryInfo: String
    public let secondaryInfo: String
    /// `icon`, `entity-picture`, `none`.
    public let iconType: String

    public init(_ card: CardConfig) {
        layout = card["layout"]?.stringValue.flatMap(Layout.init(rawValue:)) ?? (card["vertical"]?.boolValue == true ? .vertical : .default)
        fillContainer = card["fill_container"]?.boolValue ?? false
        primaryInfo = card["primary_info"]?.stringValue ?? (card["hide_name"]?.boolValue == true ? "none" : "name")
        secondaryInfo = card["secondary_info"]?.stringValue ?? (card["hide_state"]?.boolValue == true ? "none" : "state")
        if let type = card["icon_type"]?.stringValue {
            iconType = type
        } else if card["hide_icon"]?.boolValue == true {
            iconType = "none"
        } else if card["use_entity_picture"]?.boolValue == true || card["use_media_artwork"]?.boolValue == true {
            iconType = "entity-picture"
        } else {
            iconType = "icon"
        }
    }

    public var hasInfo: Bool { primaryInfo != "none" || secondaryInfo != "none" }
    public var hasIcon: Bool { iconType != "none" }
}

/// Grid sizes of the supported custom cards, ported from their `getGridOptions()`.
public enum CustomCardSizing {
    public static func defaultOptions(for card: CardConfig) -> GridOptions? {
        let type = card.type
        if type == "custom:bubble-card" { return bubble(card) }
        if type == "custom:mushroom-chips-card" || type == "custom:mushroom-title-card" {
            return GridOptions(columns: .count(12), rows: .auto)
        }
        if type.hasPrefix("custom:mushroom-") { return mushroom(card) }
        return nil
    }

    /// Whether a Mushroom card shows a control row (`hasControls` of each card class).
    /// `collapsible_controls` depends on the live state; the sizing assumes them collapsed.
    public static func mushroomHasControls(_ card: CardConfig) -> Bool {
        func flag(_ key: String) -> Bool { card[key]?.boolValue == true }
        func list(_ key: String) -> Bool { !(card[key]?.arrayValue ?? []).isEmpty }
        switch card.type.replacingOccurrences(of: "custom:mushroom-", with: "") {
        case "light-card": return flag("show_brightness_control") || flag("show_color_temp_control") || flag("show_color_control")
        case "fan-card": return flag("show_percentage_control") || flag("show_oscillate_control") || flag("show_direction_control")
        case "cover-card": return flag("show_buttons_control") || flag("show_position_control") || flag("show_tilt_position_control")
        case "climate-card": return flag("show_temperature_control") || list("hvac_modes")
        case "media-player-card": return list("media_controls") || list("volume_controls")
        case "humidifier-card": return flag("show_target_humidity_control")
        case "update-card": return flag("show_buttons_control")
        case "vacuum-card": return list("commands")
        case "alarm-control-panel-card": return list("states")
        case "select-card", "number-card", "lock-card": return true
        default: return false
        }
    }

    static func mushroom(_ card: CardConfig) -> GridOptions {
        let appearance = MushroomAppearance(card)
        let hasControls = mushroomHasControls(card) && card["collapsible_controls"]?.boolValue != true
        var columns = 6
        var rows = 0.0
        var minColumns = 4
        switch appearance.layout {
        case .vertical:
            if appearance.hasIcon { rows += 1 }
            if appearance.hasInfo { rows += 1 }
            if hasControls { rows += 1 }
            minColumns = 2
        case .horizontal:
            rows = 1
            columns = 12
        case .default:
            if appearance.hasInfo || appearance.hasIcon { rows += 1 }
            if hasControls { rows += 1 }
        }
        if !hasControls && !appearance.hasInfo {
            columns = 3
            rows = 1
            minColumns = 2
        }
        rows = max(rows, 1)
        return GridOptions(columns: .count(columns), rows: .count(rows), minColumns: minColumns, minRows: rows)
    }

    /// Bubble Card: `columns × 3` grid columns (default 12), height from content.
    static func bubble(_ card: CardConfig) -> GridOptions {
        let columns = card["columns"]?.intValue.map { $0 * 3 } ?? 12
        if let rows = card["rows"]?.doubleValue {
            return GridOptions(columns: .count(columns), rows: .count(rows))
        }
        return GridOptions(columns: .count(columns), rows: .auto)
    }
}
