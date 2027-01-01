import HACore
import HADashboard
import SwiftUI

/// `type: energy-distribution` – where the energy of the period came from and went to, laid out
/// like the frontend's diagram: low-carbon share, solar and gas on top, grid and home in the
/// middle, battery and water below, with a dot moving along every active flow.
struct EnergyDistributionCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        EnergyCardShell(card: card) { collection, data in
            EnergyDistributionDiagram(values: EnergyDistribution(data), gasUnit: data.gasUnit, waterUnit: data.waterUnit,
                                      // The level is today's, so it only fits a period up to now.
                                      stateOfCharge: collection.isCurrentPeriod ? stateOfCharge(data.prefs) : nil,
                                      homeName: data.prefs.sources(.home).first?.name ?? context.client.config?.locationName ?? String(localized: "Zuhause"),
                                      electricityMap: electricityMap(data))
            if card["link_dashboard"]?.boolValue == true {
                Button("Zum Energie-Dashboard") {
                    context.perform(CardAction(kind: .navigate(path: "/energy")), entity: nil)
                }
                .font(.footnote)
                .buttonStyle(.borderless)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private func stateOfCharge(_ prefs: EnergyPreferences) -> Double? {
        EnergyDistribution.stateOfCharge(prefs) { id in
            guard let state = context.entities.state(id), let value = Double(state.state) else { return nil }
            return (value, state.attributes["unit_of_measurement"]?.stringValue)
        }
    }

    /// Where the CO2 Signal integration has its data from.
    private func electricityMap(_ data: EnergyData) -> URL? {
        guard let sensor = data.co2SignalEntity else { return nil }
        let base = URL(string: "https://app.electricitymaps.com")!
        guard let zone = context.entities.state(sensor)?.attributes["country_code"]?.stringValue else { return base }
        return base.appending(path: "zone").appending(path: zone)
    }
}

/// Positions of the circles and the lines between them (`hui-energy-distribution-card` with its
/// SVG), for one width.
struct EnergyDistributionLayout: Equatable {
    enum Place: Hashable { case lowCarbon, solar, topRight, grid, home, battery, water }
    enum Line: Hashable { case solarToGrid, solarToHome, solarToBattery, gridToHome, batteryToHome, batteryToGrid, lowCarbonToGrid, topRightToHome, waterToHome }

    static let circle: CGFloat = 80, label: CGFloat = 20, gap: CGFloat = 30, maxWidth: CGFloat = 500

    let size: CGSize
    /// Everything shrinks together where three circles don't fit side by side.
    let scale: CGFloat
    private(set) var centers: [Place: CGPoint] = [:]
    private(set) var lines: [Line: Path] = [:]
    var radius: CGFloat { Self.circle / 2 * scale }

