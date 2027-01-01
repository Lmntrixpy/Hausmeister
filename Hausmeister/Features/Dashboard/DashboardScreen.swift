import HACore
import HADashboard
import HARendering
import SwiftUI

/// Shows one dashboard: its view tabs and the natively rendered selected view.
struct DashboardScreen: View {
    let session: AppModel.Session
    let urlPath: String
    /// View requested by a `navigate` action (path or index), consumed once applied.
    @Binding var requestedView: String?
    let navigate: (DashboardNavigationRequest) -> Void
    /// Opens Assist with the assistant of an `assist` action.
    let openAssist: (_ pipeline: String?, _ startsListening: Bool) -> Void

    @State private var showsNotifications = false
    @State private var selectedViewID: StableID?
    /// The views a subview was opened from, for its back button.
    @State private var viewHistory: [StableID] = []
    @State private var context: DashboardContext?
    /// The config with its strategies expanded, for the raw config it was generated from.
    @State private var generated: (urlPath: String, config: DashboardConfig)?
    @AppStorage(CustomCardPreference.storageKey) private var originalCustomCards = false
    @Environment(\.openURL) private var openURL
    @Environment(KioskController.self) private var kiosk

    var body: some View {
        let document = session.dashboards.document(for: urlPath)
        let summary = session.dashboards.dashboards.first { $0.urlPath == urlPath }
        let config = resolvedConfig(document)
        let views = visibleViews(config)

        content(document: document, config: config, views: views)
            .navigationTitle(summary?.title ?? document.config?.title ?? urlPath)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if let current = config?.views.first(where: { $0.id == selectedViewID }), current.isSubview {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Zurück", systemImage: "chevron.backward") { goBack(views) }
                    }
                }
                // Only while there is something to read; the list itself is in the sidebar.
                if !session.client.notifications.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("\(session.client.notifications.count) Benachrichtigungen", systemImage: "bell.badge") { showsNotifications = true }
                    }
                }
            }
            .sheet(isPresented: $showsNotifications) {
                NavigationStack {
                    NotificationListView(client: session.client)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fertig") { showsNotifications = false } } }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if views.count > 1 {
                    ViewTabBar(views: views, selection: $selectedViewID)
                }
            }
            .onChange(of: originalCustomCards) { _, newValue in
                context?.prefersOriginalCustomCards = newValue && !session.client.server.isDemo
            }
            .task(id: urlPath) {
                if context == nil {
                    let context = DashboardContext(client: session.client, dashboardPath: urlPath)
                    context.navigate = navigate
                    context.openAssist = openAssist
                    // Pages of the demo server exist only as API answers, not in a browser.
                    context.openURL = { if !$0.isDemoServer { openURL($0) } }
                    context.prefersOriginalCustomCards = originalCustomCards && !session.client.server.isDemo
                    self.context = context
                }
                if document.config == nil || document.isStale {
                    await session.dashboards.load(urlPath)
                }
            }
            .onChange(of: views.map(\.id), initial: true) { _, ids in
                applyRequestedView(views)
                // Keep the selection when the config is reloaded; fall back if the tab vanished.
                if selectedViewID == nil || !ids.contains(selectedViewID!) { selectedViewID = ids.first }
            }
            .onChange(of: requestedView) { applyRequestedView(views) }
            .focusedSceneValue(\.dashboardViews, DashboardViewCommands(
                titles: views.map(\.title),
                selectedIndex: views.firstIndex { $0.id == selectedViewID },
                select: { index in if views.indices.contains(index) { selectedViewID = views[index].id } }
            ))
            .task(id: StrategyExpansionKey(raw: document.config?.raw, client: session.client)) {
                await expandStrategies(document.config)
            }
    }

    /// The stored config, or its generated form while it contains strategies.
    private func resolvedConfig(_ document: DashboardDocument) -> DashboardConfig? {
        guard let config = document.config else { return nil }
        guard StrategyExpander.needsExpansion(config.raw) else { return config }
        // While a newer config regenerates, the previous result stays (no flicker).
        return generated?.urlPath == urlPath ? generated?.config : nil
    }

    /// Generates strategy dashboards natively from the current states and registries, like
    /// the frontend does when it shows them.
    private func expandStrategies(_ config: DashboardConfig?) async {
        guard let raw = config?.raw, StrategyExpander.needsExpansion(raw), session.client.entities.hasSnapshot else { return }
        let strategyContext = StrategyContext(client: session.client, panels: Set(session.dashboards.dashboards.map(\.urlPath)))
        let expanded = await StrategyExpander.expand(raw, context: strategyContext)
        let parsed = await Task.detached(priority: .userInitiated) { DashboardParser().parse(expanded) }.value
        guard !Task.isCancelled else { return }
        generated = (urlPath, parsed)
    }

    @ViewBuilder
    private func content(document: DashboardDocument, config: DashboardConfig?, views: [ViewConfig]) -> some View {
        if let config, let context {
            switch config.content {
            case .views:
                if let view = config.views.first(where: { $0.id == selectedViewID }) ?? views.first {
                    LovelaceViewRenderer(context: context, view: view, dashboardBackground: config.background)
                        // Reloading a kiosk also restarts what its cards have loaded themselves.
                        .id(ContentID(view: view.id, reload: kiosk.reloadToken))
                        .refreshable { await session.dashboards.load(urlPath, force: true) }
                        .overlay(alignment: .bottom) { StatusPill(document: document) }
                        .background(Color(uiColor: .systemGroupedBackground))
                } else {
                    ContentUnavailableView("Keine Ansichten", systemImage: "rectangle.dashed", description: Text("Dieses Dashboard enthält keine sichtbaren Ansichten."))
                }
            case .strategy(let type, _):
                ContentUnavailableView(
                    "Automatisch generiertes Dashboard",
                    systemImage: "wand.and.stars",
                    description: Text("Die Strategie „\(type)“ stammt aus einer Erweiterung und wird nicht nativ erzeugt.")
                )
            }
        } else if document.config != nil {
            ProgressView()
        } else if let error = document.error {
            ContentUnavailableView {
                Label("Dashboard konnte nicht geladen werden", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("Erneut versuchen") { Task { await session.dashboards.load(urlPath, force: true) } }
            }
        } else {
            ProgressView()
        }
    }

    private struct ContentID: Hashable {
        let view: StableID
        let reload: Int
    }

    private func visibleViews(_ config: DashboardConfig?) -> [ViewConfig] {
        let userID = session.client.currentUser?.id
        return (config?.views ?? []).filter { !$0.isSubview && $0.visibility.isVisible(toUser: userID) }
    }

    /// Resolves a requested view by `path` or index, including subviews.
    private func applyRequestedView(_ visible: [ViewConfig]) {
        guard let requested = requestedView, let all = resolvedConfig(session.dashboards.document(for: urlPath))?.views, !all.isEmpty else { return }
        if let match = all.first(where: { $0.path == requested }) ?? Int(requested).flatMap({ index in all.first { $0.index == index } }) {
            if match.isSubview, let current = selectedViewID, current != match.id { viewHistory.append(current) }
            if !match.isSubview { viewHistory.removeAll() }
            selectedViewID = match.id
        }
        requestedView = nil
    }

    /// Back from a subview: its `back_path`, else the view it was opened from, else the first tab.
    private func goBack(_ visible: [ViewConfig]) {
        let all = resolvedConfig(session.dashboards.document(for: urlPath))?.views ?? []
        if let current = all.first(where: { $0.id == selectedViewID }), let back = current.backPath,
           let request = DashboardNavigationRequest(path: back, currentDashboard: urlPath) {
            if request.dashboard == nil || request.dashboard == urlPath, let view = request.view {
                if let match = all.first(where: { $0.path == view }) { selectedViewID = match.id; return }
            } else {
                navigate(request)
                return
            }
        }
        withAnimation { selectedViewID = viewHistory.popLast() ?? visible.first?.id }
    }
}

