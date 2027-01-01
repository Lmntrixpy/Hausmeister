import HACore
import SwiftUI

/// Start screen: favourites chosen on the iPhone, then ways to everything else.
struct HomeView: View {
    @Environment(WatchModel.self) private var model
    @Binding var path: [WatchRoute]

    var body: some View {
        List {
            if model.status == .offline {
                Label("Home Assistant nicht erreichbar", systemImage: "wifi.exclamationmark")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .listRowBackground(Color.clear)
            }
            Section {
                if model.favorites.isEmpty {
                    Text("Wähle Favoriten auf dem iPhone unter Einstellungen → Apple Watch.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(model.favorites, id: \.self) { id in
                        EntityRow(entityID: id, path: $path)
                    }
                }
            } header: {
                Text("Favoriten")
            }
            Section {
                NavigationLink(value: WatchRoute.assist) {
                    Label("Assist", systemImage: "bubble.left.and.text.bubble.right")
                }
                if !model.runnables.isEmpty {
                    NavigationLink(value: WatchRoute.list(title: String(localized: "Szenen & Skripte"), ids: model.runnables.map(\.id))) {
                        Label("Szenen & Skripte", systemImage: "play.circle")
                    }
                }
                NavigationLink(value: WatchRoute.areas) {
                    Label("Bereiche", systemImage: "square.split.2x2")
                }
                NavigationLink(value: WatchRoute.search) {
                    Label("Alle Entitäten", systemImage: "magnifyingglass")
                }
            }
            if model.homes.count > 1, let server = model.server {
                Section {
                    Picker(selection: Binding(get: { server.id }, set: { model.open(home: $0) })) {
                        ForEach(model.homes) { Text($0.name).tag($0.id) }
                    } label: {
                        Label("Zuhause", systemImage: "house")
                    }
                    .pickerStyle(.navigationLink)
                }
            }
        }
        .navigationTitle("Hausmeister")
        .liveStates(model.favorites)
    }
}

/// A list of entities with live states (scenes and scripts, one area).
struct EntityListView: View {
    @Environment(WatchModel.self) private var model
    let title: String
    let ids: [String]
    @Binding var path: [WatchRoute]

    var body: some View {
        List {
            ForEach(ids, id: \.self) { id in
                EntityRow(entityID: id, path: $path)
            }
        }
        .navigationTitle(title)
        .liveStates(ids)
    }
}

struct AreasView: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        List {
            ForEach(model.areas, id: \.name) { area in
                let title = area.name ?? String(localized: "Ohne Bereich")
                NavigationLink(value: WatchRoute.list(title: title, ids: area.entities.map(\.id))) {
                    HStack {
                        Text(title)
                        Spacer()
                        Text("\(area.entities.count)")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .overlay {
            if model.catalog.entities.isEmpty {
                Text("Öffne Hausmeister auf dem iPhone, um die Entitäten zu übertragen.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding()
            }
        }
        .navigationTitle("Bereiche")
    }
}

/// Search over the catalogue (dictation or Scribble); states load for the shown matches.
struct SearchView: View {
    @Environment(WatchModel.self) private var model
    @Binding var path: [WatchRoute]
    @State private var query = ""

    private var matches: [String] {
        let all = model.catalog.entities(domains: nil)
        guard !query.isEmpty else { return Array(all.prefix(40).map(\.id)) }
        return all.filter {
            $0.name.localizedStandardContains(query) || $0.id.localizedStandardContains(query)
                || ($0.area?.localizedStandardContains(query) ?? false)
        }.prefix(40).map(\.id)
    }

    var body: some View {
        let ids = matches
        List {
            ForEach(ids, id: \.self) { id in
                EntityRow(entityID: id, path: $path)
            }
        }
        .searchable(text: $query, prompt: Text("Suchen"))
        .navigationTitle("Alle Entitäten")
        .liveStates(ids)
    }
}

/// Row: tap switches or runs (or opens the details for sensors and the like); a swipe
/// opens the details of anything.
struct EntityRow: View {
    @Environment(WatchModel.self) private var model
    let entityID: String
    @Binding var path: [WatchRoute]

    var body: some View {
        let entity = model.entity(entityID)
        Button {
            if let call = model.primaryAction(entityID) {
                Task { await model.perform(call, for: entityID) }
            } else {
                path.append(.entity(entityID))
            }
        } label: {
            HStack(spacing: 10) {
                EntityIconView(entity: entity)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entity.name)
                        .lineLimit(2)
                    Text(entity.stateText)
                        .font(.footnote)
                        .foregroundStyle(entity.isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if entity.isBusy {
                    ProgressView().frame(width: 20)
                }
            }
        }
        .disabled(entity.isBusy)
        .swipeActions(edge: .trailing) {
            Button {
                path.append(.entity(entityID))
            } label: {
                Label("Details", systemImage: "info.circle")
            }
        }
        .accessibilityHint(model.primaryAction(entityID) == nil ? Text("Öffnet die Details") : Text("Wischen für Details"))
    }
}

struct EntityIconView: View {
    let entity: WatchEntity
    var size: CGFloat = 26

    var body: some View {
        Image(systemName: entity.symbol)
            .font(.system(size: size * 0.55))
            .frame(width: size, height: size)
            .foregroundStyle(entity.isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .background(Circle().fill(entity.isActive ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.gray.opacity(0.2))))
    }
}

extension View {
    /// Fetches the states of `ids` now and every `interval` seconds while the app is active.
    func liveStates(_ ids: [String], interval: Duration = .seconds(10)) -> some View {
        modifier(LiveStatesModifier(ids: ids, interval: interval))
    }
}

private struct LiveStatesModifier: ViewModifier {
    @Environment(WatchModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    let ids: [String]
    let interval: Duration

    func body(content: Content) -> some View {
        content.task(id: TaskKey(ids: ids, active: scenePhase == .active)) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await model.refresh(ids)
                try? await Task.sleep(for: interval)
            }
        }
    }

    private struct TaskKey: Equatable {
        let ids: [String]
        let active: Bool
    }
}
