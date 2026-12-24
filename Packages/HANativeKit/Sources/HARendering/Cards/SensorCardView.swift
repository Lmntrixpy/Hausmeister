import HACore
import HADashboard
import SwiftUI

/// `type: sensor` (value + optional line graph) and `type: entity` (value only).
struct SensorCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    var showsGraph = true

    @State private var buckets: [Double?] = []

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let name = context.name(card["name"], entityID: entityID)
        let attribute = card["attribute"]?.stringValue
        let valueText: String = {
            guard let state else { return "—" }
            if let attribute { return state.attributes[attribute]?.stringCoerced ?? "—" }
            return context.client.displayState(state)
        }()
        let color = card["color"]?.stringValue.flatMap(HAColor.named) ?? .accentColor
        let hours = card["hours_to_show"]?.doubleValue ?? 24
        let detail = card["detail"]?.intValue ?? 1
        let graph = showsGraph && card["graph"]?.stringValue == "line"
        let tap = CardAction.parse(card["tap_action"], fallback: CardAction(kind: .moreInfo(entity: nil)))

        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.subheadline.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                    Text(valueText)
                        .font((graph ? Font.title3 : .title2).weight(.semibold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .contentTransition(.numericText())
                }
                Spacer(minLength: 0)
                Image(systemName: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID))
                    .foregroundStyle(.secondary)
            }
            if graph {
                SparkLine(values: buckets, color: color, limitMin: card["limits"]?["min"]?.doubleValue, limitMax: card["limits"]?["max"]?.doubleValue)
                    .frame(maxWidth: .infinity, minHeight: 30, maxHeight: .infinity)
                    .layoutPriority(1)
                    .padding(.horizontal, -12)
                    .padding(.bottom, -12)
            } else {
                Spacer(minLength: 0)
            }
        }
        .cardSurface(padding: 12)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { context.perform(tap, entity: entityID) }
        .onChange(of: state) { context.stateDidChange(entityID) }
        .task(id: graph ? "\(entityID)|\(hours)|\(detail)|\(context.client.connectionEpoch)" : nil) {
            guard graph else { return }
            while !Task.isCancelled {
                await loadHistory(entityID: entityID, hours: hours, detail: detail)
                try? await Task.sleep(for: .seconds(300))
            }
        }
        .onChange(of: state?.state) { _, newValue in
            // The newest bucket follows the live value between history reloads.
            if graph, let value = newValue.flatMap(Double.init), !buckets.isEmpty { buckets[buckets.count - 1] = value }
        }
    }

    private func loadHistory(entityID: String, hours: Double, detail: Int) async {
        let end = Date()
        let start = end.addingTimeInterval(-hours * 3600)
        guard let history = try? await context.client.history(entityIDs: [entityID], start: start, end: end) else { return }
        buckets = SensorGraphModel.buckets(history[entityID] ?? [], start: start, end: end, hoursToShow: hours, detail: detail)
    }
}

/// Filled line graph of bucketed values.
struct SparkLine: View {
    let values: [Double?]
    let color: Color
    var limitMin: Double?
    var limitMax: Double?

    var body: some View {
        let numbers = values.compactMap { $0 }
        if numbers.count < 2 {
            Color.clear
        } else {
            let range = SensorGraphModel.yRange(numbers, limitMin: limitMin, limitMax: limitMax)
            GeometryReader { proxy in
                let points = coordinates(in: proxy.size, range: range)
                ZStack {
                    Path { path in
                        guard let first = points.first, let last = points.last else { return }
                        path.move(to: CGPoint(x: first.x, y: proxy.size.height))
                        points.forEach { path.addLine(to: $0) }
                        path.addLine(to: CGPoint(x: last.x, y: proxy.size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [color.opacity(0.35), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    Path { path in
                        guard let first = points.first else { return }
                        path.move(to: first)
                        points.dropFirst().forEach { path.addLine(to: $0) }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                }
            }
            .accessibilityHidden(true)
        }
    }

    private func coordinates(in size: CGSize, range: ClosedRange<Double>) -> [CGPoint] {
        let count = max(values.count - 1, 1)
        return values.enumerated().compactMap { index, value in
            guard let value else { return nil }
            let x = size.width * Double(index) / Double(count)
            let y = size.height * (1 - (value - range.lowerBound) / (range.upperBound - range.lowerBound)) * 0.9 + size.height * 0.05
            return CGPoint(x: x, y: y)
        }
    }
}
