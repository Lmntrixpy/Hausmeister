import HACore
import HADashboard
import SwiftUI

/// Full-size view of a graph card: the card's entities with a larger chart, selectable
/// range, touch readout and a list of the entities that open their details.
struct GraphDetailSheet: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.dismiss) private var dismiss
    let target: DashboardContext.GraphDetailTarget
    @State private var range: HistoryRange
    @State private var end = Date()

    init(target: DashboardContext.GraphDetailTarget) {
        self.target = target
        _range = State(initialValue: target.range)
    }

    var body: some View {
        let entities = target.entities.map { GraphEntity(entityID: $0.entityID, name: $0.name, color: $0.color) }
        NavigationStack {
            List {
                Section {
                    HistoryRangeControls(range: $range, end: $end)
                    DetailedHistoryChart(entities: entities, range: range, end: end, forceStatistics: target.statistics, chartHeight: 280)
                        .padding(.vertical, 4)
                }
                Section("Entitäten") {
                    ForEach(Array(entities.enumerated()), id: \.element.id) { index, entity in
                        NavigationLink {
                            MoreInfoContent(entityID: entity.entityID)
                        } label: {
                            HStack(spacing: 10) {
                                Circle().fill(GraphPalette.color(index, custom: entity.color, context: context)).frame(width: 10, height: 10)
                                Text(context.name(entity.name, entityID: entity.entityID)).lineLimit(1)
                                Spacer()
                                if let state = context.entities.state(entity.entityID) {
                                    Text(context.client.displayState(state)).foregroundStyle(.secondary).monospacedDigit()
                                }
                            }
                        }
                        .disabled(context.entities.state(entity.entityID) == nil)
                    }
                }
            }
            .navigationTitle(target.title ?? String(localized: "Verlauf"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
        .presentationDetents([.large])
    }
}
