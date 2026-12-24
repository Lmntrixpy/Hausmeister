import HACore
import HADashboard
import SwiftUI

// MARK: - Light

/// `light-brightness`: brightness 1–100 % (`light.turn_on` `brightness_pct`).
struct LightBrightnessFeature: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState
    let tint: Color

    var body: some View {
        let value = state.state == "on" ? ((state.attributes["brightness"]?.doubleValue ?? 255) / 255 * 100).rounded() : 0
        BarSlider(value: value, range: 1...100, tint: tint, height: FeatureMetrics.height, label: String(localized: "Helligkeit")) {
            context.runFeature("light", "turn_on", entityID: entityID, data: ["brightness_pct": .number($0)])
        }
    }
}

/// `light-color-temp`: colour temperature in Kelvin.
struct LightColorTempFeature: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState

    var body: some View {
        let minK = state.attributes["min_color_temp_kelvin"]?.doubleValue ?? 2000
        let maxK = max(minK + 1, state.attributes["max_color_temp_kelvin"]?.doubleValue ?? 6500)
        BarSlider(value: state.attributes["color_temp_kelvin"]?.doubleValue ?? (minK + maxK) / 2, range: minK...maxK, step: 1,
                  height: FeatureMetrics.height,
                  track: AnyShapeStyle(LinearGradient(colors: [Color(hex: 0xFFA757), .white, Color(hex: 0xA6C8FF)], startPoint: .leading, endPoint: .trailing)),
                  label: String(localized: "Farbtemperatur")) {
            context.runFeature("light", "turn_on", entityID: entityID, data: ["color_temp_kelvin": .number($0.rounded())])
        }
    }
}

/// `light-color`: hue and/or saturation sliders (`controls`: hue, saturation, hue_saturation).
struct LightColorFeature: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState
    let config: JSONValue

    var body: some View {
        let hs = state.attributes["hs_color"]?.arrayValue?.compactMap(\.doubleValue) ?? []
        let hue = hs.first ?? 0, saturation = hs.count > 1 ? hs[1] : 100
        let controls = config["controls"]?.stringValue ?? "hue"
        HStack(spacing: 8) {
            if controls != "saturation" {
                BarSlider(value: hue, range: 0...360, height: FeatureMetrics.height,
                          track: AnyShapeStyle(LinearGradient(colors: stride(from: 0.0, through: 1.0, by: 1.0 / 6).map { Color(hue: $0, saturation: 1, brightness: 1) }, startPoint: .leading, endPoint: .trailing)),
                          label: String(localized: "Farbton")) {
                    context.runFeature("light", "turn_on", entityID: entityID, data: ["hs_color": [.number($0), .number(saturation)]])
                }
            }
            if controls != "hue" {
                BarSlider(value: saturation, range: 0...100, height: FeatureMetrics.height,
                          track: AnyShapeStyle(LinearGradient(colors: [.white, Color(hue: hue / 360, saturation: 1, brightness: 1)], startPoint: .leading, endPoint: .trailing)),
                          label: String(localized: "Sättigung")) {
                    context.runFeature("light", "turn_on", entityID: entityID, data: ["hs_color": [.number(hue), .number($0)]])
                }
            }
        }
    }
}

/// `light-effect`: effect list as a menu.
struct LightEffectFeature: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState
    let config: JSONValue
    let tint: Color

    var body: some View {
        let all = state.attributes["effect_list"]?.arrayValue?.compactMap(\.stringValue) ?? []
        let options = FeatureOptions.filtered(all, config["effects"])
        FeatureModeSelector(title: String(localized: "Effekt"), options: options, current: state.attributes["effect"]?.stringValue,
                            label: { $0 }, style: "dropdown", tint: tint) {
            context.runFeature("light", "turn_on", entityID: entityID, data: ["effect": .string($0)])
        }
    }
}