private struct StatusPill: View {
    let document: DashboardDocument

    var body: some View {
        Group {
            if document.isStale {
                Label("Offline-Kopie", systemImage: "icloud.slash")
            } else if let error = document.error {
                Label(error, systemImage: "exclamationmark.triangle")
            }
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .glassSurface()
        .padding(.bottom, 8)
    }
}

/// The view tabs of the dashboard as a floating row of Liquid Glass capsules. Content
/// scrolls underneath; the selected view is tinted with the accent colour.
private struct ViewTabBar: View {
    let views: [ViewConfig]
    @Binding var selection: StableID?
    @Environment(\.appAccent) private var accent
    @Environment(\.self) private var environment

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                GlassGroup(spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(views) { view in
                            tab(view, isSelected: view.id == selection)
                                .id(view.id)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }
            }
            .scrollClipDisabled()
            .modifier(LegacyBarBackground())
            .onChange(of: selection) { _, id in
                withAnimation { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func tab(_ view: ViewConfig, isSelected: Bool) -> some View {
        Button {
            withAnimation(.smooth(duration: 0.3)) { selection = view.id }
        } label: {
            HStack(spacing: 6) {
                if let icon = view.icon {
                    Image(systemName: EntityIcon.symbol(icon: icon, state: nil, entityID: nil))
                }
                Text(view.title)
            }
            .font(.subheadline.weight(isSelected ? .semibold : .medium))
            .foregroundStyle(isSelected ? selectedText : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .contentShape(Capsule())
            .glassSurface(tint: isSelected ? accent : nil, interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// White on dark accents, black on light ones (yellow, mint) – keeps the label legible.
    private var selectedText: Color {
        let c = accent.resolve(in: environment)
        let luminance = 0.2126 * c.linearRed + 0.7152 * c.linearGreen + 0.0722 * c.linearBlue
        return luminance > 0.45 ? .black : .white
    }
}

/// Before Liquid Glass the strip sits on the classic bar material.
private struct LegacyBarBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
        } else {
            content.background(.bar)
        }
    }
}
