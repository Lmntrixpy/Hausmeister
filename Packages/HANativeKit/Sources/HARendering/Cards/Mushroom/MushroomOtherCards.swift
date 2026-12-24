import HACore
import HADashboard
import SwiftUI

/// `custom:mushroom-lock-card`.
struct MushroomLockCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let color = context.stateColor(state, entityID: entityID)
        let appearance = MushroomAppearance(card)
        let name = Mushroom.name(card, context)
        var buttons: [EntityControlButton] = []
        if let s = state?.state {
            if s == "locked" { buttons.append(EntityControlButton(symbol: "lock.open.fill", service: "unlock")) }
            if s == "unlocked" || s == "open" { buttons.append(EntityControlButton(symbol: "lock.fill", service: "lock")) }
            if EntityFeature.supports(state, EntityFeature.Lock.open), s != "open" { buttons.append(EntityControlButton(symbol: "door.left.hand.open", service: "open")) }
        }
        return MushroomShell(
            card: card, entityID: entityID,
            symbol: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID),
            iconColor: color, isActive: HAColor.isActive(state),
            primary: Mushroom.info(appearance.primaryInfo, card: card, state: state, name: name, stateText: nil, context: context),
            secondary: Mushroom.info(appearance.secondaryInfo, card: card, state: state, name: name, stateText: nil, context: context),
            showControls: !buttons.isEmpty && ["locking", "unlocking", "opening"].contains(state?.state ?? "") == false,
            badge: Mushroom.unavailableBadge(state)
        ) {
            ServiceButtonRow(entityID: entityID, domain: "lock", buttons: buttons, tint: color)
        }
    }
}

/// `custom:mushroom-humidifier-card`.
struct MushroomHumidifierCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let on = context.pendingToggles[entityID] ?? (state?.state == "on")
        let color = context.namedColor("blue")!
        let min = state?.attributes["min_humidity"]?.doubleValue ?? 0
        let max = Swift.max(min + 1, state?.attributes["max_humidity"]?.doubleValue ?? 100)
        let appearance = MushroomAppearance(card)
        let name = Mushroom.name(card, context)
        MushroomShell(
            card: card, entityID: entityID,
            symbol: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID),
            iconColor: color, isActive: on,
            primary: Mushroom.info(appearance.primaryInfo, card: card, state: state, name: name, stateText: nil, context: context),
            secondary: Mushroom.info(appearance.secondaryInfo, card: card, state: state, name: name, stateText: nil, context: context),
            showControls: card["show_target_humidity_control"]?.boolValue == true && (card["collapsible_controls"]?.boolValue != true || on),
            defaultTap: .toggle, defaultHold: .moreInfo(entity: nil), badge: Mushroom.unavailableBadge(state)
        ) {
            BarSlider(value: state?.attributes["humidity"]?.doubleValue ?? min, range: min...max, tint: color, label: String(localized: "Zielluftfeuchtigkeit")) { value in
                context.run(HAServiceCall(domain: "humidifier", service: "set_humidity", entityID: entityID, data: ["humidity": .number(value.rounded())]), entity: entityID)
            }
        }
    }
}

/// `custom:mushroom-update-card`.
struct MushroomUpdateCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let appearance = MushroomAppearance(card)
        let name = Mushroom.name(card, context)
        let available = state?.state == "on"
        MushroomShell(
            card: card, entityID: entityID,
            symbol: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID),
            iconColor: context.namedColor("orange")!, isActive: available,
            primary: Mushroom.info(appearance.primaryInfo, card: card, state: state, name: name, stateText: nil, context: context),
            secondary: Mushroom.info(appearance.secondaryInfo, card: card, state: state, name: name, stateText: nil, context: context),
            showControls: card["show_buttons_control"]?.boolValue == true && available && (card["collapsible_controls"]?.boolValue != true || available)
        ) {
            ServiceButtonRow(entityID: entityID, domain: "update", buttons: [
                EntityControlButton(symbol: "arrow.down.circle.fill", service: "install"),
                EntityControlButton(symbol: "forward.fill", service: "skip"),
            ], tint: context.namedColor("orange")!)
        }
    }
}