/// `light-color-favorites`: favourite colours from the entity registry, else the frontend defaults.
struct LightColorFavoritesFeature: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState
    @State private var favorites: [[String: JSONValue]]?

    var body: some View {
        let colors = favorites ?? FavoriteDefaults.lightColors(state)
        HStack(spacing: 8) {
            ForEach(Array(colors.prefix(8).enumerated()), id: \.offset) { _, color in
                Button { context.runFeature("light", "turn_on", entityID: entityID, data: color) } label: {
                    RoundedRectangle(cornerRadius: FeatureMetrics.cornerRadius, style: .continuous)
                        .fill(FavoriteDefaults.swatch(color))
                        .frame(maxWidth: .infinity, minHeight: FeatureMetrics.height)
                        .overlay(RoundedRectangle(cornerRadius: FeatureMetrics.cornerRadius, style: .continuous).strokeBorder(.quaternary))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel(String(localized: "Lieblingsfarbe"))
            }
        }
        .task(id: entityID) {
            let options = await context.registryOptions(entityID)
            if let list = options?["light"]?["favorite_colors"]?.arrayValue { favorites = list.compactMap(\.objectValue) }
        }
    }
}

// MARK: - Cover & valve

/// `cover-open-close` / `valve-open-close`: open, stop, close.
struct OpenCloseFeature: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState
    let tint: Color
    var tilt = false

    var body: some View {
        let domain = state.domain
        let isValve = domain == "valve"
        let flags = isValve
            ? (open: EntityFeature.Valve.open, stop: EntityFeature.Valve.stop, close: EntityFeature.Valve.close)
            : tilt ? (open: EntityFeature.Cover.openTilt, stop: 64, close: EntityFeature.Cover.closeTilt)
            : (open: EntityFeature.Cover.open, stop: EntityFeature.Cover.stop, close: EntityFeature.Cover.close)
        let suffix = isValve ? "_valve" : tilt ? "_cover_tilt" : "_cover"
        let position = state.attributes[tilt ? "current_tilt_position" : "current_position"]?.doubleValue
        let fullyOpen = position.map { $0 >= 100 } ?? (state.state == "open" && !tilt)
        let fullyClosed = position.map { $0 <= 0 } ?? (state.state == "closed" && !tilt)
        var buttons: [FeatureButton] = []
        if EntityFeature.supports(state, flags.open) {
            buttons.append(FeatureButton(id: "open", symbol: tilt ? "arrow.up.right" : "arrow.up", label: String(localized: "Öffnen"),
                                         isEnabled: !fullyOpen || state.state == "closing") { run("open" + suffix) })
        }
        if EntityFeature.supports(state, flags.stop) {
            buttons.append(FeatureButton(id: "stop", symbol: "stop.fill", label: String(localized: "Stopp")) { run("stop" + suffix) })
        }
        if EntityFeature.supports(state, flags.close) {
            buttons.append(FeatureButton(id: "close", symbol: tilt ? "arrow.down.left" : "arrow.down", label: String(localized: "Schließen"),
                                         isEnabled: !fullyClosed || state.state == "opening") { run("close" + suffix) })
        }
        return FeatureButtonGroup(buttons: buttons, tint: tint)
    }

    private func run(_ service: String) { context.runFeature(state.domain, service, entityID: entityID) }
}

/// `cover-position` / `cover-tilt-position` / `valve-position`: position slider 0–100 %.
struct PositionFeature: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState
    let tint: Color
    var tilt = false

    var body: some View {
        let key = tilt ? "current_tilt_position" : "current_position"
        BarSlider(value: state.attributes[key]?.doubleValue ?? (state.state == "open" ? 100 : 0), tint: tint, height: FeatureMetrics.height,
                  label: tilt ? String(localized: "Neigung") : String(localized: "Position")) { value in
            let service = state.domain == "valve" ? "set_valve_position" : tilt ? "set_cover_tilt_position" : "set_cover_position"
            context.runFeature(state.domain, service, entityID: entityID, data: [tilt ? "tilt_position" : "position": .number(value.rounded())])
        }
    }
}

