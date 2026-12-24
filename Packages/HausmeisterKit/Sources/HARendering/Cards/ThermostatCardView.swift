import HACore
import HADashboard
import SwiftUI

/// `type: thermostat` – circular target-temperature dial (ha-state-control-climate-temperature).
struct ThermostatCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var pendingTarget: Double?

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let name = context.name(card["name"], entityID: entityID)
        let unit = state?.attributes["temperature_unit"]?.stringValue ?? "°C"
        let range = ClimateControls.range(state)
        let serverTarget = state?.attributes["temperature"]?.doubleValue
        let target = pendingTarget ?? serverTarget
        let current = state?.attributes["current_temperature"]?.doubleValue
        let currentFirst = card["show_current_as_primary"]?.boolValue == true
        let active = HAColor.isActive(state)
        let color = active ? context.stateColor(state, entityID: entityID) : Color.secondary
        let available = state != nil && state?.isUnavailable == false

        VStack(spacing: 6) {
            HStack {
                Text(name).font(.headline).lineLimit(1)
                Spacer()
                Button { context.perform(CardAction(kind: .moreInfo(entity: nil)), entity: entityID) } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Details")
            }
            GeometryReader { proxy in
                let side = min(proxy.size.width, proxy.size.height)
                ZStack {
                    ThermostatRing(range: range, target: target, current: current, color: color, isEnabled: available && target != nil) { value, ended in
                        pendingTarget = (value / ClimateControls.step(state)).rounded() * ClimateControls.step(state)
                        if ended { commit(entityID: entityID) }
                    }
                    VStack(spacing: 2) {
                        Text(state.map { context.client.displayState($0) } ?? "—")
                            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        let primary = currentFirst ? current : target
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(primary.map { Self.format($0) } ?? "—")
                                .font(.system(size: side * 0.2, weight: .semibold, design: .rounded).monospacedDigit())
                                .contentTransition(.numericText(value: primary ?? 0))
                            Text(unit).font(.system(size: side * 0.08, weight: .medium))
                        }
                        if let secondary = currentFirst ? target : current {
                            Label(Self.format(secondary) + " \(unit)", systemImage: currentFirst ? "target" : "thermometer.medium")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .animation(.snappy, value: target)
                }
                .frame(width: side, height: side)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack(spacing: 12) {
                stepButton("minus", delta: -1, state: state, entityID: entityID)
                ThermostatModeMenu(entityID: entityID, state: state)
                stepButton("plus", delta: 1, state: state, entityID: entityID)
            }
            .disabled(!available)
            if let features = card["features"]?.arrayValue, !features.isEmpty {
                CardFeaturesView(features: features, entityID: entityID,
                                 tint: TileStyle.featureTint(card: card, state: state, entityID: entityID, context: context))
            }
        }
        .cardSurface(padding: 12)
        .onChange(of: serverTarget) { pendingTarget = nil }
        .onChange(of: state) { context.stateDidChange(entityID) }
        .task(id: pendingTarget) {
            // Buttons: send after the user stops tapping.
            guard pendingTarget != nil else { return }
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            commit(entityID: entityID)
        }
    }

    private func stepButton(_ symbol: String, delta: Int, state: HAEntityState?, entityID: String) -> some View {
        Button {
            guard let base = pendingTarget ?? state?.attributes["temperature"]?.doubleValue else { return }
            pendingTarget = ClimateControls.adjusted(base, by: delta, state: state)
        } label: {
            Image(systemName: symbol).font(.title3.weight(.semibold)).frame(width: 44, height: 44)
                .background(.fill.tertiary, in: Circle())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(delta > 0 ? "Wärmer" : "Kälter")
    }

    private func commit(entityID: String) {
        guard let value = pendingTarget else { return }
        context.run(HAServiceCall(domain: "climate", service: "set_temperature", entityID: entityID, data: ["temperature": .number(value)]), entity: entityID)
    }

    static func format(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(value.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 1)))
    }
}

