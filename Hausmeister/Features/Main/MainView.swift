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
    @Environment(KioskController.self) private var kiosk
    /// Assist opened by a card's `assist` action.
    @State private var showsAssist = false
    /// Result of a quick action ("Gute Nacht ausgeführt"), shown briefly.
    @State private var runFeedback: RunFeedback?

    struct RunFeedback: Equatable {
        let text: String
        let failed: Bool
    }

    struct LinkedEntity: Identifiable {
        let id: String
    }
    /// A window opened for one dashboard keeps it.
    private let followsFocus: Bool
    private let focus = FocusController.shared
    /// Dashboard chosen in the app for launch; empty = Home Assistant's default.
    @AppStorage private var defaultDashboard: String

    init(session: AppModel.Session, initialDashboard: String? = nil) {
        self.session = session
        // A window opened for one dashboard ("Dashboard in eigenem Fenster") starts there.
        _selection = State(initialValue: initialDashboard.map(SidebarItem.dashboard))
        followsFocus = initialDashboard == nil
        _defaultDashboard = AppStorage(wrappedValue: "", DefaultDashboardPreference.storageKey(serverID: session.client.server.id))
    }

    enum SidebarItem: Hashable {
        case dashboard(String)
        case favorites
        case entities
        case runnables(HARunnableKind)
        case terminal
        case settings
        case assist
        case notifications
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
                        DashboardScreen(session: session, urlPath: urlPath, requestedView: $requestedView, navigate: navigate) { pipeline, startsListening in
                            session.assist.open(pipeline: pipeline, startsListening: startsListening)
                            showsAssist = true
                        }
                            // Kiosk "back to start" rebuilds the screen: first view, popups closed.
                            .id("\(urlPath)#\(kiosk.homeToken)")
                    case .favorites:
                        FavoritesScreen(session: session)
                    case .entities:
                        EntityListView(client: session.client)
                    case .runnables(let kind):
                        RunnableListView(client: session.client, kind: kind)
                            .id(kind)
                    case .terminal:
                        if session.client.server.isDemo {
                            ContentUnavailableView("Nicht in der Demo", systemImage: "apple.terminal",
                                                   description: Text("Die Shell verbindet sich per SSH mit deinem eigenen Server."))
                        } else {
                            TerminalScreen(session: session)
                        }
                    case .assist:
                        AssistView(chat: session.assist)
                    case .notifications:
                        NotificationListView(client: session.client)
                    case .settings:
                        SettingsView(client: session.client, dashboards: session.dashboards, defaultDashboard: $defaultDashboard)
                    case nil:
                        ContentUnavailableView("Kein Dashboard ausgewählt", systemImage: "square.grid.2x2")
                    }
                }
                // Inside the stack, so the banner sits below the navigation bar.
                .connectionBanner(session.client)
                .toolbar(kiosk.isActive ? .hidden : .automatic, for: .navigationBar)
            }
        }
        .kioskChrome(kiosk.isActive)
        .task {
            await session.dashboards.refreshDashboards()
        }
        .widgetCatalogSync(session)
        .onChange(of: router.pending, initial: true) {
            switch router.take(for: session.serverID) {
            case .open(let link): handle(link)
            case .run(let entityID): run(entityID)
            case nil: break
            }
        }
        .sheet(item: $linkedEntity) { target in
            EntityDetailsSheet(client: session.client, entityID: target.id)
        }
        .sheet(isPresented: $showsAssist) {
            NavigationStack {
                AssistView(chat: session.assist)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fertig") { showsAssist = false } } }
            }
        }
        .onChange(of: kiosk.isActive, initial: true) { _, active in
            columnVisibility = active ? .detailOnly : .automatic
            if active { goHome() }
        }
        .onChange(of: kiosk.homeToken) { goHome() }
        .onChange(of: focus.dashboard(in: session.serverID)) {
            // Only from one dashboard to another: settings and the like stay open.
            guard followsFocus, currentDashboard != nil, let start = startDashboard else { return }
            requestedView = nil
            selection = .dashboard(start)
        }
        .onChange(of: kiosk.reloadToken) {
            guard let currentDashboard else { return }
            Task { await session.dashboards.load(currentDashboard, force: true) }
        }
        .background { TouchActivityReporter { kiosk.registerInteraction() } }
        .background { KioskPresenceObserver(client: session.client) }
        .overlay {
            if kiosk.isActive {
                KioskOverlay(dashboards: session.dashboards.sidebar.visible, current: currentDashboard) { path in
                    linkedEntity = nil
                    requestedView = nil
                    selection = .dashboard(path)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let runFeedback {
                Label(runFeedback.text, systemImage: runFeedback.failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassSurface()
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sensoryFeedback(trigger: runFeedback) { _, new in
            guard let new else { return nil }
            return new.failed ? .error : .success
        }
        .navigationSplitViewStyle(.balanced)
        // Outside the .sheet modifiers, so entity details opened from widgets get it too.
        .environment(\.moreInfoAccessory, MoreInfoAccessory(id: session.id.uuidString) { [liveActivities = session.liveActivities] entityID in
            AnyView(LiveActivitySection(controller: liveActivities, entityID: entityID))
        })
        .focusedSceneValue(\.mainCommands, MainCommandActions(
            dashboards: session.dashboards.sidebar.visible.map { .init(id: $0.urlPath, title: $0.title) },
            selection: selection,
            select: { selection = $0 },
            reload: {
                guard case .dashboard(let path)? = selection else { return }
                Task { await session.dashboards.load(path, force: true) }
            }
        ))
        .onChange(of: session.dashboards.dashboards, initial: true) { _, dashboards in
            // Leave a dashboard that no longer exists – but not because of a stale cached
            // list, and not while offline.
            if case .dashboard(let path)? = selection, !session.dashboards.isListStale,
               !dashboards.contains(where: { $0.urlPath == path }) {
                selection = nil
            }
            // Open the start dashboard at launch (the cached list makes this immediate).
            if selection == nil, let start = startDashboard {
                selection = .dashboard(start)
            }
        }
    }
}

extension MainView {
    /// Kiosk: start dashboard, no open details (on idle and when kiosk mode is switched on).
    func goHome() {
        linkedEntity = nil
        showsAssist = false
        requestedView = nil
        if let start = startDashboard { selection = .dashboard(start) }
    }

    /// In this order: the kiosk's dashboard, the current focus's, the one chosen in the app, and
    /// Home Assistant's default.
    var startDashboard: String? {
        let chosen = defaultDashboard.isEmpty ? nil : defaultDashboard
        let preferred = (kiosk.isActive ? kiosk.settings.dashboard : nil) ?? focus.dashboard(in: session.serverID) ?? chosen
        return session.dashboards.startDashboard(preferred: preferred)
    }

    var currentDashboard: String? {
        if case .dashboard(let path)? = selection { return path }
        return nil
    }

    /// Quick action "run": the same service call as the run buttons in the app.
    func run(_ entityID: String) {
        if session.client.needsInput(entityID) {
            // The details have the form for it.
            linkedEntity = LinkedEntity(id: entityID)
            return
        }
        let name = session.client.entities.state(entityID)?.friendlyName ?? entityID
        Task {
            do {
                try await session.client.callService(IntentActions.run(entityID))
                show(RunFeedback(text: String(localized: "„\(name)“ ausgeführt"), failed: false))
            } catch {
                show(RunFeedback(text: String(localized: "„\(name)“ fehlgeschlagen"), failed: true))
            }
        }
    }

    private func show(_ feedback: RunFeedback) {
        withAnimation(.smooth) { runFeedback = feedback }
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            withAnimation(.smooth) { if runFeedback == feedback { runFeedback = nil } }
        }
    }

    /// Widget taps, controls and "open" Shortcuts.
    func handle(_ link: HADeepLink) {
        switch link {
        case .dashboard(let path, let view):
            if kiosk.isActive {
                // Nobody may be there to close what covers the dashboard.
                linkedEntity = nil
                showsAssist = false
            }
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
    @Environment(AppModel.self) private var app
    let session: AppModel.Session
    @Binding var selection: MainView.SidebarItem?
    @Binding var defaultDashboard: String

    var body: some View {
        let repository = session.dashboards
        List(selection: $selection) {
            if session.client.server.isDemo {
                Section {
                    HStack {
                        Label("Demo-Modus", systemImage: "play.house.fill")
                        Spacer()
                        Button("Beenden") { app.endDemo() }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .controlSize(.small)
                            .accessibilityLabel("Demo beenden")
                    }
                }
            }
            if !session.client.server.isDemo, app.homes.count > 1 {
                Section { HomeSwitcher(current: session.serverID) }
            }
            Section {
                NavigationLink(value: MainView.SidebarItem.favorites) {
                    Label("Favoriten", systemImage: "star")
                }
            }
            Section("Dashboards") {
                ForEach(repository.sidebar.visible) { dashboard in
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
                        Button("Ausblenden", systemImage: "eye.slash") {
                            SidebarEditor(session: session).hide(dashboard.urlPath)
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
                NavigationLink(value: MainView.SidebarItem.notifications) {
                    Label("Benachrichtigungen", systemImage: "bell")
                        .badge(session.client.notifications.count)
                }
                if session.client.hasAssist {
                    NavigationLink(value: MainView.SidebarItem.assist) {
                        Label("Assist", systemImage: "bubble.left.and.text.bubble.right")
                    }
                }
                NavigationLink(value: MainView.SidebarItem.entities) {
                    Label("Entitäten", systemImage: "list.bullet")
                }
                NavigationLink(value: MainView.SidebarItem.terminal) {
                    Label("Shell", systemImage: "apple.terminal")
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
    func symbol(for dashboard: DashboardSummary) -> String { dashboard.symbol }
}

extension DashboardSummary {
    /// SF Symbol for the dashboard's Material Design icon.
    var symbol: String {
        if let icon { return EntityIcon.symbol(icon: icon, state: nil, entityID: "") }
        return urlPath == "lovelace" ? "house" : "square.grid.2x2"
    }
}

private extension View {
    /// Kiosk mode: no sidebar button, no status bar, no Home indicator.
    @ViewBuilder
    func kioskChrome(_ active: Bool) -> some View {
        if active {
            toolbar(removing: .sidebarToggle)
                .statusBarHidden()
                .persistentSystemOverlays(.hidden)
        } else {
            self
        }
    }
}