/// `cover-position-favorite` / `cover-tilt-favorite` / `valve-position-favorite`: favourite
/// positions from the entity registry options.
struct PositionFavoriteFeature: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState
    let tint: Color
    var tilt = false
    @State private var favorites: [Double] = []

    var body: some View {
        let current = state.attributes[tilt ? "current_tilt_position" : "current_position"]?.doubleValue
        FeatureButtonGroup(buttons: favorites.map { position in
            FeatureButton(id: "\(position)", symbol: nil, label: "\(Int(position)) %", isActive: current == position) {
                let service = state.domain == "valve" ? "set_valve_position" : tilt ? "set_cover_tilt_position" : "set_cover_position"
                context.runFeature(state.domain, service, entityID: entityID, data: [tilt ? "tilt_position" : "position": .number(position)])
            }
        }, tint: tint)
        .task(id: entityID) {
            let options = await context.registryOptions(entityID)
            let key = tilt ? "favorite_tilt_positions" : "favorite_positions"
            favorites = (options?[state.domain]?[key]?.arrayValue ?? []).compactMap(\.doubleValue)
        }
    }
}

// MARK: - Fan

/// `fan-speed`: named speed buttons for up to 6 steps, a slider otherwise (`style` overrides).
struct FanSpeedFeature: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState
    let config: JSONValue
    let tint: Color

    var body: some View {
        let step = max(1, state.attributes["percentage_step"]?.doubleValue ?? 1)
        let count = Int((100 / step).rounded()) + 1
        let percentage = state.state == "on" ? state.attributes["percentage"]?.doubleValue ?? 0 : 0
        let style = config["style"]?.stringValue ?? (count <= 6 ? "buttons" : "slider")
        if style == "buttons", count >= 3, count <= 11 {
            let speeds = (0..<count).map { Double($0) * 100 / Double(count - 1) }
            FeatureButtonGroup(buttons: speeds.enumerated().map { index, value in
                FeatureButton(id: "\(index)", symbol: index == 0 ? "power" : nil,
                              label: index == 0 ? String(localized: "Aus") : FanSpeedNames.name(index: index, count: count),
                              isActive: abs(percentage - value) < step / 2) {
                    context.runFeature("fan", "set_percentage", entityID: entityID, data: ["percentage": .number(value.rounded())])
                }
            }, tint: tint)
        } else {
            BarSlider(value: percentage, step: step, tint: tint, height: FeatureMetrics.height, label: String(localized: "Geschwindigkeit")) {
                context.runFeature("fan", "set_percentage", entityID: entityID, data: ["percentage": .number($0.rounded())])
            }
        }
    }
}

enum FanSpeedNames {
    /// The frontend's named speeds (`FAN_SPEEDS_NAMED`) for 3 and 4 steps, else numbers.
    static func name(index: Int, count: Int) -> String {
        switch (count, index) {
        case (3, 1), (4, 1): String(localized: "Niedrig")
        case (4, 2): String(localized: "Mittel")
        case (3, 2), (4, 3): String(localized: "Hoch")
        default: "\(index)"
        }
    }
}

/// `fan-direction`: forward / reverse.
struct FanDirectionFeature: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState
    let tint: Color

    var body: some View {
        let direction = state.attributes["direction"]?.stringValue
        FeatureButtonGroup(buttons: [("forward", "arrow.clockwise", String(localized: "Vorwärts")), ("reverse", "arrow.counterclockwise", String(localized: "Rückwärts"))].map { value, symbol, label in
            FeatureButton(id: value, symbol: symbol, label: label, isActive: direction == value) {
                context.runFeature("fan", "set_direction", entityID: entityID, data: ["direction": .string(value)])
            }
        }, tint: tint)
    }
}

