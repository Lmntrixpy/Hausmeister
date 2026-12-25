import HACore
import HADashboard
import SwiftUI

// MARK: - Media control

/// `type: media-control` – artwork, title and artist, progress and transport controls.
struct MediaControlCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let isOff = state == nil || state?.state == "off" || state?.isUnavailable == true
        let artwork = state?.attributes["entity_picture"]?.stringValue
        let buttons = MediaPlayerControls.mediaButtons(state, controls: ["on_off", "previous", "play_pause_stop", "next"])
        let volume = MediaPlayerControls.volume(state, controls: ["volume_set", "volume_mute"])
        let title = state.flatMap(MediaPlayerControls.mediaTitle)
        let detail = state.flatMap(MediaPlayerControls.mediaDescription)
        let name = context.name(card["name"], entityID: entityID)

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    if let artwork, !isOff {
                        RemoteImage(path: artwork, contentMode: .fill)
                    } else {
                        Image(systemName: EntityIcon.mediaSymbol(icon: card["icon"]?.stringValue, state: state, useMediaInfo: false))
                            .font(.title)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 72, height: 72)
                .background(Color.secondary.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Text(isOff ? (state.map { context.client.displayState($0) } ?? "—") : (title ?? state.map { context.client.displayState($0) } ?? ""))
                        .font(.headline).lineLimit(2)
                    if !isOff, let detail, detail != title {
                        Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            if !isOff, let progress = MediaProgress(state) {
                MediaProgressBar(progress: progress)
            }
            if !buttons.isEmpty {
                ServiceButtonRow(entityID: entityID, domain: "media_player", buttons: buttons)
            }
            if !isOff, !volume.isEmpty {
                VolumeControls(entityID: entityID, volume: volume, tint: .accentColor)
            }
        }
        .cardSurface(padding: 14)
        .contentShape(Rectangle())
        .onTapGesture { context.perform(CardAction(kind: .moreInfo(entity: nil)), entity: entityID) }
    }
}

/// Position / duration of the playing item; advanced locally from `media_position_updated_at`
/// while playing (the server only reports it on changes).
struct MediaProgress: Equatable {
    let position: Double
    let duration: Double
    let updatedAt: Date?
    let playing: Bool

    init?(_ state: HAEntityState?) {
        guard let state, let duration = state.attributes["media_duration"]?.doubleValue, duration > 0,
              let position = state.attributes["media_position"]?.doubleValue else { return nil }
        self.position = position
        self.duration = duration
        updatedAt = state.attributes["media_position_updated_at"]?.stringValue.flatMap(HADate.parse)
        playing = state.state == "playing"
    }

    func current(at date: Date) -> Double {
        guard playing, let updatedAt else { return position }
        return min(duration, position + date.timeIntervalSince(updatedAt))
    }
}

private struct MediaProgressBar: View {
    let progress: MediaProgress

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let current = progress.current(at: timeline.date)
            VStack(spacing: 2) {
                ProgressView(value: current, total: progress.duration)
                HStack {
                    Text(Self.time(current))
                    Spacer()
                    Text(Self.time(progress.duration))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
    }

    static func time(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}

// MARK: - Alarm panel

/// `type: alarm-panel` – state, arm buttons for the configured `states` and a keypad when
/// the panel needs a numeric code.
struct AlarmPanelCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var code = ""

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let armStates = card["states"]?.arrayValue?.compactMap(\.stringValue) ?? ["arm_home", "arm_away"]
        let disarmed = state?.state == "disarmed"
        let codeFormat = state?.attributes["code_format"]?.stringValue
        let needsCode = codeFormat != nil && (!disarmed || state?.attributes["code_arm_required"]?.boolValue != false)
        let color = Self.color(state?.state, context: context)

        VStack(spacing: 14) {
            HStack {
                Text(context.name(card["name"], entityID: entityID)).font(.headline)
                Spacer()
                Label(state.map { context.client.displayState($0) } ?? "—", systemImage: Self.symbol(state?.state))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(color)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(color.opacity(0.15), in: Capsule())
            }
            HStack(spacing: 8) {
                if disarmed {
                    ForEach(armStates, id: \.self) { arm in
                        actionButton(Self.title(arm), service: "alarm_\(arm)", entityID: entityID, needsCode: needsCode)
                    }
                } else {
                    actionButton(String(localized: "Deaktivieren"), service: "alarm_disarm", entityID: entityID, needsCode: needsCode)
                }
            }
            if needsCode {
                SecureField("Code", text: $code)
                    .textContentType(.oneTimeCode)
                    .multilineTextAlignment(.center)
                    .font(.title3.monospacedDigit())
                    .padding(10)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    #if os(iOS)
                    .keyboardType(codeFormat == "number" ? .numberPad : .default)
                    #endif
                if codeFormat == "number" {
                    Keypad(code: $code)
                }
            }
        }
        .cardSurface(padding: 14)
    }

