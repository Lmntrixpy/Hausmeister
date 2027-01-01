import AppIntents
import HACore
import HADashboard
import SwiftUI
import WidgetKit

/// Keeps the widget catalogue (entities, dashboards, state texts) in the App Group current
/// and asks WidgetKit to refresh widgets and controls when something relevant changed.
@MainActor
enum WidgetSync {
    static func update(_ session: AppModel.Session) {
        let client = session.client
        guard client.entities.hasSnapshot else { return }
        let states = client.entities.entityIDs.compactMap(client.entities.state)
        // Sidebar order, hidden dashboards last (widgets and quick actions can still use them).
        let sidebar = session.dashboards.sidebar
        let dashboards = (sidebar.visible + sidebar.hidden).map {
            HAWidgetCatalog.Dashboard(id: $0.urlPath, title: $0.title, icon: $0.icon)
        }
        let registry = client.registry
        let translations = client.translations
        let serverID = client.server.id
        Task.detached(priority: .utility) {
            let catalog = HAWidgetCatalog.make(states: states, registry: registry, translations: translations, dashboards: dashboards)
            // Signed out while this was being put together.
            guard IntentBackend.homes.contains(where: { $0.id == serverID }),
                  HAWidgetCatalogStore(serverID: serverID).save(catalog) else { return }
            await MainActor.run {
                homeChanged()
                WatchSync.shared.catalogChanged()
            }
        }
    }

    /// Widgets show live values; refreshing when the app goes to the background brings
    /// them up to date with what the user just did in the app.
    static func reloadExtensions() {
        WidgetCenter.shared.reloadAllTimelines()
        if #available(iOS 18.0, *) { ControlCenter.shared.reloadAllControls() }
    }

    /// Another home is open, or the catalogue of one changed: everything outside the app that
    /// shows entities or dashboards follows.
    static func homeChanged() {
        reloadExtensions()
        HausmeisterShortcuts.updateAppShortcutParameters()
        SpotlightIndexer.update()
        if let server = HAServerStore().load() { QuickActionManager.apply(serverID: server.id) } else { QuickActionManager.clear() }
    }

    static func homeRemoved(_ id: UUID) {
        HAWidgetCatalogStore(serverID: id).delete()
        LiveActivityController.endAll(home: id)
        homeChanged()
    }
}

extension View {
    /// Writes the catalogue after every resync, registry, translation or dashboard change.
    func widgetCatalogSync(_ session: AppModel.Session) -> some View {
        modifier(WidgetCatalogSyncModifier(session: session))
    }
}

private struct WidgetCatalogSyncModifier: ViewModifier {
    let session: AppModel.Session
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: session.client.connectionEpoch) { WidgetSync.update(session) }
            .onChange(of: session.client.registry) { WidgetSync.update(session) }
            .onChange(of: session.client.translations) { WidgetSync.update(session) }
            .onChange(of: session.dashboards.dashboards) { WidgetSync.update(session) }
            .onChange(of: session.dashboards.sidebar) { WidgetSync.update(session) }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { WidgetSync.reloadExtensions() }
            }
    }
}