    init(_ values: EnergyDistribution, width: CGFloat) {
        let hasGas = values.gas != nil, hasWater = values.water != nil
        let hasSolar = values.solar != nil, hasBattery = values.toBattery != nil, hasGrid = values.fromGrid != nil
        let hasTop = values.lowCarbon != nil || hasSolar || hasGas || hasWater
        let hasBottom = hasBattery || (hasGas && hasWater)
        scale = min(1, max(0.4, width / 290))
        let k = scale, r = Self.circle / 2 * k
        let content = min(width, Self.maxWidth)
        let left = (width - content) / 2 + r + 2, right = (width + content) / 2 - r - 2, middle = width / 2

        var y: CGFloat = 0
        if hasTop {
            let center = (Self.label + Self.circle / 2) * k
            if values.lowCarbon != nil { centers[.lowCarbon] = CGPoint(x: left, y: center) }
            if hasSolar { centers[.solar] = CGPoint(x: middle, y: center) }
            if hasGas || hasWater { centers[.topRight] = CGPoint(x: right, y: center) }
            y = (Self.label + Self.circle + Self.gap) * k
        }
        let row = y + r
        if hasGrid { centers[.grid] = CGPoint(x: left, y: row) }
        centers[.home] = CGPoint(x: right, y: row)
        y = row + r + Self.label * k
        if hasBottom {
            let center = y + (Self.gap - Self.label) * k + r
            if hasBattery { centers[.battery] = CGPoint(x: middle, y: center) }
            if hasGas && hasWater { centers[.water] = CGPoint(x: right, y: center) }
            y = center + r + Self.label * k
        }
        size = CGSize(width: width, height: y)

        /// Edge of a circle at a distance from its centre line.
        func edge(_ offset: CGFloat) -> CGFloat { sqrt(max(0, r * r - offset * offset)) }
        // Lines next to each other are this far apart, as in the frontend's 100 × 100 drawing.
        let unit = min(3.4, max(1.3, (right - left - 2 * r) / 100)) * max(k, 0.7)
        let offset = (hasBattery ? 5 : 3) * unit

        /// From the middle column (going down from solar or up from the battery) round a corner to
        /// the grid or the home.
        func corner(from: CGPoint, down: Bool, toRight: Bool, lineY: CGFloat) -> Path {
            let sideways: CGFloat = toRight ? 1 : -1, vertical: CGFloat = down ? 1 : -1
            let x = from.x + sideways * offset
            let start = CGPoint(x: x, y: from.y + vertical * edge(offset))
            let end = CGPoint(x: toRight ? right - edge(lineY - row) : left + edge(lineY - row), y: lineY)
            let bend = max(4, min(30 * unit, abs(lineY - start.y), abs(end.x - x)))
            var path = Path()
            path.move(to: start)
            path.addLine(to: CGPoint(x: x, y: lineY - vertical * bend))
            path.addCurve(to: CGPoint(x: x + sideways * bend, y: lineY), control1: CGPoint(x: x, y: lineY - vertical * bend * 0.3),
                          control2: CGPoint(x: x + sideways * bend * 0.3, y: lineY))
            path.addLine(to: end)
            return path
        }
        func straight(_ from: CGPoint, _ to: CGPoint) -> Path {
            var path = Path()
            path.move(to: from)
            path.addLine(to: to)
            return path
        }
        func vertical(_ from: Place, _ to: Place) -> Path? {
            guard let a = centers[from], let b = centers[to] else { return nil }
            let direction: CGFloat = b.y > a.y ? 1 : -1
            return straight(CGPoint(x: a.x, y: a.y + direction * r), CGPoint(x: b.x, y: b.y - direction * r))
        }

        let gridLine = row + (hasSolar && !hasBattery ? offset : 0)
        if let solar = centers[.solar] {
            let lineY = row - offset
            lines[.solarToHome] = corner(from: solar, down: true, toRight: true, lineY: lineY)
            if hasGrid, values.toGrid != nil { lines[.solarToGrid] = corner(from: solar, down: true, toRight: false, lineY: lineY) }
        }
        if let battery = centers[.battery] {
            lines[.batteryToHome] = corner(from: battery, down: false, toRight: true, lineY: row + offset)
            if hasGrid { lines[.batteryToGrid] = corner(from: battery, down: false, toRight: false, lineY: row + offset) }
        }
        lines[.solarToBattery] = vertical(.solar, .battery)
        lines[.lowCarbonToGrid] = vertical(.lowCarbon, .grid)
        lines[.topRightToHome] = vertical(.topRight, .home)
        lines[.waterToHome] = vertical(.water, .home)
        if hasGrid {
            lines[.gridToHome] = straight(CGPoint(x: left + edge(gridLine - row), y: gridLine), CGPoint(x: right - edge(gridLine - row), y: gridLine))
        }
    }
}

struct EnergyDistributionDiagram: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let values: EnergyDistribution
    let gasUnit: String
    let waterUnit: String
    let stateOfCharge: Double?
    let homeName: String
    let electricityMap: URL?
    @State private var width: CGFloat = 320

    var body: some View {
        let layout = EnergyDistributionLayout(values, width: width)
        ZStack(alignment: .topLeading) {
            lines(layout)
            circles(layout)
        }
        .frame(maxWidth: .infinity, minHeight: layout.size.height, maxHeight: layout.size.height, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max(120, $0) }
        // The diagram means directions, not reading order.
        .environment(\.layoutDirection, .leftToRight)
    }

    // MARK: Lines

    private struct Flow {
        let line: EnergyDistributionLayout.Line
        let color: Color
        let duration: Double
        var isReversed = false
    }

