import HACore
import HADashboard
import SwiftUI

/// `type: gauge` – a 180° dial like `ha-gauge`: severity colour or needle with level bands.
/// The value sits inside the arc; minimum and maximum mark the ends.
struct GaugeCardView: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.cardPlacement) private var placement
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let model = GaugeModel(card)
        let value = card["attribute"]?.stringValue.flatMap { state?.attributes[$0]?.doubleValue } ?? state.flatMap { Double($0.state) }
        let unit = card["unit"]?.stringValue ?? state?.attributes["unit_of_measurement"]?.stringValue ?? ""
        let name = context.name(card["name"], entityID: entityID)
        let tap = CardAction.parse(card["tap_action"], fallback: CardAction(kind: .moreInfo(entity: nil)))
        let precision = Self.decimals(state)

        VStack(spacing: 2) {
            Group {
                if let value {
                    GaugeDial(model: model, value: value, decimals: precision, unit: unit)
                        .animation(.smooth(duration: 0.6), value: value)
                } else if !context.entities.hasSnapshot {
                    GaugeDial(model: model, value: model.min, decimals: 0, unit: unit, placeholder: true)
                        .redacted(reason: .placeholder)
                } else {
                    Label(state.map { context.client.displayState($0) } ?? String(localized: "Entität nicht gefunden"), systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            // In a fixed grid cell the dial takes the space that is left; elsewhere it keeps
            // the proportions of the frontend's gauge.
            .modifier(DialSizing(fillsCell: placement.fillsCell))
            Text(name)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .cardSurface(padding: 12)
        .contentShape(Rectangle())
        .onTapGesture { context.perform(tap, entity: entityID) }
        .onLongPressGesture { context.perform(CardAction.parse(card["hold_action"]), entity: entityID) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(value.map { "\(Self.format($0, decimals: precision)) \(unit)" } ?? "")
    }

    /// The precision the entity reports (e.g. 1,809 €), at most three decimals.
    static func decimals(_ state: HAEntityState?) -> Int {
        min(state.flatMap { s in s.state.split(separator: ".").dropFirst().first?.count } ?? 0, 3)
    }

    static func format(_ value: Double, decimals: Int) -> String {
        value.formatted(.number.precision(.fractionLength(decimals)))
    }

    /// Kept for callers that format with the entity's precision.
    static func format(_ value: Double, state: HAEntityState?) -> String {
        format(value, decimals: decimals(state))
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

private struct DialSizing: ViewModifier {
    let fillsCell: Bool

    func body(content: Content) -> some View {
        if fillsCell {
            content.frame(maxWidth: .infinity, minHeight: 60, maxHeight: .infinity)
        } else {
            content
                .aspectRatio(1.75, contentMode: .fit)
                .frame(maxWidth: 260)
                .frame(maxWidth: .infinity)
        }
    }
}

/// The dial: track, value arc or level bands with needle, value and range labels.
/// The whole drawing is fitted into the available rectangle, so nothing is ever clipped.
struct GaugeDial: View, Animatable {
    @Environment(\.themePalette) private var palette
    let model: GaugeModel
    var value: Double
    let decimals: Int
    let unit: String
    var placeholder = false
    /// Text shown instead of the formatted value (e.g. the grid neutrality's absolute kWh).
    var valueText: String?
    var showsRange = true

    nonisolated var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let geometry = DialGeometry(size: size, needle: model.needle)
            let fraction = model.fraction(value)
            let track = GraphicsContext.Shading.color(.secondary.opacity(0.16))

            if model.needle {
                // Level bands with small gaps, like segments of a scale.
                let levels = model.levels.isEmpty ? [GaugeModel.Level(from: model.min, color: "normal", label: nil)] : model.levels
                let gap = 0.008
                for (index, level) in levels.enumerated() {
                    let from = model.fraction(level.from)
                    let to = index + 1 < levels.count ? model.fraction(levels[index + 1].from) : 1
                    guard to > from else { continue }
                    let start = index == 0 ? from : from + gap
                    let end = index + 1 < levels.count ? to - gap : to
                    context.stroke(geometry.arc(start, max(start, end)),
                                   with: .color(GaugeCardView.color(level.color, palette: palette).opacity(0.9)),
                                   style: geometry.stroke(cap: .butt))
                }
                drawNeedle(in: &context, geometry: geometry, fraction: fraction)
            } else {
                context.stroke(geometry.arc(0, 1), with: track, style: geometry.stroke(cap: .round))
                if fraction > 0.001 {
                    let color = GaugeCardView.color(model.color(for: value), palette: palette)
                    context.stroke(geometry.arc(0, fraction), with: .color(color), style: geometry.stroke(cap: .round))
                }
            }

            // Value and unit: inside the arc, or below the hub of the needle.
            let valueText = placeholder ? "—" : (self.valueText ?? GaugeCardView.format(value, decimals: decimals))
            let numberSize = geometry.radius * (model.needle ? 0.36 : 0.44)
            let number = Text(valueText).font(.system(size: numberSize, weight: .semibold, design: .rounded)).monospacedDigit()
            let unitText = Text(unit.isEmpty ? "" : " \(unit)").font(.system(size: numberSize * 0.48, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
            let label = Text("\(number)\(unitText)")
            let valuePoint = model.needle
                ? CGPoint(x: geometry.center.x, y: geometry.center.y + geometry.labelBand / 2 + 2)
                : CGPoint(x: geometry.center.x, y: geometry.center.y - numberSize * 0.42)
            context.draw(label, at: valuePoint, anchor: .center)

            // Range at both ends of the arc.
            if !model.needle && showsRange {
                let rangeFont = Font.system(size: max(9, geometry.radius * 0.13), weight: .medium, design: .rounded)
                let y = geometry.center.y + geometry.lineWidth / 2 + 2
                context.draw(Text(Self.short(model.min)).font(rangeFont).foregroundStyle(.tertiary),
                             at: CGPoint(x: geometry.center.x - geometry.radius, y: y), anchor: .top)
                context.draw(Text(Self.short(model.max)).font(rangeFont).foregroundStyle(.tertiary),
                             at: CGPoint(x: geometry.center.x + geometry.radius, y: y), anchor: .top)
            }
        }
    }

    private func drawNeedle(in context: inout GraphicsContext, geometry: DialGeometry, fraction: Double) {
        let angle = Angle.degrees(180 + 180 * fraction).radians
        let length = geometry.radius + geometry.lineWidth * 0.35
        let tip = CGPoint(x: geometry.center.x + cos(angle) * length, y: geometry.center.y + sin(angle) * length)
        let base = max(3, geometry.lineWidth * 0.32)
        let normal = angle + .pi / 2
        var needle = Path()
        needle.move(to: tip)
        needle.addLine(to: CGPoint(x: geometry.center.x + cos(normal) * base, y: geometry.center.y + sin(normal) * base))
        needle.addLine(to: CGPoint(x: geometry.center.x - cos(normal) * base, y: geometry.center.y - sin(normal) * base))
        needle.closeSubpath()
        context.fill(needle, with: .color(.primary))
        let hub = base * 1.9
        context.fill(Path(ellipseIn: CGRect(x: geometry.center.x - hub, y: geometry.center.y - hub, width: hub * 2, height: hub * 2)), with: .color(.primary))
    }

    /// Range labels without needless decimals.
    static func short(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }
}

/// Fits the half circle (plus room below it for range or value labels) into a rectangle.
private struct DialGeometry {
    let center: CGPoint
    let radius: CGFloat
    let lineWidth: CGFloat
    /// Height reserved below the centre line.
    let labelBand: CGFloat

    init(size: CGSize, needle: Bool) {
        // Below the centre: range labels (needle: the value) need some room.
        let bandFactor: CGFloat = needle ? 0.36 : 0.3
        // Height used = radius + lineWidth/2 + band, with lineWidth = 0.17 r.
        let widthBound = (size.width / 2) / (1 + 0.085 + 0.02)
        let heightBound = size.height / (1 + 0.085 + bandFactor)
        let radius = max(8, min(widthBound, heightBound))
        let lineWidth = radius * 0.17
        let used = radius + lineWidth / 2 + radius * bandFactor
        self.radius = radius
        self.lineWidth = lineWidth
        labelBand = radius * bandFactor
        center = CGPoint(x: size.width / 2, y: (size.height - used) / 2 + radius + lineWidth / 2)
    }

    func arc(_ from: Double, _ to: Double) -> Path {
        var path = Path()
        path.addArc(center: center, radius: radius, startAngle: .degrees(180 + 180 * from), endAngle: .degrees(180 + 180 * to), clockwise: false)
        return path
    }

    func stroke(cap: CGLineCap) -> StrokeStyle {
        StrokeStyle(lineWidth: lineWidth, lineCap: cap)
    }
}
