import Foundation
import HACore

/// Sidebar order and hidden dashboards, as stored by the frontend in the user data key
/// `sidebar` (`SidebarFrontendUserData`: `panelOrder`, `hiddenPanels`). The app keeps its
/// own copy per server once the user rearranges the sidebar in the app.
public struct SidebarPreferences: Codable, Equatable, Sendable {
    public var panelOrder: [String]
    public var hiddenPanels: [String]

    public init(panelOrder: [String] = [], hiddenPanels: [String] = []) {
        self.panelOrder = panelOrder
        self.hiddenPanels = hiddenPanels
    }

    /// The `value` of `frontend/get_user_data` with key `sidebar` (null when never edited).
    public init(userData: JSONValue?) {
        panelOrder = (userData?["panelOrder"]?.arrayValue ?? []).compactMap(\.stringValue)
        hiddenPanels = (userData?["hiddenPanels"]?.arrayValue ?? []).compactMap(\.stringValue)
    }

    public static func storageKey(serverID: UUID) -> String { "Hausmeister.sidebar.\(serverID.uuidString)" }

    public static func load(serverID: UUID, defaults: UserDefaults = .standard) -> SidebarPreferences? {
        defaults.data(forKey: storageKey(serverID: serverID)).flatMap { try? JSONDecoder().decode(SidebarPreferences.self, from: $0) }
    }

    public static func save(_ preferences: SidebarPreferences?, serverID: UUID, defaults: UserDefaults = .standard) {
        if let preferences, let data = try? JSONEncoder().encode(preferences) {
            defaults.set(data, forKey: storageKey(serverID: serverID))
        } else {
            defaults.removeObject(forKey: storageKey(serverID: serverID))
        }
    }
}

/// Which dashboards the sidebar shows, in which order (`computePanels` and `panelSorter`
/// in src/components/ha-sidebar.ts).
public enum SidebarArrangement {
    /// The frontend's fallback when neither the user nor the system chose a default panel.
    public static let frontendDefaultPanel = "home"

    public struct Result: Equatable, Sendable {
        public var visible: [DashboardSummary]
        public var hidden: [DashboardSummary]
    }

    /// - Parameters:
    ///   - server: the order and hidden list from Home Assistant.
    ///   - local: the app's own arrangement; replaces the server's. Dashboards it doesn't
    ///     mention yet (added later) follow the server's rules and come after the ordered ones.
    public static func arrange(_ dashboards: [DashboardSummary], defaultPanel: String?, server: SidebarPreferences,
                               local: SidebarPreferences?) -> Result {
        let defaultPanel = resolvedDefaultPanel(defaultPanel, dashboards: dashboards)
        let order = local?.panelOrder ?? server.panelOrder
        var visible: [DashboardSummary] = []
        var hidden: [DashboardSummary] = []
        for dashboard in dashboards {
            let path = dashboard.urlPath
            let isHidden: Bool
            if let local, local.panelOrder.contains(path) {
                isHidden = false
            } else if let local, local.hiddenPanels.contains(path) {
                isHidden = true
            } else {
                isHidden = path != defaultPanel
                    && (!dashboard.showInSidebar
                        || server.hiddenPanels.contains(path)
                        || (!dashboard.defaultVisible && !server.panelOrder.contains(path)))
            }
            if isHidden { hidden.append(dashboard) } else { visible.append(dashboard) }
        }
        let reverseOrder = Array(order.reversed())
        visible.sort { lhs, rhs in
            let lhsIndex = reverseOrder.firstIndex(of: lhs.urlPath) ?? -1
            let rhsIndex = reverseOrder.firstIndex(of: rhs.urlPath) ?? -1
            if lhsIndex != rhsIndex { return lhsIndex > rhsIndex }
            return defaultOrder(lhs, rhs, defaultPanel: defaultPanel)
        }
        hidden.sort { defaultOrder($0, $1, defaultPanel: defaultPanel) }
        return Result(visible: visible, hidden: hidden)
    }

    /// `getDefaultPanelUrlPath`: a configured `lovelace` without an old overview means `home`.
    static func resolvedDefaultPanel(_ configured: String?, dashboards: [DashboardSummary]) -> String {
        let panel = configured ?? frontendDefaultPanel
        if panel == "lovelace", !dashboards.contains(where: { $0.urlPath == "lovelace" }) { return frontendDefaultPanel }
        return panel
    }

    /// Built-in panels with a fixed rank in the frontend (`SORT_VALUE_URL_PATHS`).
    static let builtInRank = ["energy": 1, "map": 2, "logbook": 3, "history": 4]

    /// `defaultPanelSorter`: default panel, then dashboards by title, then the ranked
    /// built-in panels, then the other panels by title.
    static func defaultOrder(_ lhs: DashboardSummary, _ rhs: DashboardSummary, defaultPanel: String) -> Bool {
        if lhs.urlPath == defaultPanel { return rhs.urlPath != defaultPanel }
        if rhs.urlPath == defaultPanel { return false }
        if lhs.isLovelace != rhs.isLovelace { return lhs.isLovelace }
        if !lhs.isLovelace {
            let lhsRank = builtInRank[lhs.urlPath], rhsRank = builtInRank[rhs.urlPath]
            switch (lhsRank, rhsRank) {
            case let (l?, r?): return l < r
            case (.some, nil): return true
            case (nil, .some): return false
            default: break
            }
        }
        return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
    }
}