    private func lines(_ layout: EnergyDistributionLayout) -> some View {
        let flows = flows
        let colors = lineColors
        return TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || flows.isEmpty)) { timeline in
            Canvas { canvas, _ in
                for (line, path) in layout.lines { canvas.stroke(path, with: .color(colors[line] ?? .secondary), lineWidth: 1) }
                guard !reduceMotion else { return }
                let time = timeline.date.timeIntervalSinceReferenceDate
                for flow in flows {
                    guard let path = layout.lines[flow.line] else { continue }
                    let progress = (time / flow.duration).truncatingRemainder(dividingBy: 1)
                    guard let point = path.trimmedPath(from: 0, to: max(0.001, flow.isReversed ? 1 - progress : progress)).currentPoint else { continue }
                    canvas.fill(Path(ellipseIn: CGRect(x: point.x - 3.5, y: point.y - 3.5, width: 7, height: 7)), with: .color(flow.color))
                }
            }
        }
        .accessibilityHidden(true)
    }

    private var lineColors: [EnergyDistributionLayout.Line: Color] {
        let flows = values.flows
        let battery: Color = EnergyDistribution.isFlowing(flows.batteryToGrid) ? EnergyColors.gridExport(context)
            : EnergyDistribution.isFlowing(flows.gridToBattery) ? EnergyColors.gridImport(context) : .secondary.opacity(0.4)
        return [
            .solarToGrid: EnergyColors.gridExport(context), .solarToHome: EnergyColors.solar(context), .solarToBattery: EnergyColors.batteryIn(context),
            .gridToHome: EnergyColors.gridImport(context), .batteryToHome: EnergyColors.batteryOut(context), .batteryToGrid: battery,
            .lowCarbonToGrid: EnergyColors.nonFossil(context), .topRightToHome: values.gas == nil ? EnergyColors.water(context) : EnergyColors.gas(context),
            .waterToHome: EnergyColors.water(context),
        ]
    }

    private var flows: [Flow] {
        let flows = values.flows
        func flow(_ line: EnergyDistributionLayout.Line, _ value: Double, _ color: Color, reversed: Bool = false) -> Flow? {
            EnergyDistribution.isFlowing(value) ? Flow(line: line, color: color, duration: values.duration(value), isReversed: reversed) : nil
        }
        var result = [
            flow(.solarToGrid, flows.solarToGrid, EnergyColors.gridExport(context)),
            flow(.solarToHome, flows.usedSolar, EnergyColors.solar(context)),
            flow(.solarToBattery, flows.solarToBattery, EnergyColors.batteryIn(context)),
            flow(.gridToHome, flows.usedGrid, EnergyColors.gridImport(context)),
            flow(.gridToHome, values.homeToGrid, EnergyColors.gridExport(context), reversed: true),
            flow(.batteryToHome, flows.usedBattery, EnergyColors.batteryOut(context)),
            flow(.batteryToGrid, flows.gridToBattery, EnergyColors.gridImport(context), reversed: true),
            flow(.batteryToGrid, flows.batteryToGrid, EnergyColors.gridExport(context)),
        ].compactMap { $0 }
        // Meters in other units can't be compared with the rest: always the same speed.
        if let gas = values.gas, gas > 0 { result.append(Flow(line: .topRightToHome, color: EnergyColors.gas(context), duration: 2)) }
        if let water = values.water, water > 0 {
            result.append(Flow(line: values.gas == nil ? .topRightToHome : .waterToHome, color: EnergyColors.water(context), duration: 2))
        }
        return result
    }

    // MARK: Circles

    private func energy(_ value: Double?) -> String { EnergyFormat.energy(value ?? 0, in: values.unit) }

    private func place<Content: View>(_ layout: EnergyDistributionLayout, _ place: EnergyDistributionLayout.Place, label: String?, above: Bool, color: Color,
                                      ring: [(Color, Double)] = [], @ViewBuilder content: () -> Content) -> some View {
        DistributionCircle(label: label, isLabelAbove: above, color: color, ring: ring, scale: layout.scale, content: content)
            .position(layout.centers[place] ?? .zero)
    }

    @ViewBuilder
    private func circles(_ layout: EnergyDistributionLayout) -> some View {
        if let lowCarbon = values.lowCarbon {
            let circle = place(layout, .lowCarbon, label: String(localized: "CO₂-arm"), above: true, color: EnergyColors.nonFossil(context)) {
                Image(systemName: "leaf.fill")
                Text(energy(lowCarbon))
            }
            if let electricityMap {
                Link(destination: electricityMap) { circle }.buttonStyle(.plain).accessibilityHint("Öffnet Electricity Maps")
            } else {
                circle
            }
        }
        if let solar = values.solar {
            place(layout, .solar, label: String(localized: "Solar"), above: true, color: EnergyColors.solar(context)) {
                Image(systemName: "sun.max.fill")
                Text(energy(solar))
            }
        }
        if let gas = values.gas {
            place(layout, .topRight, label: String(localized: "Gas"), above: true, color: EnergyColors.gas(context)) {
                Image(systemName: "flame.fill")
                Text(EnergyFormat.energy(gas, unit: gasUnit))
            }
        }
        if let water = values.water {
            place(layout, values.gas == nil ? .topRight : .water, label: String(localized: "Wasser"), above: values.gas == nil, color: EnergyColors.water(context)) {
                Image(systemName: "drop.fill")
                Text(EnergyFormat.energy(water, unit: waterUnit))
            }
        }
        if let fromGrid = values.fromGrid {
            place(layout, .grid, label: String(localized: "Netz"), above: false, color: EnergyColors.gridImport(context)) {
                Image(systemName: "bolt.horizontal.fill")
                if let toGrid = values.toGrid {
                    Text("← \(energy(toGrid))").foregroundStyle(EnergyColors.gridExport(context))
                        .accessibilityLabel("Eingespeist: \(energy(toGrid))")
                }
                Text((values.toGrid == nil ? "" : "→ ") + energy(fromGrid)).foregroundStyle(EnergyColors.gridImport(context))
                    .accessibilityLabel("Bezogen: \(energy(fromGrid))")
            }
        }
        // Water below leaves no room for the name.
        place(layout, .home, label: values.gas != nil && values.water != nil ? nil : homeName, above: false, color: .accentColor, ring: ring) {
            Image(systemName: "house.fill")
            Text(energy(values.home))
        }
        if let toBattery = values.toBattery {
            place(layout, .battery, label: String(localized: "Batterie"), above: false, color: EnergyColors.batteryOut(context)) {
                HStack(spacing: 2) {
                    Image(systemName: batterySymbol)
                    if let stateOfCharge { Text((stateOfCharge / 100).formatted(.percent.precision(.fractionLength(0)))) }
                }
                Text("↓ \(energy(toBattery))").foregroundStyle(EnergyColors.batteryIn(context))
                    .accessibilityLabel("Geladen: \(energy(toBattery))")
                Text("↑ \(energy(values.fromBattery))").foregroundStyle(EnergyColors.batteryOut(context))
                    .accessibilityLabel("Entladen: \(energy(values.fromBattery))")
            }
        }
    }

    private var ring: [(Color, Double)] {
        values.ring.map { part, share in
            let color = switch part {
            case .solar: EnergyColors.solar(context)
            case .battery: EnergyColors.batteryOut(context)
            case .lowCarbon: EnergyColors.nonFossil(context)
            case .grid: EnergyColors.gridImport(context)
            }
            return (color, share)
        }
    }

    private var batterySymbol: String {
        guard let stateOfCharge else { return "battery.75percent" }
        return switch stateOfCharge {
        case ..<12.5: "battery.0percent"
        case ..<37.5: "battery.25percent"
        case ..<62.5: "battery.50percent"
        case ..<87.5: "battery.75percent"
        default: "battery.100percent"
        }
    }
}

