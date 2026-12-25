import HACore
import HADashboard
import SwiftUI

/// Changes to the app's own sidebar arrangement. The first change turns Home Assistant's
/// current arrangement into the app's own; "Wie in Home Assistant" removes it again.
@MainActor
struct SidebarEditor {
    let repository: DashboardRepository
    let serverID: UUID

    init(repository: DashboardRepository, serverID: UUID) {
        self.repository = repository
        self.serverID = serverID
    }

    init(session: AppModel.Session) {
        self.init(repository: session.dashboards, serverID: session.serverID)
    }

    private func commit(visible: [String], hidden: [String]) {
        let preferences = SidebarPreferences(panelOrder: visible, hiddenPanels: hidden)
        repository.localSidebar = preferences
        SidebarPreferences.save(preferences, serverID: serverID)
    }

    private var current: (visible: [String], hidden: [String]) {
        let sidebar = repository.sidebar
        return (sidebar.visible.map(\.urlPath), sidebar.hidden.map(\.urlPath))
    }

    func hide(_ urlPath: String) {
        var (visible, hidden) = current
        visible.removeAll { $0 == urlPath }
        if !hidden.contains(urlPath) { hidden.append(urlPath) }
        commit(visible: visible, hidden: hidden)
    }

    func show(_ urlPath: String) {
        var (visible, hidden) = current
        hidden.removeAll { $0 == urlPath }
        if !visible.contains(urlPath) { visible.append(urlPath) }
        commit(visible: visible, hidden: hidden)
    }

    func move(from source: IndexSet, to destination: Int) {
        var (visible, hidden) = current
        visible.move(fromOffsets: source, toOffset: destination)
        commit(visible: visible, hidden: hidden)
    }

    func reset() {
        repository.localSidebar = nil
        SidebarPreferences.save(nil, serverID: serverID)
    }
}

struct SidebarSettingsView: View {
    let repository: DashboardRepository
    let serverID: UUID

    private var editor: SidebarEditor { SidebarEditor(repository: repository, serverID: serverID) }

    var body: some View {
        let sidebar = repository.sidebar
        List {
            Section {
                ForEach(sidebar.visible) { dashboard in
                    row(dashboard, hidden: false)
                }
                .onMove { editor.move(from: $0, to: $1) }
            } header: {
                Text("Angezeigt")
            } footer: {
                Text("Ziehe Dashboards, um sie neu anzuordnen.")
            }
            Section("Ausgeblendet") {
                if sidebar.hidden.isEmpty {
                    Text("Keine").foregroundStyle(.secondary)
                }
                ForEach(sidebar.hidden) { dashboard in
                    row(dashboard, hidden: true)
                }
            }
            Section {
                Button("Wie in Home Assistant") {
                    withAnimation { editor.reset() }
                }
                .disabled(repository.localSidebar == nil)
            } footer: {
                Text("Ohne eigene Anpassung übernimmt die App Reihenfolge und ausgeblendete Dashboards aus deinem Home-Assistant-Profil. Änderungen hier gelten nur für diese App und ändern nichts in Home Assistant.")
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Seitenleiste")
    }

    private func row(_ dashboard: DashboardSummary, hidden: Bool) -> some View {
        HStack {
            Label(dashboard.title, systemImage: dashboard.symbol)
                .foregroundStyle(hidden ? .secondary : .primary)
            Spacer()
            Button {
                withAnimation { hidden ? editor.show(dashboard.urlPath) : editor.hide(dashboard.urlPath) }
            } label: {
                Image(systemName: hidden ? "plus.circle.fill" : "minus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(hidden ? Color.green : Color.red)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(hidden ? Text("\(dashboard.title) anzeigen") : Text("\(dashboard.title) ausblenden"))
        }
    }
}
