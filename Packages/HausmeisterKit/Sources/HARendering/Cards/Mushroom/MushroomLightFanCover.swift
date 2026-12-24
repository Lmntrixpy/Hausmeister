import HACore
import HADashboard
import SwiftUI

/// `custom:mushroom-light-card`: brightness, colour temperature and colour controls.
struct MushroomLightCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var active: String?

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let on = context.pendingToggles[entityID] ?? (state?.state == "on")
        let modes = Set(state?.attributes["supported_color_modes"]?.arrayValue?.compactMap(\.stringValue) ?? [])
        let lightColor = state?.attributes["rgb_color"]?.arrayValue?.compactMap(\.doubleValue)
        let useLightColor = card["use_light_color"]?.boolValue == true
        let color: Color = useLightColor && on ? (lightColor.flatMap { $0.count == 3 ? Color(red: $0[0] / 255, green: $0[1] / 255, blue: $0[2] / 255) : nil } ?? context.namedColor("amber")!) : context.namedColor("amber")!
        let brightness = state?.attributes["brightness"]?.doubleValue.map { $0 / 255 * 100 }

        var controls: [(id: String, symbol: String)] = []
        if card["show_brightness_control"]?.boolValue == true, !modes.isDisjoint(with: EntityFeature.Light.brightnessModes) { controls.append(("brightness", "sun.max.fill")) }
        if card["show_color_temp_control"]?.boolValue == true, modes.contains("color_temp") { controls.append(("color_temp", "thermometer.medium")) }
        if card["show_color_control"]?.boolValue == true, !modes.isDisjoint(with: EntityFeature.Light.colorModes) { controls.append(("color", "paintpalette.fill")) }
        let current = controls.first { $0.id == active }?.id ?? controls.first?.id
        let showControls = !controls.isEmpty && (card["collapsible_controls"]?.boolValue != true || on) && state?.isUnavailable == false

        let appearance = MushroomAppearance(card)
        let name = Mushroom.name(card, context)
        let stateText = on ? brightness.map(Mushroom.percent) : nil
        return MushroomShell(
            card: card, entityID: entityID,
            symbol: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID),
            iconColor: color, isActive: on,
            primary: Mushroom.info(appearance.primaryInfo, card: card, state: state, name: name, stateText: stateText, context: context),
            secondary: Mushroom.info(appearance.secondaryInfo, card: card, state: state, name: name, stateText: stateText, context: context),
            showControls: showControls, defaultTap: .toggle, defaultHold: .moreInfo(entity: nil),
            badge: Mushroom.unavailableBadge(state)
        ) {
            HStack(spacing: 8) {
                switch current {
                case "brightness":
                    BarSlider(value: on ? (brightness ?? 0) : 0, range: 1...100, tint: color, label: String(localized: "Helligkeit")) { value in
                        context.run(HAServiceCall(domain: "light", service: "turn_on", entityID: entityID, data: ["brightness_pct": .number(value.rounded())]), entity: entityID)
                    }
                case "color_temp":
                    let minK = state?.attributes["min_color_temp_kelvin"]?.doubleValue ?? 2000
                    let maxK = state?.attributes["max_color_temp_kelvin"]?.doubleValue ?? 6500
                    BarSlider(value: state?.attributes["color_temp_kelvin"]?.doubleValue ?? minK, range: minK...max(minK + 1, maxK), step: 50,
                              track: AnyShapeStyle(LinearGradient(colors: [Color(hex: 0xFFA757), .white, Color(hex: 0xA6C8FF)], startPoint: .leading, endPoint: .trailing)),
                              label: String(localized: "Farbtemperatur")) { value in
                        context.run(HAServiceCall(domain: "light", service: "turn_on", entityID: entityID, data: ["color_temp_kelvin": .number(value.rounded())]), entity: entityID)
                    }
                case "color":
                    let hue = state?.attributes["hs_color"]?.arrayValue?.first?.doubleValue ?? 0
                    BarSlider(value: hue, range: 0...360,
                              track: AnyShapeStyle(LinearGradient(colors: stride(from: 0.0, through: 1.0, by: 1.0 / 6).map { Color(hue: $0, saturation: 1, brightness: 1) }, startPoint: .leading, endPoint: .trailing)),
                              label: String(localized: "Farbe")) { value in
                        context.run(HAServiceCall(domain: "light", service: "turn_on", entityID: entityID, data: ["hs_color": [.number(value.rounded()), 100]]), entity: entityID)
                    }
                default:
                    EmptyView()
                }
                ControlSwitcher(controls: controls, selection: $active)
            }
        }
    }
}

