import HACore
import HADashboard
import HARendering
import SwiftUI

struct MainView: View {
    let session: AppModel.Session
    @State private var selection: SidebarItem?
    @State private var columnVisibility = NavigationSplitViewVisibility.automatic
    @State private var requestedView: String?

    enum SidebarItem: Hashable {
        case dashboard(String)
        case entities
        case settings
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            DashboardSidebar(session: session, selection: $selection)
        } detail: {
            NavigationStack {
                switch selection {
                case .dashboard(let urlPath):
                    DashboardScreen(session: session, urlPath: urlPath, requestedView: $requestedView, navigate: navigate)
                        .id(urlPath)
                case .entities:
                    EntityListView(client: session.client)
                case .settings:
                    SettingsView(client: session.client)
                case nil:
                    ContentUnavailableView("Kein Dashboard ausgewählt", systemImage: "square.grid.2x2")
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            ConnectionBanner(client: session.client)
        }
        .task {
            await session.dashboards.refreshDashboards()
        }
        .onChange(of: session.dashboards.dashboards) { _, dashboards in
            // Select the default dashboard initially (on iPad, where the detail is visible),
            // and leave a dashboard that no longer exists.
            if case .dashboard(let path)? = selection, !dashboards.contains(where: { $0.urlPath == path }) {
                selection = nil
            }
            if selection == nil, let first = dashboards.first {
                selection = .dashboard(first.urlPath)
            }
        }
    }
}

extension MainView {
    /// Handles `navigate` actions from cards: switches dashboard and/or view tab.
    func navigate(_ request: DashboardNavigationRequest) {
        if let dashboard = request.dashboard, session.dashboards.dashboards.contains(where: { $0.urlPath == dashboard }) {
            selection = .dashboard(dashboard)
        }
        requestedView = request.view
    }
}

private struct DashboardSidebar: View {
    let session: AppModel.Session
    @Binding var selection: MainView.SidebarItem?

    var body: some View {
        let repository = session.dashboards
        List(selection: $selection) {
            Section("Dashboards") {
                ForEach(repository.dashboards.filter(\.showInSidebar)) { dashboard in
                    NavigationLink(value: MainView.SidebarItem.dashboard(dashboard.urlPath)) {
                        Label(dashboard.title, systemImage: dashboard.urlPath == "lovelace" ? "house" : "square.grid.2x2")
                    }
                }
                if repository.dashboards.isEmpty {
                    if repository.isLoadingList {
                        ProgressView()
                    } else if let error = repository.listError {
                        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                NavigationLink(value: MainView.SidebarItem.entities) {
                    Label("Entitäten", systemImage: "list.bullet")
                }
                NavigationLink(value: MainView.SidebarItem.settings) {
                    Label("Einstellungen", systemImage: "gear")
                }
            }
        }
        .navigationTitle(session.client.config?.locationName ?? "Home Assistant")
        .refreshable { await repository.refreshDashboards() }
    }
}