    private func actionButton(_ title: String, service: String, entityID: String, needsCode: Bool) -> some View {
        Button {
            var data: [String: JSONValue] = [:]
            if needsCode { data["code"] = .string(code) }
            context.run(HAServiceCall(domain: "alarm_control_panel", service: service, entityID: entityID, data: data), entity: entityID)
            code = ""
        } label: {
            Text(title).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 36)
        }
        .buttonStyle(.bordered)
        .disabled(needsCode && code.isEmpty)
    }

    nonisolated static func title(_ arm: String) -> String {
        switch arm {
        case "arm_home": String(localized: "Zuhause")
        case "arm_away": String(localized: "Abwesend")
        case "arm_night": String(localized: "Nacht")
        case "arm_vacation": String(localized: "Urlaub")
        case "arm_custom_bypass": String(localized: "Benutzerdefiniert")
        default: arm
        }
    }

    nonisolated static func symbol(_ state: String?) -> String {
        switch state {
        case "disarmed": "shield"
        case "triggered": "light.beacon.max.fill"
        case "arming", "pending", "disarming": "shield.lefthalf.filled"
        default: "shield.fill"
        }
    }

    @MainActor
    static func color(_ state: String?, context: DashboardContext) -> Color {
        switch state {
        case "disarmed": context.namedColor("green") ?? .green
        case "triggered": context.namedColor("red") ?? .red
        case "arming", "pending", "disarming": context.namedColor("orange") ?? .orange
        default: context.namedColor("red") ?? .red
        }
    }
}

private struct Keypad: View {
    @Binding var code: String

    var body: some View {
        let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "⌫", "0", "C"]
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(keys, id: \.self) { key in
                Button {
                    switch key {
                    case "⌫": if !code.isEmpty { code.removeLast() }
                    case "C": code = ""
                    default: code.append(key)
                    }
                } label: {
                    Text(key).font(.title3.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(key == "⌫" ? String(localized: "Löschen") : key == "C" ? String(localized: "Zurücksetzen") : key)
            }
        }
    }
}

// MARK: - Area

