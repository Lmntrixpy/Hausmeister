import HACore
import HADashboard
import SwiftUI

/// `type: gauge` – semicircle gauge with severity colours or needle with levels.
struct GaugeCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let model = GaugeModel(card)
        let value = card["attribute"]?.stringValue.flatMap { state?.attributes[$0]?.doubleValue } ?? state.flatMap { Double($0.state) }
        let unit = card["unit"]?.stringValue ?? state?.attributes["unit_of_measurement"]?.stringValue ?? ""
        let name = context.name(card["name"], entityID: entityID)
        let tap = CardAction.parse(card["tap_action"], fallback: CardAction(kind: .moreInfo(entity: nil)))

        VStack(spacing: 4) {
            if let value {
                let label = Text(Self.format(value, state: state) + (unit.isEmpty ? "" : " \(unit)"))
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .contentTransition(.numericText(value: value))
                if model.needle {
                    // The needle starts at the centre, so the value goes below the arc.
                    GaugeArc(model: model, value: value, bottomInset: 0)
                        .animation(.snappy, value: value)
                    label
                } else {
                    GaugeArc(model: model, value: value)
                        .overlay(alignment: .bottom) { label }
                        .animation(.snappy, value: value)
                }
            } else if !context.entities.hasSnapshot {
                GaugeArc(model: model, value: model.min)
                    .overlay(alignment: .bottom) { Text("—").font(.title3.weight(.semibold)) }
                    .redacted(reason: .placeholder)
            } else {
                Label(state.map { context.client.displayState($0) } ?? "Entität nicht gefunden", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity)
            }
            Text(name).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
        }
        .cardSurface(padding: 12)
        .contentShape(Rectangle())
        .onTapGesture { context.perform(tap, entity: entityID) }
        .onLongPressGesture { context.perform(CardAction.parse(card["hold_action"]), entity: entityID) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(value.map { "\(Self.format($0, state: state)) \(unit)" } ?? "")
    }

    /// Keeps the precision the entity reports (e.g. 1,809 €).
    static func format(_ value: Double, state: HAEntityState?) -> String {
        let decimals = state.flatMap { s in s.state.split(separator: ".").dropFirst().first?.count } ?? 0
        return value.formatted(.number.precision(.fractionLength(min(decimals, 3))))
    }

    /// `severityMap` of the gauge card: theme variables with the frontend's default colours.
    static func color(_ name: String?, palette: ThemePalette) -> Color {
        let info = palette.color("info-color") ?? Color(hex: 0x039BE5)
        switch name {
        case "green": return palette.color("success-color") ?? Color(hex: 0x43A047)
        case "yellow": return palette.color("warning-color") ?? Color(hex: 0xFFA600)
        case "red": return palette.color("error-color") ?? Color(hex: 0xDB4437)
        case "normal", nil: return info
        case let other?: return palette.named(other) ?? HAColor.named(other) ?? info
        }
    }
}

/// The 180° arc of `ha-gauge`.
struct GaugeArc: View {
    @Environment(\.themePalette) private var palette
    let model: GaugeModel
    let value: Double
    var bottomInset: CGFloat = 22

    var body: some View {
        Canvas { context, size in
            let lineWidth = min(size.width, size.height * 2) * 0.1
            let radius = min(size.width / 2, size.height) - lineWidth / 2
            let center = CGPoint(x: size.width / 2, y: size.height - 2)
            func arc(_ from: Double, _ to: Double) -> Path {
                var path = Path()
                path.addArc(center: center, radius: radius, startAngle: .degrees(180 + 180 * from), endAngle: .degrees(180 + 180 * to), clockwise: false)
                return path
            }
            let style = StrokeStyle(lineWidth: lineWidth, lineCap: .butt)
            context.stroke(arc(0, 1), with: .color(.secondary.opacity(0.2)), style: style)
            let fraction = model.fraction(value)
            if model.needle {
                // Coloured level bands, then the needle.
                let levels = model.levels.isEmpty ? [GaugeModel.Level(from: model.min, color: "normal", label: nil)] : model.levels
                for (index, level) in levels.enumerated() {
                    let from = model.fraction(level.from)
                    let to = index + 1 < levels.count ? model.fraction(levels[index + 1].from) : 1
                    if to > from { context.stroke(arc(from, to), with: .color(GaugeCardView.color(level.color, palette: palette)), style: style) }
                }
                let angle = Angle.degrees(180 + 180 * fraction).radians
                var needle = Path()
                needle.move(to: center)
                needle.addLine(to: CGPoint(x: center.x + cos(angle) * (radius + lineWidth / 2), y: center.y + sin(angle) * (radius + lineWidth / 2)))
                context.stroke(needle, with: .color(.primary), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                context.fill(Path(ellipseIn: CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10)), with: .color(.primary))
            } else if fraction > 0 {
                context.stroke(arc(0, fraction), with: .color(GaugeCardView.color(model.color(for: value), palette: palette)), style: style)
            }
        }
        .aspectRatio(2, contentMode: .fit)
        .frame(maxWidth: 250)
        .padding(.bottom, bottomInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
