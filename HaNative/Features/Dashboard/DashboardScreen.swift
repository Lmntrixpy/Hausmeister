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

    @State private var selectedViewID: StableID?
    @State private var context: DashboardContext?
    @AppStorage(CustomCardPreference.storageKey) private var originalCustomCards = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        let document = session.dashboards.document(for: urlPath)
        let summary = session.dashboards.dashboards.first { $0.urlPath == urlPath }
        let views = visibleViews(document.config)

        content(document: document, views: views)
            .navigationTitle(summary?.title ?? document.config?.title ?? urlPath)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .safeAreaInset(edge: .top, spacing: 0) {
                if views.count > 1 {
                    ViewTabBar(views: views, selection: $selectedViewID)
                }
            }
            .onChange(of: originalCustomCards) { _, newValue in
                context?.prefersOriginalCustomCards = newValue
            }
            .task(id: urlPath) {
                if context == nil {
                    let context = DashboardContext(client: session.client, dashboardPath: urlPath)
                    context.navigate = navigate
                    context.openURL = { openURL($0) }
                    context.prefersOriginalCustomCards = originalCustomCards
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
    }

    @ViewBuilder
    private func content(document: DashboardDocument, views: [ViewConfig]) -> some View {
        if let config = document.config, let context {
            switch config.content {
            case .views:
                if let view = (document.config?.views ?? []).first(where: { $0.id == selectedViewID }) ?? views.first {
                    LovelaceViewRenderer(context: context, view: view, dashboardBackground: config.background)
                        .id(view.id)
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
                    description: Text("Strategie „\(type)“. Strategie-Dashboards werden vom Frontend aus Bereichen und Entitäten erzeugt; die native Generierung ist noch nicht umgesetzt.")
                )
            }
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

    private func visibleViews(_ config: DashboardConfig?) -> [ViewConfig] {
        let userID = session.client.currentUser?.id
        return (config?.views ?? []).filter { !$0.isSubview && $0.visibility.isVisible(toUser: userID) }
    }

    /// Resolves a requested view by `path` or index, including subviews.
    private func applyRequestedView(_ visible: [ViewConfig]) {
        guard let requested = requestedView, let all = session.dashboards.document(for: urlPath).config?.views, !all.isEmpty else { return }
        if let match = all.first(where: { $0.path == requested }) ?? Int(requested).flatMap({ index in all.first { $0.index == index } }) {
            selectedViewID = match.id
        }
        requestedView = nil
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
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .padding(.bottom, 8)
    }
}

/// Horizontal tab strip mirroring the HA view tabs.
private struct ViewTabBar: View {
    let views: [ViewConfig]
    @Binding var selection: StableID?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(views) { view in
                        let isSelected = view.id == selection
                        Button {
                            withAnimation(.snappy) { selection = view.id }
                        } label: {
                            HStack(spacing: 5) {
                                if let icon = view.icon {
                                    Image(systemName: EntityIcon.symbol(icon: icon, state: nil, entityID: nil))
                                }
                                Text(view.title)
                            }
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(isSelected ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.fill.tertiary), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .id(view.id)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
            }
            .background(.bar)
            .onChange(of: selection) { _, id in
                withAnimation { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }
}
