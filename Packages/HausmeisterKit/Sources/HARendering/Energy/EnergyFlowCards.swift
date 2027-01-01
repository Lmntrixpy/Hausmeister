import HACore
import HADashboard
import SwiftUI

// MARK: - Sankey model and layout

struct SankeyNode: Identifiable, Equatable {
    let id: String
    let label: String
    let value: Double
    let color: Color
    /// Column (0 = sources).
    let column: Int
    /// Entity for more-info when tapped.
    var entityID: String?
}

struct SankeyLink: Equatable {
    let source: String
    let target: String
    let value: Double
}

struct SankeyGraph: Equatable {
    var nodes: [SankeyNode] = []
    var links: [SankeyLink] = []
    var isEmpty: Bool { !nodes.contains { $0.value > 0 } }

    /// Node rectangles and link ribbons for a size. Columns are spread evenly; node heights
    /// are proportional to their value with one scale for the whole graph.
    struct Layout {
        var frames: [String: CGRect] = [:]
        var ribbons: [(link: SankeyLink, from: CGRect, to: CGRect, color: Color)] = []
    }

    func layout(in size: CGSize, nodeWidth: CGFloat = 12, gap: CGFloat = 10, vertical: Bool = false) -> Layout {
        let visible = nodes.filter { $0.value > 0 }
        let columns = Dictionary(grouping: visible, by: \.column)
        guard let maxColumn = columns.keys.max() else { return Layout() }
        let length = vertical ? size.width : size.height
        let breadth = vertical ? size.height : size.width
        let scale = columns.values.map { column in
            let total = column.reduce(0) { $0 + $1.value }
            return total > 0 ? max(0, length - gap * CGFloat(column.count - 1)) / total : 0
        }.min() ?? 0
        var layout = Layout()
        for (index, column) in columns {
            let position = maxColumn == 0 ? 0 : (breadth - nodeWidth) * CGFloat(index) / CGFloat(maxColumn)
            let used = column.reduce(0) { $0 + CGFloat($1.value) * scale } + gap * CGFloat(column.count - 1)
            var offset = max(0, (length - used) / 2)
            for node in column {
                let extent = max(2, CGFloat(node.value) * scale)
                layout.frames[node.id] = vertical
                    ? CGRect(x: offset, y: position, width: extent, height: nodeWidth)
                    : CGRect(x: position, y: offset, width: nodeWidth, height: extent)
                offset += extent + gap
            }
        }
        var outOffset: [String: CGFloat] = [:], inOffset: [String: CGFloat] = [:]
        for link in links where link.value > 0 {
            guard let from = layout.frames[link.source], let to = layout.frames[link.target],
                  let color = nodes.first(where: { $0.id == link.source })?.color else { continue }
            let thickness = CGFloat(link.value) * scale
            let fromOffset = outOffset[link.source, default: 0], toOffset = inOffset[link.target, default: 0]
            outOffset[link.source] = fromOffset + thickness
            inOffset[link.target] = toOffset + thickness
            let fromRect = vertical
                ? CGRect(x: from.minX + fromOffset, y: from.maxY, width: thickness, height: 0)
                : CGRect(x: from.maxX, y: from.minY + fromOffset, width: 0, height: thickness)
            let toRect = vertical
                ? CGRect(x: to.minX + toOffset, y: to.minY, width: thickness, height: 0)
                : CGRect(x: to.minX, y: to.minY + toOffset, width: 0, height: thickness)
            layout.ribbons.append((link, fromRect, toRect, color))
        }
        return layout
    }
}

/// Draws a Sankey graph natively: nodes as bars, links as tinted ribbons, labels beside.
struct SankeyView: View {
    @Environment(DashboardContext.self) private var context
    let graph: SankeyGraph
    let format: (Double) -> String
    var vertical = false