/// `type: area` – area picture or icon with name, averaged sensors, alerts and quick toggles.
struct AreaCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let areaID = card["area"]?.stringValue ?? ""
        let area = context.client.registry.areaDetails[areaID]
        let entityIDs = context.client.registry.entityIDs(inArea: areaID, among: context.entities.entityIDs)
        let excluded = Set(card["exclude_entities"]?.arrayValue?.compactMap(\.stringValue) ?? [])
        let members = entityIDs.filter { !excluded.contains($0) }
        let sensorClasses = card["sensor_classes"]?.arrayValue?.compactMap(\.stringValue) ?? ["temperature", "humidity"]
        let alertClasses = card["alert_classes"]?.arrayValue?.compactMap(\.stringValue) ?? ["moisture", "motion"]
        let compact = card["display_type"]?.stringValue == "compact" || (area?.picture == nil && card["display_type"] == nil)
        let tint = card["color"]?.stringValue.flatMap { context.namedColor($0) } ?? .accentColor
        let sensors = sensorClasses.compactMap { AreaSummary.average(members, deviceClass: $0, context: context) }
        let alerts = alertClasses.flatMap { cls in
            members.filter { id in
                HAEntityID.domain(of: id) == "binary_sensor"
                    && context.entities.state(id)?.attributes["device_class"]?.stringValue == cls
                    && context.entities.state(id)?.state == "on"
            }
        }
        let features = card["features"]?.arrayValue ?? []
        let layout = FeatureLayout(card)
        // The legacy quick toggle only without configured features (the new area card has none).
        let toggles = card["features"] == nil ? members.filter { ["light", "switch", "fan"].contains(HAEntityID.domain(of: $0)) } : []
        let lightsOn = toggles.filter { context.displayedIsOn($0) }

        ZStack(alignment: .bottomLeading) {
            if !compact, let picture = area?.picture {
                RemoteImage(path: picture, contentMode: .fill)
                    .overlay(LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom))
            }
            if compact && card["features"] != nil {
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: EntityIcon.symbol(icon: area?.icon ?? "mdi:texture-box", state: nil, entityID: nil))
                            .font(.title3)
                            .foregroundStyle(tint)
                            .frame(width: 40, height: 40)
                            .background(tint.opacity(0.15), in: Circle())
                        VStack(alignment: .leading, spacing: 1) {
                            Text(card["name"]?.stringValue ?? area?.name ?? areaID).font(.subheadline.weight(.semibold)).lineLimit(1)
                            if !sensors.isEmpty {
                                Text(sensors.joined(separator: " · ")).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                        if layout.inlineCount > 0 {
                            CardFeaturesView(features: Array(features.prefix(1)), entityID: nil, areaID: areaID, excludedEntities: excluded, tint: tint, inline: true)
                        }
                    }
                    .frame(maxHeight: .infinity)
                    if layout.belowCount > 0 {
                        FeatureGrid(features: Array(features.dropFirst(layout.inlineCount)), columns: layout.columns, entityID: nil,
                                    areaID: areaID, excludedEntities: excluded, tint: tint)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    if compact {
                        Image(systemName: EntityIcon.symbol(icon: area?.icon ?? "mdi:texture-box", state: nil, entityID: nil))
                            .font(.title3)
                            .foregroundStyle(tint)
                            .frame(width: 40, height: 40)
                            .background(tint.opacity(0.15), in: Circle())
                    }
                    Spacer()
                    ForEach(alerts.prefix(3), id: \.self) { id in
                        Image(systemName: EntityIcon.symbol(icon: nil, state: context.entities.state(id), entityID: id))
                            .foregroundStyle(.white)
                            .padding(6)
                            .background(context.namedColor("red") ?? .red, in: Circle())
                    }
                }
                Spacer(minLength: 0)
                Text(card["name"]?.stringValue ?? area?.name ?? areaID)
                    .font(.headline)
                    .lineLimit(1)
                if !sensors.isEmpty {
                    Text(sensors.joined(separator: "  "))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(compact ? .secondary : Color.white.opacity(0.85))
                        .lineLimit(1)
                }
                if !toggles.isEmpty {
                    Button {
                        let target = lightsOn.isEmpty
                        for id in toggles where context.displayedIsOn(id) != target { context.toggle(id) }
                    } label: {
                        Label(lightsOn.isEmpty ? "Alle aus" : "\(lightsOn.count) an", systemImage: lightsOn.isEmpty ? "lightbulb" : "lightbulb.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(lightsOn.isEmpty ? .secondary : tint)
                    .accessibilityLabel(lightsOn.isEmpty ? "Alles einschalten" : "Alles ausschalten")
                }
                if !features.isEmpty {
                    CardFeaturesView(features: features, entityID: nil, areaID: areaID, excludedEntities: excluded, tint: tint)
                }
            }
            .foregroundStyle(compact ? Color.primary : .white)
            .padding(12)
            }
        }
        .frame(maxWidth: .infinity, minHeight: compact ? 0 : 120, maxHeight: .infinity, alignment: .bottomLeading)
        .background(CardSurface.background)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            if let path = card["navigation_path"]?.stringValue {
                context.perform(CardAction(kind: .navigate(path: path)), entity: nil)
            } else {
                context.perform(CardAction.parse(card["tap_action"]), entity: nil)
            }
        }
    }
}

