import HACore
import SwiftUI

/// Native list of automations, scenes or scripts with a run button; a row opens the
/// read-only details. Nothing here creates or edits them; that stays in Home Assistant.
public struct RunnableListView: View {
    let client: HomeAssistantClient
    let kind: HARunnableKind
    @State private var searchText = ""
    @State private var error: String?

    public init(client: HomeAssistantClient, kind: HARunnableKind) {
        self.client = client
        self.kind = kind
    }

    public var body: some View {
        let store = client.entities
        let sections = sections(store)
        List {
            ForEach(sections, id: \.title) { section in
                Section(section.title) {
                    ForEach(section.ids, id: \.self) { id in
                        NavigationLink {
                            RunnableDetailView(client: client, kind: kind, entityID: id)
                        } label: {
                            RunnableRow(client: client, kind: kind, entry: store.entry(id)) { error = $0 }
                        }
                    }
                }
            }
        }
        .overlay {
            if !store.hasSnapshot {
                ProgressView()
            } else if sections.isEmpty {
                if searchText.isEmpty {
                    ContentUnavailableView(kind.emptyTitle, systemImage: Self.symbol(kind), description: Text(kind.emptyText))
                } else {
                    ContentUnavailableView.search(text: searchText)
                }
            }
        }
        .searchable(text: $searchText, prompt: kind.searchPrompt)
        .navigationTitle(kind.title)
        .alert("Ausführen fehlgeschlagen", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    /// Grouped by area like the area cards, "Ohne Bereich" last; a flat list if nothing has an area.
    private func sections(_ store: EntityStore) -> [(title: String, ids: [String])] {
        let states = kind.entities(in: store.entityIDs.filter { $0.hasPrefix(kind.rawValue + ".") }.compactMap(store.state),
                                   registry: client.registry)
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        let matching = query.isEmpty ? states : states.filter {
            $0.friendlyName.lowercased().contains(query) || $0.entityID.lowercased().contains(query)
        }
        let grouped = Dictionary(grouping: matching) { client.registry.areaName(of: $0.entityID) }
        if grouped.keys.allSatisfy({ $0 == nil }) {
            return matching.isEmpty ? [] : [(title: "", ids: matching.map(\.entityID))]
        }
        let named = grouped.compactMap { area, items in area.map { (title: $0, ids: items.map(\.entityID)) } }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let rest = grouped[nil].map { [(title: String(localized: "Ohne Bereich"), ids: $0.map(\.entityID))] } ?? []
        return named + rest
    }

    public static func symbol(_ kind: HARunnableKind) -> String {
        switch kind {
        case .automation: "gearshape.2"
        case .scene: "theatermasks"
        case .script: "scroll"
        }
    }
}

private struct RunnableRow: View {
    let client: HomeAssistantClient
    let kind: HARunnableKind
    let entry: EntityStore.Entry
    let onError: (String) -> Void
    @State private var busy = false
    @State private var succeeded = 0
    @State private var showsInput = false

    var body: some View {
        // Reads only this entry, so a `state_changed` re-renders just this row.
        let state = entry.state
        let needsInput = kind == .script && client.needsInput(entry.id)
        let running = kind == .script ? state?.runningCount ?? 0 : 0
        let canRun = state.map { !$0.isUnavailable && (kind != .script || $0.scriptCanRun) } ?? false
        HStack(spacing: 12) {
            Image(systemName: EntityIcon.symbol(icon: state?.icon, state: state, entityID: entry.id))
                .font(.title3)
                .foregroundStyle(running > 0 || kind == .automation && state?.state == "on" ? Color.accentColor : .secondary)
                .frame(width: 30)
                .symbolEffect(.pulse, isActive: running > 0)
            VStack(alignment: .leading, spacing: 2) {
                Text(state?.friendlyName ?? entry.id).lineLimit(2)
                subtitle(state, running: running, needsInput: needsInput)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if running > 0, let stop = kind.stopCall(entry.id) {
                Button { perform(stop) } label: {
                    Image(systemName: "stop.fill")
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .tint(.red)
                .accessibilityLabel(running > 1 ? "Alle stoppen" : "Stoppen")
            }
            Button { if needsInput { showsInput = true } else { perform(kind.runCall(entry.id)) } } label: {
                if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "play.fill")
                }
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.circle)
            .disabled(busy || !canRun)
            .accessibilityLabel(kind.runTitle)
        }
        .padding(.vertical, 2)
        .sensoryFeedback(.success, trigger: succeeded)
        .animation(.snappy, value: running)
        .sheet(isPresented: $showsInput) { ScriptInputSheet(client: client, entityID: entry.id) }
    }

    @ViewBuilder
    private func subtitle(_ state: HAEntityState?, running: Int, needsInput: Bool) -> some View {
        if state?.isUnavailable == true {
            Text("Nicht verfügbar")
        } else if needsInput {
            Text("Fragt nach Eingaben")
        } else if running > 1 {
            Text("Läuft \(running)×")
        } else if running == 1 {
            Text("Läuft")
        } else {
            HStack(spacing: 4) {
                if kind == .automation, state?.state == "off" {
                    Text("Deaktiviert ·")
                }
                if let date = state?.lastRun {
                    Text("Zuletzt \(date.formatted(.relative(presentation: .named)))")
                } else {
                    Text("Noch nie ausgeführt")
                }
            }
        }
    }

    private func perform(_ call: HAServiceCall) {
        busy = true
        Task {
            defer { busy = false }
            do {
                try await client.callService(call)
                succeeded += 1
            } catch {
                onError(error.localizedDescription)
            }
        }
    }
}