    var body: some View {
        GeometryReader { proxy in
            // Vertical: room below the last row for its labels.
            let layout = graph.layout(in: CGSize(width: proxy.size.width, height: proxy.size.height - (vertical ? 36 : 0)), vertical: vertical)
            ZStack(alignment: .topLeading) {
                Canvas { canvas, _ in
                    for ribbon in layout.ribbons {
                        var path = Path()
                        if vertical {
                            let midY = (ribbon.from.minY + ribbon.to.minY) / 2
                            path.move(to: CGPoint(x: ribbon.from.minX, y: ribbon.from.minY))
                            path.addCurve(to: CGPoint(x: ribbon.to.minX, y: ribbon.to.minY), control1: CGPoint(x: ribbon.from.minX, y: midY), control2: CGPoint(x: ribbon.to.minX, y: midY))
                            path.addLine(to: CGPoint(x: ribbon.to.maxX, y: ribbon.to.minY))
                            path.addCurve(to: CGPoint(x: ribbon.from.maxX, y: ribbon.from.minY), control1: CGPoint(x: ribbon.to.maxX, y: midY), control2: CGPoint(x: ribbon.from.maxX, y: midY))
                        } else {
                            let midX = (ribbon.from.minX + ribbon.to.minX) / 2
                            path.move(to: CGPoint(x: ribbon.from.minX, y: ribbon.from.minY))
                            path.addCurve(to: CGPoint(x: ribbon.to.minX, y: ribbon.to.minY), control1: CGPoint(x: midX, y: ribbon.from.minY), control2: CGPoint(x: midX, y: ribbon.to.minY))
                            path.addLine(to: CGPoint(x: ribbon.to.minX, y: ribbon.to.maxY))
                            path.addCurve(to: CGPoint(x: ribbon.from.minX, y: ribbon.from.maxY), control1: CGPoint(x: midX, y: ribbon.to.maxY), control2: CGPoint(x: midX, y: ribbon.from.maxY))
                        }
                        path.closeSubpath()
                        canvas.fill(path, with: .color(ribbon.color.opacity(0.28)))
                    }
                    for node in graph.nodes {
                        if let frame = layout.frames[node.id] {
                            canvas.fill(Path(roundedRect: frame, cornerRadius: 3), with: .color(node.color))
                        }
                    }
                }
                let centers = labelCenters(layout, bounds: proxy.size)
                let maxColumn = graph.nodes.map(\.column).max() ?? 0
                ForEach(graph.nodes.filter { centers[$0.id] != nil }) { node in
                    let frame = layout.frames[node.id]!
                    let trailing = !vertical && node.column == maxColumn && maxColumn > 0
                    let width = labelWidth(frame)
                    VStack(alignment: vertical ? .center : trailing ? .trailing : .leading, spacing: 0) {
                        Text(node.label).font(.caption.weight(.medium)).lineLimit(vertical ? 2 : 1)
                            .multilineTextAlignment(vertical ? .center : .leading)
                            .minimumScaleFactor(0.8)
                        Text(format(node.value)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(width: width - 8, alignment: vertical ? .center : trailing ? .trailing : .leading)
                    .padding(.horizontal, 4)
                    .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
                    .position(labelPosition(frame, center: centers[node.id]!, trailing: trailing, width: width, bounds: proxy.size))
                    .onTapGesture {
                        if let entity = node.entityID { context.perform(CardAction(kind: .moreInfo(entity: nil)), entity: entity) }
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(graph.nodes.filter { $0.value > 0 }.map { "\($0.label) \(format($0.value))" }.joined(separator: ", "))
    }

    private func labelWidth(_ frame: CGRect) -> CGFloat { vertical ? min(max(frame.width, 76), 150) : 88 }

    /// Position of every label along its column, without overlaps.
    private func labelCenters(_ layout: SankeyGraph.Layout, bounds: CGSize) -> [String: CGFloat] {
        var result: [String: CGFloat] = [:]
        for column in Dictionary(grouping: graph.nodes.filter { layout.frames[$0.id] != nil }, by: \.column).values {
            let labels = column.map { node in
                let frame = layout.frames[node.id]!
                return SankeyLabel(id: node.id, center: vertical ? frame.midX : frame.midY, size: vertical ? labelWidth(frame) : 30, value: node.value)
            }
            result.merge(SankeyLabel.spread(labels, length: vertical ? bounds.width : bounds.height)) { a, _ in a }
        }
        return result
    }

    private func labelPosition(_ frame: CGRect, center: CGFloat, trailing: Bool, width: CGFloat, bounds: CGSize) -> CGPoint {
        if vertical { return CGPoint(x: center, y: frame.maxY + 18) }
        let x = trailing ? frame.minX - width / 2 - 2 : frame.maxX + width / 2 + 2
        return CGPoint(x: min(max(x, width / 2), bounds.width - width / 2), y: center)
    }
}

/// A label on the line of its column.
struct SankeyLabel {
    let id: String
    let center: CGFloat
    let size: CGFloat
    let value: Double

    /// Moves labels apart and into `length`, in the order of their nodes. If there is no room
    /// for all, the ones with the smallest values are left out.
    static func spread(_ labels: [SankeyLabel], length: CGFloat) -> [String: CGFloat] {
        var shown = labels
        while shown.count > 1, shown.reduce(0, { $0 + $1.size }) > length, let smallest = shown.indices.min(by: { shown[$0].value < shown[$1].value }) {
            shown.remove(at: smallest)
        }
        shown.sort { $0.center < $1.center }
        // Distance of every label from the first one if they touch. Without it, the positions only
        // have to ascend: neighbours out of order share their mean, which moves both the least.
        var offsets: [CGFloat] = []
        for (index, label) in shown.enumerated() {
            offsets.append(index == 0 ? 0 : offsets[index - 1] + (shown[index - 1].size + label.size) / 2)
        }
        var groups: [(mean: CGFloat, count: Int)] = []
        for (label, offset) in zip(shown, offsets) {
            groups.append((label.center - offset, 1))
            while groups.count > 1, groups[groups.count - 2].mean > groups[groups.count - 1].mean {
                let last = groups.removeLast(), previous = groups.removeLast()
                let count = last.count + previous.count
                groups.append(((last.mean * CGFloat(last.count) + previous.mean * CGFloat(previous.count)) / CGFloat(count), count))
            }
        }
        let lowest = (shown.first?.size ?? 0) / 2
        let highest = max(lowest, length - (offsets.last ?? 0) - (shown.last?.size ?? 0) / 2)
        let centers = zip(groups.flatMap { Array(repeating: $0.mean, count: $0.count) }, offsets).map { min(max($0, lowest), highest) + $1 }
        return Dictionary(zip(shown.map(\.id), centers)) { a, _ in a }
    }
}

// MARK: - Graph builders

/// Floors and areas between the home and its devices (`groupSankeyDevicesByFloorAndArea`).
struct SankeyGrouping {
    struct Group: Equatable {
        let id: String
        let name: String
        var value: Double
        /// The floor of an area; nil is the home.
        let parent: String?
        /// Column after the home: 0 or 1.
        let level: Int
    }

    private(set) var groups: [Group] = []
    /// The group a device hangs on; devices without one hang on the home.
    private(set) var parents: [String: String] = [:]
    /// Device ids next to the other devices of their group, so ribbons don't cross.
    private(set) var order: [String] = []
    /// Number of columns the groups take.
    var levels: Int { (groups.map(\.level).max() ?? -1) + 1 }

    init(_ devices: [(id: String, entityID: String, value: Double)], registry: HARegistry, byFloor: Bool, byArea: Bool) {
        let areas = Dictionary(devices.compactMap { device in registry.areaID(of: device.entityID).map { (device.id, $0) } }) { a, _ in a }
        func floor(_ device: String) -> String? {
            guard byFloor, let id = areas[device].flatMap({ registry.areaDetails[$0]?.floorID }) else { return nil }
            return registry.floors.contains { $0.id == id } ? id : nil
        }
        // Top floor first; without a floor last.
        let floors: [HARegistry.Floor?] = registry.floors.filter { item in devices.contains { floor($0.id) == item.id } }
            .sorted { ($0.level ?? .min) > ($1.level ?? .min) } + [nil]
        let areaLevel = floors.count > 1 ? 1 : 0
        for item in floors {
            let onFloor = devices.filter { floor($0.id) == item?.id }
            let floorID = item.map { "floor:\($0.id)" }
            if let item, let floorID {
                groups.append(Group(id: floorID, name: item.name, value: onFloor.reduce(0) { $0 + $1.value }, parent: nil, level: 0))
            }
            var totals: [String: Double] = [:]
            if byArea { for device in onFloor { if let area = areas[device.id] { totals[area, default: 0] += device.value } } }
            for (area, value) in totals.sorted(by: { ($0.value, $1.key) > ($1.value, $0.key) }) {
                groups.append(Group(id: "area:\(area)", name: registry.areas[area] ?? area, value: value, parent: floorID, level: areaLevel))
                for device in onFloor where areas[device.id] == area {
                    parents[device.id] = "area:\(area)"
                    order.append(device.id)
                }
            }
            for device in onFloor where parents[device.id] == nil {
                parents[device.id] = floorID
                order.append(device.id)
            }
        }
    }
}

@MainActor
enum EnergySankeyBuilder {
    /// Sources → home → (areas) → devices, like `hui-energy-sankey-card` / `hui-power-sankey-card`.
    static func electricity(_ flows: EnergyFlowGraph, devices: [(EnergyPreferences.Device, Double)], card: CardConfig, context: DashboardContext) -> SankeyGraph {
        var graph = SankeyGraph()
        graph.nodes.append(SankeyNode(id: EnergyFlowGraph.home, label: context.client.config?.locationName ?? String(localized: "Zuhause"),
                                      value: flows.homeValue, color: .accentColor, column: 1))
        for node in flows.nodes where node.value > 0 {
            graph.nodes.append(SankeyNode(id: node.id, label: label(node, context: context), value: node.value, color: color(node, context: context),
                                          column: node.kind.isSource ? 0 : 1, entityID: node.entityID))
        }
        graph.links = flows.links.map { SankeyLink(source: $0.source, target: $0.target, value: $0.value) }
        addDevices(&graph, root: EnergyFlowGraph.home, rootValue: flows.homeValue, devices: devices, card: card, context: context, color: .accentColor)
        return graph
    }

    private static func label(_ node: EnergyFlowGraph.Node, context: DashboardContext) -> String {
        guard let source = node.source else {
            return switch node.kind {
            case .battery, .batteryIn: String(localized: "Batterie")
            case .grid: String(localized: "Netz")
            case .gridReturn: String(localized: "Einspeisung")
            case .solar: String(localized: "Solar")
            }
        }
        let direction: EnergySourceName.Direction? = switch node.kind {
        case .battery: .discharged
        case .batteryIn: .charged
        case .grid: .imported
        case .gridReturn: .exported
        case .solar: nil
        }
        return EnergySourceName.label(source, direction, index: node.index, context: context)
    }

    private static func color(_ node: EnergyFlowGraph.Node, context: DashboardContext) -> Color {
        let base = switch node.kind {
        case .battery: EnergyColors.batteryOut(context)
        case .batteryIn: EnergyColors.batteryIn(context)
        case .grid: EnergyColors.gridImport(context)
        case .gridReturn: EnergyColors.gridExport(context)
        case .solar: EnergyColors.solar(context)
        }
        return EnergyColors.shade(base, node.index)
    }

    /// Meter → devices for gas / water (`gas-sankey`, `water-sankey`, flow variants).
    static func meter(total: Double, name: String, color: Color, devices: [(EnergyPreferences.Device, Double)], card: CardConfig, context: DashboardContext) -> SankeyGraph {
        var graph = SankeyGraph()
        graph.nodes.append(SankeyNode(id: "meter", label: name, value: total, color: color, column: 0))
        addDevices(&graph, root: "meter", rootValue: total, devices: devices, card: card, context: context, color: color, baseColumn: 1)
        return graph
    }

    /// Devices (and their children via `included_in_stat`), grouped by floor and area, with
    /// untracked consumption; small devices below 0.1 % and beyond `max_devices` merge into
    /// "Weitere".
    static func addDevices(_ graph: inout SankeyGraph, root: String, rootValue: Double, devices: [(EnergyPreferences.Device, Double)],
                           card: CardConfig, context: DashboardContext, color: Color, baseColumn: Int = 2) {
        let threshold = rootValue * 0.001
        let maxDevices = card["max_devices"]?.intValue ?? 20
        let ids = Set(devices.map(\.0.statConsumption) + devices.compactMap(\.0.statRate))
        let topLevel = devices.filter { device, value in
            value > threshold && (device.includedInStat.map { !ids.contains($0) } ?? true)
        }.sorted { $0.1 > $1.1 }
        let shown = Array(topLevel.prefix(maxDevices))
        let other = topLevel.dropFirst(maxDevices).reduce(0) { $0 + $1.1 }
        let grouping = SankeyGrouping(shown.map { ($0.0.id, $0.0.statRate ?? $0.0.statConsumption, $0.1) }, registry: context.client.registry,
                                      byFloor: card["group_by_floor"]?.boolValue ?? true, byArea: card["group_by_area"]?.boolValue ?? true)
        for group in grouping.groups {
            graph.nodes.append(SankeyNode(id: group.id, label: group.name, value: group.value, color: color.opacity(0.75), column: baseColumn + group.level))
            graph.links.append(SankeyLink(source: group.parent ?? root, target: group.id, value: group.value))
        }
        let column = baseColumn + grouping.levels
        let position = Dictionary(grouping.order.enumerated().map { ($0.element, $0.offset) }) { a, _ in a }
        for (index, (device, value)) in shown.enumerated().sorted(by: { position[$0.element.0.id] ?? 0 < position[$1.element.0.id] ?? 0 }) {
            graph.nodes.append(SankeyNode(id: device.id, label: device.label(context), value: value,
                                          color: GraphPalette.color(index + 1, custom: nil, context: context), column: column, entityID: device.statRate ?? device.statConsumption))
            graph.links.append(SankeyLink(source: grouping.parents[device.id] ?? root, target: device.id, value: value))
        }
        // Children of shown devices.
        let shownIDs = Set(shown.map { $0.0.id })
        for (device, value) in devices where value > threshold {
            guard let parent = device.includedInStat, let parentDevice = devices.first(where: { $0.0.statConsumption == parent || $0.0.statRate == parent })?.0,
                  shownIDs.contains(parentDevice.id) else { continue }
            graph.nodes.append(SankeyNode(id: device.id, label: device.label(context), value: value, color: color.opacity(0.6), column: column + 1, entityID: device.statRate ?? device.statConsumption))
            graph.links.append(SankeyLink(source: parentDevice.id, target: device.id, value: value))
        }
        if other > 0 {
            graph.nodes.append(SankeyNode(id: "other", label: String(localized: "Weitere"), value: other, color: .secondary, column: column))
            graph.links.append(SankeyLink(source: root, target: "other", value: other))
        }
        let untracked = rootValue - shown.reduce(0) { $0 + $1.1 } - other
        if untracked > max(threshold, 0.000_1) {
            graph.nodes.append(SankeyNode(id: "untracked", label: String(localized: "Nicht erfasst"), value: untracked, color: Color.secondary.opacity(0.5), column: column))
            graph.links.append(SankeyLink(source: root, target: "untracked", value: untracked))
        }
    }
}

// MARK: - Sankey cards

/// `type: energy-sankey` – energy of the period from sources through the home to devices.
struct EnergySankeyCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        EnergyCardShell(card: card) { collection, data in
            let flows = EnergyFlowGraph(prefs: data.prefs, stats: data.stats, combine: collection.combines(card, default: true))
            let graph = EnergySankeyBuilder.electricity(
                flows, devices: data.prefs.devices.map { ($0, max(0, data.total($0.statConsumption) ?? 0)) }, card: card, context: context)
            SankeyContent(graph: graph, card: card) { EnergyFormat.energy($0) }
        }
    }
}

/// `type: power-sankey` – the current power flow from the live sensor states.
struct PowerSankeyCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        EnergyCardShell(card: card) { collection, data in
            let power = EnergyLivePower(prefs: data.prefs, watts: context.watts)
            let flows = EnergyFlowGraph(prefs: data.prefs, power: power, combine: collection.combines(card, default: true), watts: context.watts)
            let graph = EnergySankeyBuilder.electricity(
                flows, devices: data.prefs.devices.compactMap { device in device.statRate.map { (device, max(0, context.watts($0))) } }, card: card, context: context)
            SankeyContent(graph: graph, card: card) { EnergyFormat.power($0) }
        }
    }
}

/// `type: gas-sankey` / `water-sankey` (period totals) and `gas-flow-sankey` /
/// `water-flow-sankey` (live flow rates).
struct MeterSankeyCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    let type: EnergyPreferences.SourceType
    let live: Bool

    var body: some View {
        EnergyCardShell(card: card) { _, data in
            let sources = data.prefs.sources(type)
            let devices = type == .gas ? data.prefs.gasDevices : data.prefs.waterDevices
            let color = type == .gas ? EnergyColors.gas(context) : EnergyColors.water(context)
            let unit = live ? "L/min" : (type == .gas ? data.gasUnit : data.waterUnit)
            let value: (String?) -> Double = { id in
                guard let id else { return 0 }
                if live {
                    let state = context.entities.state(id)
                    return EnergyFormat.litersPerMinute(Double(state?.state ?? "") ?? 0, unit: state?.attributes["unit_of_measurement"]?.stringValue)
                }
                return data.total(id) ?? 0
            }
            let total = sources.reduce(0) { $0 + max(0, value(live ? $1.statRate : $1.statEnergyFrom)) }
            let graph = EnergySankeyBuilder.meter(
                total: total, name: type == .gas ? String(localized: "Gas") : String(localized: "Wasser"), color: color,
                devices: devices.compactMap { device in
                    let id = live ? device.statRate : device.statConsumption
                    return id.map { (device, max(0, value($0))) }
                },
                card: card, context: context)
            if sources.isEmpty {
                EnergyMessage(text: type == .gas ? String(localized: "Kein Gaszähler eingerichtet.") : String(localized: "Kein Wasserzähler eingerichtet."), symbol: type == .gas ? "flame" : "drop")
            } else {
                SankeyContent(graph: graph, card: card) { "\($0.formatted(.number.precision(.fractionLength(0...2)))) \(unit)" }
            }
        }
    }
}

private struct SankeyContent: View {
    @Environment(\.dashboardLayout) private var layout
    let graph: SankeyGraph
    let card: CardConfig
    let format: (Double) -> String

    var body: some View {
        let vertical = card["layout"]?.stringValue == "vertical" || (card["layout"]?.stringValue != "horizontal" && layout.width < 500)
        if graph.isEmpty {
            EnergyMessage(text: String(localized: "Keine Daten im Zeitraum"), symbol: "chart.bar.xaxis")
        } else {
            SankeyView(graph: graph, format: format, vertical: vertical)
                .padding(.horizontal, vertical ? 0 : 50)
                .padding(.bottom, vertical ? 34 : 0)
                .frame(minHeight: vertical ? 320 : 220, maxHeight: .infinity)
        }
    }
}

extension DashboardContext {
    /// Reading of a power sensor in W; 0 while it has none.
    func watts(_ entityID: String) -> Double {
        guard let state = entities.state(entityID), let value = Double(state.state) else { return 0 }
        return EnergyFormat.watts(value, unit: state.attributes["unit_of_measurement"]?.stringValue)
    }
}