/// `fan-oscillate`: oscillation on / off.
struct FanOscillateFeature: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState
    let tint: Color

    var body: some View {
        let on = state.attributes["oscillating"]?.boolValue ?? false
        FeatureButtonGroup(buttons: [
            FeatureButton(id: "osc", symbol: "arrow.left.and.right", label: String(localized: "Oszillieren"), isActive: on) {
                context.runFeature("fan", "oscillate", entityID: entityID, data: ["oscillating": .bool(!on)])
            },
        ], tint: tint)
    }
}

// MARK: - Shared helpers

enum FeatureOptions {
    /// Keeps the entity's options, limited to and ordered by a configured list.
    static func filtered(_ all: [String], _ configured: JSONValue?) -> [String] {
        guard let list = configured?.arrayValue?.compactMap(\.stringValue), !list.isEmpty else { return all }
        return list.filter(all.contains)
    }
}

enum FavoriteDefaults {
    /// `computeDefaultFavoriteColors`: four colour temperatures, then four colours.
    static func lightColors(_ state: HAEntityState) -> [[String: JSONValue]] {
        let modes = Set(state.attributes["supported_color_modes"]?.arrayValue?.compactMap(\.stringValue) ?? [])
        let supportsTemp = modes.contains("color_temp")
        let supportsColor = !modes.isDisjoint(with: EntityFeature.Light.colorModes)
        var colors: [[String: JSONValue]] = []
        if supportsTemp {
            let minK = state.attributes["min_color_temp_kelvin"]?.doubleValue ?? 2000
            let maxK = state.attributes["max_color_temp_kelvin"]?.doubleValue ?? 6500
            for i in 0..<4 { colors.append(["color_temp_kelvin": .number((minK + (maxK - minK) / 3 * Double(i)).rounded())]) }
        } else if supportsColor {
            for i in 0..<4 {
                let rgb = ColorTemperature.rgb(kelvin: 2000 + 1500 * Double(i))
                colors.append(["rgb_color": .array(rgb.map { .number($0) })])
            }
        }
        if supportsColor {
            for rgb in [[127, 172, 255], [215, 150, 255], [255, 158, 243], [255, 110, 84]] {
                colors.append(["rgb_color": .array(rgb.map { .number(Double($0)) })])
            }
        }
        return colors
    }

    static func swatch(_ color: [String: JSONValue]) -> Color {
        if let kelvin = color["color_temp_kelvin"]?.doubleValue {
            let rgb = ColorTemperature.rgb(kelvin: kelvin)
            return Color(red: rgb[0] / 255, green: rgb[1] / 255, blue: rgb[2] / 255)
        }
        for key in ["rgb_color", "rgbw_color", "rgbww_color"] {
            if let rgb = color[key]?.arrayValue?.compactMap(\.doubleValue), rgb.count >= 3 {
                return Color(red: rgb[0] / 255, green: rgb[1] / 255, blue: rgb[2] / 255)
            }
        }
        if let hs = color["hs_color"]?.arrayValue?.compactMap(\.doubleValue), hs.count == 2 {
            return Color(hue: hs[0] / 360, saturation: hs[1] / 100, brightness: 1)
        }
        return .white
    }
}

/// `temperature2rgb` of the frontend (Tanner Helland's approximation).
enum ColorTemperature {
    static func rgb(kelvin: Double) -> [Double] {
        let t = kelvin / 100
        let red = t <= 66 ? 255 : 329.698727446 * pow(t - 60, -0.1332047592)
        let green = t <= 66 ? 99.4708025861 * log(t) - 161.1195681661 : 288.1221695283 * pow(t - 60, -0.0755148492)
        let blue = t >= 66 ? 255 : t <= 19 ? 0 : 138.5177312231 * log(t - 10) - 305.0447927307
        return [red, green, blue].map { min(255, max(0, $0.rounded())) }
    }
}
