import HACore
import SwiftUI

/// Native list of automations, scenes or scripts with a run button; a row opens the
/// read-only details. Nothing here creates or edits them; that stays in Home Assistant.
public struct RunnableListView: View {
    let client: HomeAssistantClient
    let kind: HARunnableKind
    @State private var searchText = ""
    @State private var error: String?
    @State private var filter = HARunnableFilter()
    @State private var categories: [HACategory] = []
    /// Category id per entity.
    @State private var assigned: [String: String] = [:]
    /// What the categories were last asked for; older answers are dropped.
    @State private var categoryKey: CategoryKey?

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
                if filter.isActive {
                    ContentUnavailableView {
                        Label("Nichts passt zum Filter", systemImage: "line.3.horizontal.decrease.circle")
                    } actions: {
                        Button("Filter zurücksetzen") { filter = HARunnableFilter() }
                    }
                } else if searchText.isEmpty {
                    ContentUnavailableView(kind.emptyTitle, systemImage: Self.symbol(kind), description: Text(kind.emptyText))
                } else {
                    ContentUnavailableView.search(text: searchText)
                }
            }
        }
        .searchable(text: $searchText, prompt: kind.searchPrompt)
        .navigationTitle(kind.title)
        .toolbar { ToolbarItem(placement: .primaryAction) { filterMenu(store) } }
        // Categories aren't part of the registry for display; an edit changes the registry too.
        // Not a `.task`: when the sidebar pushes this list on an iPhone, it disappears once right
        // away without appearing again, which would cancel the task for good.
        .onChange(of: CategoryKey(epoch: client.connectionEpoch, registry: client.registry, ids: runnableIDs(store)), initial: true) { _, key in
            categoryKey = key
            Task { await loadCategories(key) }
        }
        .alert("Ausführen fehlgeschlagen", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private struct CategoryKey: Equatable {
        let epoch: Int
        let registry: HARegistry
        let ids: [String]
    }

    private func runnableIDs(_ store: EntityStore) -> [String] { store.entityIDs.filter { $0.hasPrefix(kind.rawValue + ".") } }

    private func loadCategories(_ key: CategoryKey) async {
        guard let loaded = try? await client.categories(scope: kind.rawValue) else { return }
        let assigned = loaded.isEmpty ? [:] : (try? await client.assignedCategories(key.ids, scope: kind.rawValue))
        guard key == categoryKey, let assigned else { return }
        categories = loaded
        self.assigned = assigned
        // A category deleted meanwhile can't be switched off any more.
        filter.categories.formIntersection(loaded.map(\.id) + [""])
    }

    /// Labels and categories to choose from; nothing while neither is in use.
    @ViewBuilder
    private func filterMenu(_ store: EntityStore) -> some View {
        let labels = client.registry.usedLabels(by: runnableIDs(store))
        if !labels.isEmpty || !categories.isEmpty || filter.isActive {
            Menu {
                if !categories.isEmpty {
                    Section("Kategorie") {
                        ForEach(categories) { category in
                            Toggle(category.name, systemImage: category.icon.flatMap(EntityIcon.mdi) ?? "folder", isOn: $filter.categories.contains(category.id))
                        }
                        Toggle("Ohne Kategorie", isOn: $filter.categories.contains(""))
                    }
                }
                if !labels.isEmpty {
                    Section("Labels") {
                        ForEach(labels) { label in
                            Toggle(label.name, systemImage: label.icon.flatMap(EntityIcon.mdi) ?? "tag", isOn: $filter.labels.contains(label.id))
                        }
                        Toggle("Ohne Label", isOn: $filter.labels.contains(EntityListFilter.noLabel))
                    }
                }
                if filter.isActive {
                    Button("Filter zurücksetzen", systemImage: "xmark.circle") { filter = HARunnableFilter() }
                }
            } label: {
                Label("Filter", systemImage: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
            }
            #if os(iOS)
            .menuActionDismissBehavior(.disabled)
            #endif
            .accessibilityValue(filter.isActive ? Text("Aktiv") : Text("Aus"))
        }
    }

    /// Grouped by area like the area cards, "Ohne Bereich" last; a flat list if nothing has an area.
    private func sections(_ store: EntityStore) -> [(title: String, ids: [String])] {
        let registry = client.registry
        let states = kind.entities(in: runnableIDs(store).compactMap(store.state), registry: registry)
            .filter { filter.matches($0.entityID, registry: registry, assigned: assigned) }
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

private extension Binding where Value == Set<String> {
    func contains(_ id: String) -> Binding<Bool> {
        Binding<Bool>(get: { wrappedValue.contains(id) }, set: { if $0 { wrappedValue.insert(id) } else { wrappedValue.remove(id) } })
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