/// `custom:mushroom-vacuum-card`: configured `commands`.
struct MushroomVacuumCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let color = context.namedColor("teal")!
        let commands = card["commands"]?.arrayValue?.compactMap(\.stringValue) ?? []
        let cleaning = state?.state == "cleaning"
        let buttons: [EntityControlButton] = commands.compactMap { command in
            switch command {
            case "on_off": EntityControlButton(symbol: "power", service: state?.state == "on" || cleaning ? "turn_off" : "turn_on")
            case "start_pause": EntityControlButton(symbol: cleaning ? "pause.fill" : "play.fill", service: cleaning ? "pause" : "start")
            case "stop": EntityControlButton(symbol: "stop.fill", service: "stop")
            case "locate": EntityControlButton(symbol: "location.fill", service: "locate")
            case "clean_spot": EntityControlButton(symbol: "scope", service: "clean_spot")
            case "return_home": EntityControlButton(symbol: "house.fill", service: "return_to_base")
            default: nil
            }
        }
        let appearance = MushroomAppearance(card)
        let name = Mushroom.name(card, context)
        MushroomShell(
            card: card, entityID: entityID,
            symbol: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID),
            iconColor: color, isActive: HAColor.isActive(state) && state?.state != "docked",
            primary: Mushroom.info(appearance.primaryInfo, card: card, state: state, name: name, stateText: nil, context: context),
            secondary: Mushroom.info(appearance.secondaryInfo, card: card, state: state, name: name, stateText: nil, context: context),
            showControls: !buttons.isEmpty && state?.isUnavailable == false, badge: Mushroom.unavailableBadge(state)
        ) {
            ServiceButtonRow(entityID: entityID, domain: "vacuum", buttons: buttons, tint: color)
        }
    }
}

/// `custom:mushroom-alarm-control-panel-card`. Panels that need a code open the details sheet.
struct MushroomAlarmCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let color = context.stateColor(state, entityID: entityID)
        let needsCode = state?.attributes["code_format"].map { $0 != .null } ?? false && state?.attributes["code_arm_required"]?.boolValue != false
        let disarmed = state?.state == "disarmed"
        let services = ["armed_home": "alarm_arm_home", "armed_away": "alarm_arm_away", "armed_night": "alarm_arm_night",
                        "armed_vacation": "alarm_arm_vacation", "armed_custom_bypass": "alarm_arm_custom_bypass"]
        let symbols = ["armed_home": "house.fill", "armed_away": "lock.fill", "armed_night": "moon.fill", "armed_vacation": "airplane", "armed_custom_bypass": "shield.lefthalf.filled"]
        let buttons: [EntityControlButton] = disarmed
            ? (card["states"]?.arrayValue?.compactMap(\.stringValue) ?? []).compactMap { s in services[s].map { EntityControlButton(symbol: symbols[s] ?? "shield", service: $0) } }
            : [EntityControlButton(symbol: "lock.open.fill", service: "alarm_disarm")]
        let appearance = MushroomAppearance(card)
        let name = Mushroom.name(card, context)
        MushroomShell(
            card: card, entityID: entityID,
            symbol: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID),
            iconColor: color, isActive: HAColor.isActive(state),
            primary: Mushroom.info(appearance.primaryInfo, card: card, state: state, name: name, stateText: nil, context: context),
            secondary: Mushroom.info(appearance.secondaryInfo, card: card, state: state, name: name, stateText: nil, context: context),
            showControls: !buttons.isEmpty && state?.isUnavailable == false, badge: Mushroom.unavailableBadge(state)
        ) {
            HStack(spacing: 8) {
                ForEach(buttons) { button in
                    ControlButton(symbol: button.symbol, tint: color, label: button.service) {
                        if needsCode {
                            context.perform(CardAction(kind: .moreInfo(entity: nil)), entity: entityID)
                        } else {
                            context.run(HAServiceCall(domain: "alarm_control_panel", service: button.service, entityID: entityID), entity: entityID)
                        }
                    }
                }
            }
        }
    }
}
