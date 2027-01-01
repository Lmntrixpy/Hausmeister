import HACore
import HADashboard
import HARendering
import SwiftUI

/// A page of chosen entities, independent of the dashboards in Home Assistant.
struct FavoritesScreen: View {
    let session: AppModel.Session
    @State private var context: DashboardContext?
    @State private var editing = false

    private var favorites: FavoriteEntities { .shared }

    var body: some View {
        let ids = favorites[session.serverID]
        Group {
            if ids.isEmpty {
                ContentUnavailableView {
                    Label("Keine Favoriten", systemImage: "star")
                } description: {
                    Text("Wähle Entitäten, die du schnell erreichen willst.")
                } actions: {
                    Button("Favoriten auswählen") { editing = true }.buttonStyle(.borderedProminent)
                }
            } else if let context, let view = FavoritesView.view(entityIDs: ids) {
                LovelaceViewRenderer(context: context, view: view)
                    .background(Color(uiColor: .systemGroupedBackground))
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Favoriten")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !ids.isEmpty {
                ToolbarItem(placement: .primaryAction) { Button("Bearbeiten") { editing = true } }
            }
        }
        .onAppear {
            favorites.load(session.serverID)
            if context == nil { context = DashboardContext(client: session.client, dashboardPath: "") }
        }
        .sheet(isPresented: $editing) { FavoritesEditor(serverID: session.serverID) }
    }
}

private struct FavoritesEditor: View {
    let serverID: UUID
    @State private var catalog = HAWidgetCatalog.empty
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    FavoriteEntityRows(ids: FavoriteEntities.shared[serverID], catalog: catalog) { FavoriteEntities.shared.update(serverID, $0) }
                } footer: {
                    if HAServerStore().homes().count > 1 { Text("Jedes Zuhause hat eigene Favoriten.") }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Favoriten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
            .onAppear { catalog = HAWidgetCatalogStore(serverID: serverID).load() ?? .empty }
        }
    }
}