/// 270° ring: track, target arc and a draggable handle; a tick marks the current value.
struct ThermostatRing: View {
    let range: ClosedRange<Double>
    let target: Double?
    let current: Double?
    let color: Color
    let isEnabled: Bool
    let onChange: (Double, _ ended: Bool) -> Void

    private let start = 135.0
    private let sweep = 270.0

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let lineWidth = side * 0.09
            let radius = side / 2 - lineWidth / 2
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            ZStack {
                RingArc(start: start, sweep: sweep, from: 0, to: 1).stroke(.secondary.opacity(0.18), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                if let target {
                    RingArc(start: start, sweep: sweep, from: 0, to: fraction(target)).stroke(color.opacity(0.85), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    Circle().fill(.white).shadow(radius: 2)
                        .frame(width: lineWidth * 0.8, height: lineWidth * 0.8)
                        .position(point(fraction(target), radius: radius, center: CGPoint(x: radius, y: radius)))
                }
                if let current {
                    Capsule().fill(.primary)
                        .frame(width: 3, height: lineWidth * 0.9)
                        .rotationEffect(.degrees(start + sweep * fraction(current) + 90))
                        .position(point(fraction(current), radius: radius, center: CGPoint(x: radius, y: radius)))
                }
            }
            .frame(width: radius * 2, height: radius * 2)
            .position(center)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { gesture in if isEnabled { onChange(value(at: gesture.location, center: center), false) } }
                .onEnded { gesture in if isEnabled { onChange(value(at: gesture.location, center: center), true) } })
        }
        .accessibilityHidden(true)
    }

    private func fraction(_ value: Double) -> Double {
        min(1, max(0, (value - range.lowerBound) / (range.upperBound - range.lowerBound)))
    }

    private func point(_ fraction: Double, radius: Double, center: CGPoint) -> CGPoint {
        let angle = Angle.degrees(start + sweep * fraction).radians
        return CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
    }

    private func value(at location: CGPoint, center: CGPoint) -> Double {
        var degrees = atan2(location.y - center.y, location.x - center.x) * 180 / .pi
        degrees -= start
        while degrees < 0 { degrees += 360 }
        // The gap at the bottom snaps to the nearer end.
        let fraction = degrees <= sweep ? degrees / sweep : (degrees - sweep < (360 - sweep) / 2 ? 1 : 0)
        return range.lowerBound + fraction * (range.upperBound - range.lowerBound)
    }
}

/// Arc segment of a ring inscribed in the shape's rect (angles in degrees, 0° = east).
struct RingArc: Shape {
    let start: Double
    let sweep: Double
    var from: Double
    var to: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(from, to) }
        set { from = newValue.first; to = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: min(rect.width, rect.height) / 2,
                        startAngle: .degrees(start + sweep * from), endAngle: .degrees(start + sweep * to), clockwise: false)
        }
    }
}

/// Native menu for `hvac_modes`.
struct ThermostatModeMenu: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState?

    var body: some View {
        let modes = state?.attributes["hvac_modes"]?.arrayValue?.compactMap(\.stringValue) ?? []
        let translations = context.client.translations
        Menu {
            ForEach(modes, id: \.self) { mode in
                Button {
                    context.run(HAServiceCall(domain: "climate", service: "set_hvac_mode", entityID: entityID, data: ["hvac_mode": .string(mode)]), entity: entityID)
                } label: {
                    Label(translations.translatedState(mode, domain: "climate", deviceClass: nil) ?? mode, systemImage: mode == state?.state ? "checkmark" : EntityIcon.hvacSymbol(mode))
                }
            }
        } label: {
            Image(systemName: EntityIcon.hvacSymbol(state?.state ?? "off"))
                .font(.title3.weight(.semibold))
                .frame(width: 44, height: 44)
                .foregroundStyle(HAColor.isActive(state) ? context.stateColor(state, entityID: entityID) : .secondary)
                .background(.fill.tertiary, in: Circle())
        }
        .disabled(modes.isEmpty)
        .accessibilityLabel("Modus")
    }
}
