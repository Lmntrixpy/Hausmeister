import Foundation
import HACore
import Testing
@testable import HADashboard

@Suite("Sidebar order and hidden dashboards (computePanels)")
struct SidebarArrangementTests {
    func dashboard(_ path: String, _ title: String, mode: DashboardSummary.Mode = .storage, sidebar: Bool = true,
                   defaultVisible: Bool = true) -> DashboardSummary {
        DashboardSummary(urlPath: path, title: title, icon: nil, mode: mode, requireAdmin: false,
                         showInSidebar: sidebar, defaultVisible: defaultVisible)
    }

    var list: [DashboardSummary] {
        [
            dashboard("energy", "Energie", mode: .energy),
            dashboard("dashboard-b", "Büro"),
            dashboard("home", "Übersicht", mode: .panel, sidebar: false),
            dashboard("dashboard-a", "Arbeitszimmer"),
            dashboard("lovelace", "Haus"),
            dashboard("light", "Beleuchtung", mode: .panel, sidebar: false),
            dashboard("dashboard-x", "Versteckt", defaultVisible: false),
        ]
    }

    func paths(_ dashboards: [DashboardSummary]) -> [String] { dashboards.map(\.urlPath) }

    @Test func defaultOrderLikeTheFrontend() {
        let result = SidebarArrangement.arrange(list, defaultPanel: "lovelace", server: SidebarPreferences(), local: nil)
        // Default panel first, dashboards by title, then energy; hidden: show_in_sidebar false
        // and default_visible false without an entry in the order.
        #expect(paths(result.visible) == ["lovelace", "dashboard-a", "dashboard-b", "energy"])
        #expect(paths(result.hidden) == ["dashboard-x", "light", "home"])
    }

    @Test func defaultPanelIsAlwaysShown() {
        let result = SidebarArrangement.arrange(list, defaultPanel: "home", server: SidebarPreferences(hiddenPanels: ["home"]), local: nil)
        #expect(result.visible.first?.urlPath == "home")
    }

    @Test func missingDefaultFallsBackToHome() {
        #expect(SidebarArrangement.resolvedDefaultPanel(nil, dashboards: list) == "home")
        #expect(SidebarArrangement.resolvedDefaultPanel("lovelace", dashboards: [dashboard("other", "X")]) == "home")
    }

    @Test func serverOrderAndHiddenPanels() {
        let server = SidebarPreferences(userData: ["panelOrder": ["energy", "dashboard-b", "dashboard-x"], "hiddenPanels": ["dashboard-a"]])
        let result = SidebarArrangement.arrange(list, defaultPanel: "lovelace", server: server, local: nil)
        // Ordered ones first in that order, the rest after by the default order.
        #expect(paths(result.visible) == ["energy", "dashboard-b", "dashboard-x", "lovelace"])
        #expect(paths(result.hidden).contains("dashboard-a"))
    }

    @Test func localArrangementReplacesTheServer() {
        let server = SidebarPreferences(panelOrder: ["energy"], hiddenPanels: ["dashboard-a"])
        let local = SidebarPreferences(panelOrder: ["dashboard-a", "home"], hiddenPanels: ["lovelace", "energy"])
        let result = SidebarArrangement.arrange(list, defaultPanel: "lovelace", server: server, local: local)
        // The default panel can be hidden locally; unknown dashboards follow the server's rules.
        #expect(paths(result.visible) == ["dashboard-a", "home", "dashboard-b"])
        #expect(paths(result.hidden) == ["lovelace", "dashboard-x", "energy", "light"])
    }

    @Test func nullUserDataMeansNoPreferences() {
        #expect(SidebarPreferences(userData: nil) == SidebarPreferences())
        #expect(SidebarPreferences(userData: .null) == SidebarPreferences())
    }

    @Test func preferencesRoundTripPerServer() throws {
        let defaults = try #require(UserDefaults(suiteName: "SidebarArrangementTests"))
        defaults.removePersistentDomain(forName: "SidebarArrangementTests")
        let server = UUID()
        #expect(SidebarPreferences.load(serverID: server, defaults: defaults) == nil)
        let preferences = SidebarPreferences(panelOrder: ["a"], hiddenPanels: ["b"])
        SidebarPreferences.save(preferences, serverID: server, defaults: defaults)
        #expect(SidebarPreferences.load(serverID: server, defaults: defaults) == preferences)
        #expect(SidebarPreferences.load(serverID: UUID(), defaults: defaults) == nil)
        SidebarPreferences.save(nil, serverID: server, defaults: defaults)
        #expect(SidebarPreferences.load(serverID: server, defaults: defaults) == nil)
    }
}