/// `custom:mushroom-fan-card`: percentage, oscillation, direction.
struct MushroomFanCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let on = context.pendingToggles[entityID] ?? (state?.state == "on")
        let color = context.namedColor("cyan")!
        let percentage = state?.attributes["percentage"]?.doubleValue
        let showPercentage = card["show_percentage_control"]?.boolValue == true && EntityFeature.supports(state, EntityFeature.Fan.setSpeed)
        let showOscillate = card["show_oscillate_control"]?.boolValue == true && EntityFeature.supports(state, EntityFeature.Fan.oscillate)
        let showDirection = card["show_direction_control"]?.boolValue == true && EntityFeature.supports(state, EntityFeature.Fan.direction)
        let hasControls = showPercentage || showOscillate || showDirection
        let appearance = MushroomAppearance(card)
        let name = Mushroom.name(card, context)
        let stateText = on ? percentage.map(Mushroom.percent) : nil

        MushroomShell(
            card: card, entityID: entityID,
            symbol: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID),
            iconColor: color, isActive: on,
            primary: Mushroom.info(appearance.primaryInfo, card: card, state: state, name: name, stateText: stateText, context: context),
            secondary: Mushroom.info(appearance.secondaryInfo, card: card, state: state, name: name, stateText: stateText, context: context),
            showControls: hasControls && (card["collapsible_controls"]?.boolValue != true || on),
            defaultTap: .toggle, defaultHold: .moreInfo(entity: nil), badge: Mushroom.unavailableBadge(state)
        ) {
            HStack(spacing: 8) {
                if showPercentage {
                    BarSlider(value: on ? (percentage ?? 0) : 0, step: state?.attributes["percentage_step"]?.doubleValue ?? 1, tint: color, label: String(localized: "Geschwindigkeit")) { value in
                        context.run(HAServiceCall(domain: "fan", service: "set_percentage", entityID: entityID, data: ["percentage": .number(value.rounded())]), entity: entityID)
                    }
                }
                if showOscillate {
                    let oscillating = state?.attributes["oscillating"]?.boolValue == true
                    ControlButton(symbol: "arrow.left.and.right", tint: color, isActive: oscillating, label: String(localized: "Oszillieren")) {
                        context.run(HAServiceCall(domain: "fan", service: "oscillate", entityID: entityID, data: ["oscillating": .bool(!oscillating)]), entity: entityID)
                    }
                    .frame(maxWidth: showPercentage ? 42 : .infinity)
                }
                if showDirection {
                    let forward = state?.attributes["direction"]?.stringValue != "reverse"
                    ControlButton(symbol: forward ? "arrow.clockwise" : "arrow.counterclockwise", tint: color, label: String(localized: "Richtung")) {
                        context.run(HAServiceCall(domain: "fan", service: "set_direction", entityID: entityID, data: ["direction": .string(forward ? "reverse" : "forward")]), entity: entityID)
                    }
                    .frame(maxWidth: showPercentage ? 42 : .infinity)
                }
            }
        }
    }
}

/// `custom:mushroom-cover-card`: buttons, position and tilt.
struct MushroomCoverCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var active: String?

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let color = context.namedColor("purple")!
        let position = state?.attributes["current_position"]?.doubleValue
        typealias F = EntityFeature.Cover
        var controls: [(id: String, symbol: String)] = []
        if card["show_buttons_control"]?.boolValue == true { controls.append(("buttons", "arrow.up.arrow.down")) }
        if card["show_position_control"]?.boolValue == true, EntityFeature.supports(state, F.setPosition) { controls.append(("position", "slider.horizontal.3")) }
        if card["show_tilt_position_control"]?.boolValue == true, EntityFeature.supports(state, F.setTiltPosition) { controls.append(("tilt", "angle")) }
        let current = controls.first { $0.id == active }?.id ?? controls.first?.id
        let appearance = MushroomAppearance(card)
        let name = Mushroom.name(card, context)
        let stateText: String? = position.map { "\(state.map { context.client.displayState($0) } ?? "") ⸱ \(Mushroom.percent($0))" }

        return MushroomShell(
            card: card, entityID: entityID,
            symbol: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID),
            iconColor: color, isActive: HAColor.isActive(state),
            primary: Mushroom.info(appearance.primaryInfo, card: card, state: state, name: name, stateText: stateText, context: context),
            secondary: Mushroom.info(appearance.secondaryInfo, card: card, state: state, name: name, stateText: stateText, context: context),
            showControls: !controls.isEmpty && state?.isUnavailable == false,
            defaultTap: .toggle, defaultHold: .moreInfo(entity: nil), badge: Mushroom.unavailableBadge(state)
        ) {
            HStack(spacing: 8) {
                switch current {
                case "buttons":
                    ServiceButtonRow(entityID: entityID, domain: "cover", buttons: CoverControls.buttons(state), tint: color)
                case "position":
                    BarSlider(value: position ?? 0, tint: color, label: String(localized: "Position")) { value in
                        context.run(HAServiceCall(domain: "cover", service: "set_cover_position", entityID: entityID, data: ["position": .number(value.rounded())]), entity: entityID)
                    }
                case "tilt":
                    BarSlider(value: state?.attributes["current_tilt_position"]?.doubleValue ?? 0, tint: color, label: String(localized: "Neigung")) { value in
                        context.run(HAServiceCall(domain: "cover", service: "set_cover_tilt_position", entityID: entityID, data: ["tilt_position": .number(value.rounded())]), entity: entityID)
                    }
                default:
                    EmptyView()
                }
                ControlSwitcher(controls: controls, selection: $active)
            }
        }
    }
}
