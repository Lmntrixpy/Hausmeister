import HACore
import HADashboard
import SwiftUI

/// `type: timer-list` – the timers of a `timer_list` entity, live via
/// `timer_list/item/subscribe`, with create, pause/resume, +1 min and cancel.
struct TimerListCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var timers: [HATimerListTimer] = []
    @State private var loaded = false
    @State private var showCreate = false

    private enum Feature {
        static let create = 1, pause = 2, cancel = 4, addTime = 8, remove = 16
    }

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let features = state?.attributes["supported_features"]?.intValue ?? 0
        let unavailable = state == nil || state?.isUnavailable == true
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(card["title"]?.stringValue ?? context.name(nil, entityID: entityID)).font(.headline)
                Spacer()
                if !(card["hide_create"]?.boolValue ?? false), features & Feature.create != 0 {
                    Button { showCreate = true } label: {
                        Label("Timer", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .disabled(unavailable)
                }
            }
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                let visible = HATimerListTimer.sorted(timers.filter { $0.isVisible(at: timeline.date) }, at: timeline.date)
                VStack(spacing: 10) {
                    if !loaded && !unavailable {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 50)
                    } else if visible.isEmpty {
                        Label(unavailable ? "Nicht verfügbar" : "Keine aktiven Timer", systemImage: "timer")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    ForEach(visible) { timer in
                        TimerRow(timer: timer, now: timeline.date, features: features) { service, data in
                            context.run(HAServiceCall(domain: "timer_list", service: service, entityID: entityID,
                                                      data: data.merging(["timer_id": .string(timer.id)]) { a, _ in a }), entity: entityID)
                        }
                    }
                }
            }
        }
        .cardSurface(padding: 14)
        .sheet(isPresented: $showCreate) {
            TimerCreateSheet { name, seconds in
                var data: [String: JSONValue] = ["duration": Self.duration(seconds)]
                if !name.isEmpty { data["name"] = .string(name) }
                context.run(HAServiceCall(domain: "timer_list", service: "create_timer", entityID: entityID, data: data), entity: entityID)
            }
        }
        .task(id: "\(entityID)|\(context.client.connectionEpoch)") {
            guard !entityID.isEmpty else { return }
            do {
                for try await update in context.client.subscribeTimers(entityID: entityID) {
                    timers = update
                    loaded = true
                }
            } catch {
                loaded = true
            }
        }
    }

    /// Duration in the selector format the frontend sends (`HaDurationData`).
    nonisolated static func duration(_ seconds: Int) -> JSONValue {
        ["hours": .number(Double(seconds / 3600)), "minutes": .number(Double((seconds % 3600) / 60)), "seconds": .number(Double(seconds % 60))]
    }
}

private struct TimerRow: View {
    let timer: HATimerListTimer
    let now: Date
    let features: Int
    let call: (String, [String: JSONValue]) -> Void

    var body: some View {
        let remaining = timer.remaining(at: now)
        let paused = timer.status == .paused
        let finished = timer.status == .finished
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(timer.name ?? Duration.seconds(timer.createdDuration).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated)))
                        .font(.subheadline.weight(.medium))
                    if finished { Text("Abgelaufen").font(.caption).foregroundStyle(.orange) }
                    else if paused { Text("Pausiert").font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                Text(HATimerListTimer.format(remaining))
                    .font(.system(.title2, design: .rounded).weight(.semibold).monospacedDigit())
                    .foregroundStyle(finished ? .orange : paused ? .secondary : .primary)
                    .contentTransition(.numericText(countsDown: true))
            }
            ProgressView(value: timer.totalDuration > 0 ? remaining / timer.totalDuration : 0)
                .tint(finished ? .orange : paused ? .secondary : .accentColor)
            HStack(spacing: 8) {
                if !finished, features & 8 != 0 {
                    Button("+1 Min.") { call("add_time", ["duration": TimerListCardView.duration(60)]) }
                }
                if !finished, features & 2 != 0 {
                    Button(paused ? "Fortsetzen" : "Pause", systemImage: paused ? "play.fill" : "pause.fill") {
                        call(paused ? "unpause_timer" : "pause_timer", [:])
                    }
                }
                Spacer()
                if finished ? features & 16 != 0 : features & 4 != 0 {
                    Button(finished ? "Entfernen" : "Abbrechen", systemImage: "xmark", role: .destructive) {
                        call(finished ? "remove_timer" : "cancel_timer", [:])
                    }
                }
            }
            .font(.footnote)
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(10)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct TimerCreateSheet: View {
    @Environment(\.dismiss) private var dismiss
    let create: (String, Int) -> Void
    @State private var name = ""
    @State private var hours = 0
    @State private var minutes = 5
    @State private var seconds = 0

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name (optional)", text: $name)
                Section("Dauer") {
                    HStack(spacing: 0) {
                        wheel($hours, range: 0..<24, unit: String(localized: "Std."))
                        wheel($minutes, range: 0..<60, unit: String(localized: "Min."))
                        wheel($seconds, range: 0..<60, unit: String(localized: "Sek."))
                    }
                    .frame(height: 150)
                }
            }
            .navigationTitle("Neuer Timer")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Starten") {
                        create(name.trimmingCharacters(in: .whitespaces), hours * 3600 + minutes * 60 + seconds)
                        dismiss()
                    }
                    .disabled(hours + minutes + seconds == 0)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func wheel(_ value: Binding<Int>, range: Range<Int>, unit: String) -> some View {
        Picker(unit, selection: value) {
            ForEach(range, id: \.self) { Text("\($0) \(unit)").tag($0) }
        }
        #if os(iOS)
        .pickerStyle(.wheel)
        #endif
        .labelsHidden()
        .frame(maxWidth: .infinity)
        .clipped()
    }
}