/// A circle with its name above or below; `position` refers to the circle alone.
private struct DistributionCircle<Content: View>: View {
    let label: String?
    let isLabelAbove: Bool
    let color: Color
    /// Shares of the border by colour; empty for a plain one.
    let ring: [(Color, Double)]
    let scale: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        let size = EnergyDistributionLayout.circle * scale
        VStack(spacing: 1) { content }
            .font(.system(size: 11.5 * scale, weight: .medium).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(7 * scale)
            .frame(width: size, height: size)
            .background { border(size) }
            .overlay(alignment: isLabelAbove ? .top : .bottom) {
                if let label {
                    Text(label)
                        .font(.system(size: 12 * scale))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(width: size + 16 * scale, height: EnergyDistributionLayout.label * scale)
                        .offset(y: (isLabelAbove ? -1 : 1) * EnergyDistributionLayout.label * scale)
                }
            }
            .contentShape(Circle())
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func border(_ size: CGFloat) -> some View {
        if ring.isEmpty {
            Circle().strokeBorder(color, lineWidth: 2 * scale)
        } else {
            let width = 4 * scale
            ZStack {
                ForEach(Array(ring.enumerated()), id: \.offset) { index, part in
                    let start = ring.prefix(index).reduce(0) { $0 + $1.1 }
                    Circle().trim(from: start, to: min(1, start + part.1)).stroke(part.0, lineWidth: width)
                }
            }
            .rotationEffect(.degrees(-90))
            .padding(width / 2)
        }
    }
}
