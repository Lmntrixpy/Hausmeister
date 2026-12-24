import HACore
import HADashboard
import HARendering
import SwiftUI

struct MainView: View {
    let session: AppModel.Session
    @State private var selection: SidebarItem?
    @State private var columnVisibility = NavigationSplitViewVisibility.automatic
    @State private var requestedView: String?
    /// Entity whose details a widget or Shortcut asked to show.
    @State private var linkedEntity: LinkedEntity?
    private let router = DeepLinkRouter.shared

    struct LinkedEntity: Identifiable {
        let id: String
    }
    /// Dashboard chosen in the app for launch; empty = Home Assistant's default.
    @AppStorage private var defaultDashboard: String

    init(session: AppModel.Session) {
        self.session = session
        _defaultDashboard = AppStorage(wrappedValue: "", DefaultDashboardPreference.storageKey(serverID: session.client.server.id))
    }

    enum SidebarItem: Hashable {
        case dashboard(String)
        case entities
        case runnables(HARunnableKind)
        case settings
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            DashboardSidebar(session: session, selection: $selection, defaultDashboard: $defaultDashboard)
                .connectionBanner(session.client)
        } detail: {
            NavigationStack {
                Group {
                    switch selection {
                    case .dashboard(let urlPath):
                        DashboardScreen(session: session, urlPath: urlPath, requestedView: $requestedView, navigate: navigate)
                            .id(urlPath)
                    case .entities:
                        EntityListView(client: session.client)
                    case .runnables(let kind):
                        RunnableListView(client: session.client, kind: kind)
                            .id(kind)
                    case .settings:
                        SettingsView(client: session.client, dashboards: session.dashboards, defaultDashboard: $defaultDashboard)
                    case nil:
                        ContentUnavailableView("Kein Dashboard ausgewählt", systemImage: "square.grid.2x2")
                    }
                }
                // Inside the stack, so the banner sits below the navigation bar.
                .connectionBanner(session.client)
            }
        }
        .task {
            await session.dashboards.refreshDashboards()
        }
        .widgetCatalogSync(session)
        .onChange(of: router.pending, initial: true) { _, link in
            guard let link else { return }
            router.pending = nil
            handle(link)
        }
        .sheet(item: $linkedEntity) { target in
            EntityDetailsSheet(client: session.client, entityID: target.id)
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: session.dashboards.dashboards, initial: true) { _, dashboards in
            // Leave a dashboard that no longer exists – but not because of a stale cached
            // list, and not while offline.
            if case .dashboard(let path)? = selection, !session.dashboards.isListStale,
               !dashboards.contains(where: { $0.urlPath == path }) {
                selection = nil
            }
            // Open the start dashboard at launch (the cached list makes this immediate).
            if selection == nil, let start = session.dashboards.startDashboard(preferred: defaultDashboard.isEmpty ? nil : defaultDashboard) {
                selection = .dashboard(start)
            }
        }
    }
}

extension MainView {
    /// Widget taps, controls and "open" Shortcuts.
    func handle(_ link: HADeepLink) {
        switch link {
        case .dashboard(let path, let view):
            selection = .dashboard(path)
            requestedView = view
        case .entity(let id):
            linkedEntity = LinkedEntity(id: id)
        case .open:
            break
        }
    }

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
    @Binding var defaultDashboard: String

    var body: some View {
        let repository = session.dashboards
        List(selection: $selection) {
            Section("Dashboards") {
                ForEach(repository.dashboards.filter(\.showInSidebar)) { dashboard in
                    let isStart = repository.startDashboard(preferred: defaultDashboard.isEmpty ? nil : defaultDashboard) == dashboard.urlPath
                    NavigationLink(value: MainView.SidebarItem.dashboard(dashboard.urlPath)) {
                        HStack {
                            Label(dashboard.title, systemImage: symbol(for: dashboard))
                            if isStart {
                                Spacer()
                                Image(systemName: "star.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel("Start-Dashboard")
                            }
                        }
                    }
                    .contextMenu {
                        if isStart && !defaultDashboard.isEmpty {
                            Button("Standard von Home Assistant verwenden", systemImage: "arrow.uturn.backward") { defaultDashboard = "" }
                        } else if !isStart {
                            Button("Beim Start öffnen", systemImage: "star") { defaultDashboard = dashboard.urlPath }
                        }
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
            Section("Ausführen") {
                ForEach(HARunnableKind.allCases) { kind in
                    NavigationLink(value: MainView.SidebarItem.runnables(kind)) {
                        Label(kind.title, systemImage: RunnableListView.symbol(kind))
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

extension DashboardSidebar {
    func symbol(for dashboard: DashboardSummary) -> String {
        if let icon = dashboard.icon {
            return EntityIcon.symbol(icon: icon, state: nil, entityID: "")
        }
        return dashboard.urlPath == "lovelace" ? "house" : "square.grid.2x2"
    }
}