enum AreaSummary {
    /// Mean of the area's sensors of a device class, formatted with their unit.
    @MainActor
    static func average(_ entityIDs: [String], deviceClass: String, context: DashboardContext) -> String? {
        let states = entityIDs.compactMap { context.entities.state($0) }.filter {
            HAEntityID.domain(of: $0.entityID) == "sensor" && $0.attributes["device_class"]?.stringValue == deviceClass
        }
        let values = states.compactMap { Double($0.state) }
        guard !values.isEmpty, let unit = states.first?.attributes["unit_of_measurement"]?.stringValue else { return nil }
        let mean = values.reduce(0, +) / Double(values.count)
        return "\(mean.formatted(.number.precision(.fractionLength(0...1)))) \(unit)"
    }
}

// MARK: - Picture glance

/// `type: picture-glance` – an image or camera with a title and entity icons over it.
struct PictureGlanceCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let cameraID = card["camera_image"]?.stringValue
        let camera = cameraID.flatMap { context.entities.state($0) }
        let mainEntity = card.entity
        let mainState = mainEntity.flatMap { context.entities.state($0) }
        let stateImage = mainState.flatMap { card["state_image"]?[$0.state]?.stringValue }
        let path = stateImage ?? camera?.attributes["entity_picture"]?.stringValue ?? card["image"]?.stringValue
        let rows = (card["entities"]?.arrayValue ?? []).compactMap(EntityRowConfig.init).filter { $0.entity != nil }
        let tap = CardAction.parse(card["tap_action"], fallback: mainEntity != nil || cameraID != nil ? CardAction(kind: .moreInfo(entity: mainEntity ?? cameraID)) : .none)

        ZStack(alignment: .bottom) {
            CardPicture(path: path, cameraID: stateImage == nil ? cameraID : nil, live: card["camera_view"]?.stringValue == "live", contentMode: .fill)
                .frame(maxWidth: .infinity, minHeight: 140, maxHeight: .infinity)
                .clipped()
                .contentShape(Rectangle())
                .onTapGesture { context.perform(tap, entity: mainEntity ?? cameraID) }
            HStack(spacing: 4) {
                if let title = card["title"]?.stringValue {
                    Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                }
                Spacer(minLength: 4)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    let id = row.entity ?? ""
                    let state = context.entities.state(id)
                    let toggleable = ToggleResolver.toggleDomains.contains(HAEntityID.domain(of: id))
                    Button {
                        let fallback = toggleable ? CardAction(kind: .toggle) : CardAction(kind: .moreInfo(entity: nil))
                        context.perform(CardAction.parse(row.raw["tap_action"], fallback: fallback), entity: id)
                    } label: {
                        Image(systemName: EntityIcon.symbol(icon: row.icon, state: state, entityID: id))
                            .font(.body)
                            .foregroundStyle(HAColor.isActive(state) ? Color.yellow : .white.opacity(0.8))
                            .frame(width: 34, height: 34)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(context.name(row.raw["name"], entityID: id))
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.black.opacity(0.4))
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Picture elements

/// `type: picture-elements` – an image with elements positioned by their CSS `style`
/// (`left` / `top` in %, centred by default like the frontend's translate(-50%, -50%)).
struct PictureElementsCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let cameraID = card["camera_image"]?.stringValue
        let camera = cameraID.flatMap { context.entities.state($0) }
        let mainState = card.entity.flatMap { context.entities.state($0) }
        let stateImage = mainState.flatMap { card["state_image"]?[$0.state]?.stringValue }
        let path = stateImage ?? camera?.attributes["entity_picture"]?.stringValue ?? card["image"]?.stringValue
        let elements = PictureElementLayout.flatten(card["elements"]?.arrayValue ?? [], context: context)

        CardPicture(path: path, cameraID: stateImage == nil ? cameraID : nil, live: card["camera_view"]?.stringValue == "live", contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    ForEach(Array(elements.enumerated()), id: \.offset) { _, element in
                        PictureElementView(element: element)
                            .position(PictureElementLayout.position(element["style"], in: proxy.size))
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .background(CardSurface.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

enum PictureElementLayout {
    /// Resolves `type: conditional` elements (`hui-conditional-element`): their `elements`
    /// take part while every condition holds, each positioned by its own style.
    @MainActor
    static func flatten(_ elements: [JSONValue], context: DashboardContext) -> [JSONValue] {
        elements.flatMap { element -> [JSONValue] in
            guard element["type"]?.stringValue == "conditional" else { return [element] }
            let conditions = VisibilityCondition.parse(element["conditions"]?.arrayValue ?? [])
            guard VisibilityCondition.allMet(conditions, in: context.conditionContext(width: 0, viewColumns: nil)) else { return [] }
            return flatten(element["elements"]?.arrayValue ?? [], context: context)
        }
    }

    /// Reads `left` / `top` percentages (or px) from the element's style.
    static func position(_ style: JSONValue?, in size: CGSize) -> CGPoint {
        func value(_ key: String, total: CGFloat) -> CGFloat {
            guard let text = style?[key]?.stringCoerced?.trimmingCharacters(in: .whitespaces) else { return total / 2 }
            if text.hasSuffix("%"), let percent = Double(text.dropLast()) { return total * percent / 100 }
            if text.hasSuffix("px"), let px = Double(text.dropLast(2)) { return px }
            return Double(text).map { CGFloat($0) } ?? total / 2
        }
        return CGPoint(x: value("left", total: size.width), y: value("top", total: size.height))
    }
}

private struct PictureElementView: View {
    @Environment(DashboardContext.self) private var context
    let element: JSONValue

    var body: some View {
        let entityID = element["entity"]?.stringValue
        let state = entityID.flatMap { context.entities.state($0) }
        let tap = CardAction.parse(element["tap_action"], fallback: entityID == nil ? .none : CardAction(kind: .moreInfo(entity: nil)))
        let color = element["style"]?["color"]?.stringValue.flatMap { CSSColor($0).map(Color.init(css:)) } ?? .white

        Group {
            switch element["type"]?.stringValue {
            case "state-icon":
                Image(systemName: EntityIcon.symbol(icon: element["icon"]?.stringValue, state: state, entityID: entityID))
                    .font(.title3)
                    .foregroundStyle(HAColor.isActive(state) ? context.stateColor(state, entityID: entityID ?? "") : color)
                    .shadow(radius: 2)
            case "state-label":
                Text((element["prefix"]?.stringValue ?? "") + (element["attribute"]?.stringValue.flatMap { state?.attributes[$0]?.stringCoerced } ?? state.map { context.client.displayState($0) } ?? "—") + (element["suffix"]?.stringValue ?? ""))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(color)
                    .shadow(radius: 2)
            case "state-badge":
                Text(state.map { context.client.displayState($0) } ?? "—")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.regularMaterial, in: Capsule())
            case "icon":
                Image(systemName: EntityIcon.symbol(icon: element["icon"]?.stringValue, state: nil, entityID: nil))
                    .font(.title3)
                    .foregroundStyle(color)
                    .shadow(radius: 2)
            case "service-button":
                Text(element["title"]?.stringValue ?? "")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(.regularMaterial, in: Capsule())
            case "image":
                RemoteImage(path: element["image"]?.stringValue ?? state?.attributes["entity_picture"]?.stringValue, contentMode: .fit)
                    .frame(maxWidth: 120, maxHeight: 120)
            default:
                EmptyView()
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if element["type"]?.stringValue == "service-button", let service = element["service"]?.stringValue ?? element["action"]?.stringValue {
                let parts = service.split(separator: ".", maxSplits: 1).map(String.init)
                if parts.count == 2 {
                    let data = (element["service_data"] ?? element["data"])?.objectValue ?? [:]
                    context.run(HAServiceCall(domain: parts[0], service: parts[1], data: data, target: element["target"]?.objectValue ?? [:]), entity: nil)
                }
            } else {
                context.perform(tap, entity: entityID)
            }
        }
    }
}
