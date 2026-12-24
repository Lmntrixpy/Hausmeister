import HACore
import SwiftUI

/// Colours of the HA design language mapped to native colours.
public enum HAColor {
    /// Named theme colours accepted by `color:` options (src/common/color/compute-color.ts).
    public static func named(_ name: String) -> Color? {
        switch name.lowercased() {
        case "primary": .accentColor
        case "accent": .orange
        case "red": Color(hex: 0xF44336)
        case "pink": Color(hex: 0xE91E63)
        case "purple": Color(hex: 0x926BC7)
        case "deep-purple": Color(hex: 0x6E41AB)
        case "indigo": Color(hex: 0x3F51B5)
        case "blue": Color(hex: 0x2196F3)
        case "light-blue": Color(hex: 0x03A9F4)
        case "cyan": Color(hex: 0x00BCD4)
        case "teal": Color(hex: 0x009688)
        case "green": Color(hex: 0x4CAF50)
        case "light-green": Color(hex: 0x8BC34A)
        case "lime": Color(hex: 0xCDDC39)
        case "yellow": Color(hex: 0xFFEB3B)
        case "amber": Color(hex: 0xFFC107)
        case "orange": Color(hex: 0xFF9800)
        case "deep-orange": Color(hex: 0xFF6F22)
        case "brown": Color(hex: 0x795548)
        case "grey", "gray", "light-grey": Color(hex: 0x9E9E9E)
        case "dark-grey": Color(hex: 0x606060)
        case "blue-grey": Color(hex: 0x607D8B)
        case "black": .black
        case "white": .white
        case "disabled": .secondary
        default: parseCSS(name)
        }
    }

    /// `#rrggbb` / `#rgb` / `rgb(r, g, b)`.
    static func parseCSS(_ text: String) -> Color? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("#") {
            var hex = String(t.dropFirst())
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            guard hex.count >= 6, let value = UInt32(hex.prefix(6), radix: 16) else { return nil }
            return Color(hex: value)
        }
        if t.lowercased().hasPrefix("rgb") {
            let numbers = t.split(whereSeparator: { !$0.isNumber && $0 != "." }).compactMap { Double($0) }
            guard numbers.count >= 3 else { return nil }
            return Color(red: numbers[0] / 255, green: numbers[1] / 255, blue: numbers[2] / 255)
        }
        return nil
    }

    /// Whether an entity is in an "active" state (frontend `stateActive`).
    public static func isActive(_ state: HAEntityState?) -> Bool {
        guard let state, !state.isUnavailable, !state.isUnknown else { return false }
        switch state.domain {
        case "lock": return state.state != "locked"
        case "cover", "valve": return state.state != "closed"
        case "person", "device_tracker": return state.state != "not_home"
        case "media_player": return !["off", "idle", "standby"].contains(state.state)
        case "climate": return state.state != "off"
        case "alarm_control_panel": return state.state != "disarmed"
        case "sensor", "weather", "sun", "number", "input_number", "input_select", "select", "input_text", "text", "event", "button", "input_button", "scene":
            return true
        default: return state.state != "off"
        }
    }

    /// Colour of an entity in its current state (frontend `--state-<domain>-active-color`).
    public static func stateColor(_ state: HAEntityState?, entityID: String, palette: ThemePalette = .standard) -> Color {
        let named: (String) -> Color? = { palette.named($0) ?? Self.named($0) }
        guard let state, isActive(state) else { return .secondary }
        if state.domain == "light", let rgb = state.attributes["rgb_color"]?.arrayValue?.compactMap(\.doubleValue), rgb.count == 3 {
            return Color(red: rgb[0] / 255, green: rgb[1] / 255, blue: rgb[2] / 255)
        }
        switch state.domain {
        case "light", "switch", "input_boolean", "binary_sensor", "automation", "script", "siren", "humidifier": return named("amber")!
        case "fan": return named("cyan")!
        case "cover", "valve": return named("purple")!
        case "lock": return named("red")!
        case "media_player": return named("indigo")!
        case "person", "device_tracker": return named("green")!
        case "climate":
            switch state.state {
            case "heat": return named("deep-orange")!
            case "cool": return named("blue")!
            case "heat_cool", "auto": return named("green")!
            case "dry": return named("orange")!
            case "fan_only": return named("cyan")!
            default: return .accentColor
            }
        case "alarm_control_panel": return named("red")!
        default: return .accentColor
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Native card surface (rounded, grouped background), equivalent of `ha-card`. Themes can
/// change its colour (`--ha-card-background`) and radius (`--ha-card-border-radius`).
struct CardSurface: ViewModifier {
    @Environment(\.themePalette) private var palette
    var padding: CGFloat = 12

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(palette.cardBackground ?? Self.background, in: RoundedRectangle(cornerRadius: palette.cardCornerRadius ?? 14, style: .continuous))
    }

    static var background: Color {
        #if canImport(UIKit)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        Color(nsColor: .controlBackgroundColor)
        #endif
    }
}

extension CardSurface {
    /// Background behind cards (`--primary-background-color`), adapts to light and dark mode.
    public static var groupedBackground: Color {
        #if canImport(UIKit)
        Color(uiColor: .systemGroupedBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }
}

extension View {
    func cardSurface(padding: CGFloat = 12) -> some View {
        modifier(CardSurface(padding: padding))
    }
}
