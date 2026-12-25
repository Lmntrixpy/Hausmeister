import Foundation
import HACore
import Observation

/// Observable state of one dashboard. Views observe a single document, so reloading
/// one dashboard never invalidates another.
@MainActor
@Observable
public final class DashboardDocument: Identifiable {
    public let urlPath: String
    /// The last successfully parsed config. Kept while reloading or after a failed reload,
    /// so the UI never flashes empty.
    public private(set) var config: DashboardConfig?
    public private(set) var isLoading = false
    public private(set) var error: String?
    /// True while `config` comes from the offline cache and was not yet confirmed by the server.
    public private(set) var isStale = false
    /// Incremented on every *effective* config change.
    public private(set) var revision = 0
    public private(set) var lastDiff: DashboardDiff?

    public nonisolated var id: String { urlPath }

    init(urlPath: String) {
        self.urlPath = urlPath
    }

    fileprivate func beginLoading() {
        isLoading = true
    }

    /// Applies a newly parsed config; returns false (and changes nothing observable) if it is identical.
    @discardableResult
    fileprivate func apply(_ newConfig: DashboardConfig, stale: Bool) -> Bool {
        isLoading = false
        if error != nil { error = nil }
        if isStale != stale { isStale = stale }
        guard newConfig != config else { return false }
        let diff = DashboardDiff(from: config, to: newConfig)
        config = newConfig
        lastDiff = diff
        revision += 1
        return true
    }

    fileprivate func fail(_ message: String) {
        isLoading = false
        error = message
    }
}

/// Loads dashboards and keeps them in sync with Home Assistant.
///
/// - The dashboard list comes from `get_panels` (+ `lovelace/dashboards/list`) and is
///   refreshed on `panels_updated` and after reconnects.
/// - Each opened dashboard is reloaded when a `lovelace_updated` event names its url path
///   (debounced, since saving in the editor can emit several events), and after reconnects
///   because changes may have happened while offline.
/// - Parsing runs off the main actor; a reload that produces an identical config does
///   not touch any observable state, so there is no flicker.
@MainActor
@Observable
public final class DashboardRepository {
    public private(set) var dashboards: [DashboardSummary] = []
    public private(set) var isLoadingList = false
    public private(set) var listError: String?
    /// Default panel configured in Home Assistant (user, else system), if known.
    public private(set) var serverDefaultPanel: String?
    /// True while `dashboards` comes from the cache and was not confirmed by the server yet.
    public private(set) var isListStale = false
    /// Sidebar order and hidden dashboards from Home Assistant (user data `sidebar`).
    public private(set) var serverSidebar = SidebarPreferences()
    /// The app's own arrangement for this server; nil follows Home Assistant.
    public var localSidebar: SidebarPreferences?

    /// The sidebar as shown: Home Assistant's arrangement unless the app has its own.
    public var sidebar: SidebarArrangement.Result {
        SidebarArrangement.arrange(dashboards, defaultPanel: serverDefaultPanel, server: serverSidebar, local: localSidebar)
    }

    /// Cache key of the dashboard list; HA url paths never start with an underscore.
    static let indexCacheKey = "_index"

    @ObservationIgnored private let api: any DashboardAPI
    @ObservationIgnored private let cache: any DashboardCache
    @ObservationIgnored private let parser = DashboardParser()
    @ObservationIgnored private var documents: [String: DashboardDocument] = [:]
    @ObservationIgnored private var pendingReloads: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var syncTasks: [Task<Void, Never>] = []
    @ObservationIgnored private let debounce: Duration

    public init(api: any DashboardAPI, cache: any DashboardCache = NoDashboardCache(), debounce: Duration = .milliseconds(300)) {
        self.api = api
        self.cache = cache
        self.debounce = debounce
        // Offline start: show the dashboards of the last session right away.
        if let index = cache.load(urlPath: Self.indexCacheKey) {
            dashboards = parser.parseDashboards(panels: index["panels"] ?? [:], dashboards: index["dashboards"])
            serverDefaultPanel = index["default_panel"]?.stringValue
            serverSidebar = SidebarPreferences(userData: index["sidebar"])
            isListStale = !dashboards.isEmpty
        }
    }

    /// The dashboard to open at launch: the app's own choice, else Home Assistant's default
    /// panel, else the overview (`lovelace`), else the first dashboard. Choices that no longer
    /// exist are skipped.
    public func startDashboard(preferred: String?) -> String? {
        Self.startDashboard(preferred: preferred, serverDefault: serverDefaultPanel, dashboards: dashboards,
                            firstVisible: sidebar.visible.first?.urlPath)
    }

    public nonisolated static func startDashboard(preferred: String?, serverDefault: String?, dashboards: [DashboardSummary],
                                                  firstVisible: String? = nil) -> String? {
        let paths = Set(dashboards.map(\.urlPath))
        for candidate in [preferred, serverDefault, "lovelace"] {
            if let candidate, paths.contains(candidate) { return candidate }
        }
        return firstVisible ?? dashboards.first(where: \.showInSidebar)?.urlPath ?? dashboards.first?.urlPath
    }

    // MARK: - Public API

    /// The document for a dashboard. Created on first access and pre-filled from the cache.
    public func document(for urlPath: String) -> DashboardDocument {
        if let document = documents[urlPath] { return document }
        let document = DashboardDocument(urlPath: urlPath)
        if let cached = cache.load(urlPath: urlPath) {
            document.apply(parser.parse(cached), stale: true)
        }
        documents[urlPath] = document
        return document
    }

    public func refreshDashboards() async {
        isLoadingList = true
        defer { isLoadingList = false }
        do {
            async let panels = api.fetchPanels()
            // The list command may be unavailable to non-admin users on some versions; it is optional.
            async let list = try? api.fetchDashboardList()
            async let defaultPanel = try? api.fetchDefaultPanel()
            async let sidebarData = try? api.fetchUserData(key: "sidebar")
            let (panelsJSON, listJSON, panel, sidebarJSON) = try await (panels, list, defaultPanel, sidebarData)
            let parsed = parser.parseDashboards(panels: panelsJSON, dashboards: listJSON)
            if parsed != dashboards { dashboards = parsed }
            if panel != serverDefaultPanel { serverDefaultPanel = panel }
            let sidebarPreferences = SidebarPreferences(userData: sidebarJSON ?? nil)
            if sidebarPreferences != serverSidebar { serverSidebar = sidebarPreferences }
            isListStale = false
            listError = nil
            var index: [String: JSONValue] = ["panels": panelsJSON]
            if let listJSON { index["dashboards"] = listJSON }
            if let panel { index["default_panel"] = .string(panel) }
            if let sidebarJSON = sidebarJSON ?? nil { index["sidebar"] = sidebarJSON }
            cache.store(.object(index), urlPath: Self.indexCacheKey)
        } catch {
            listError = error.localizedDescription
            HALog.dashboard.error("Loading dashboards failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Loads (or reloads) a dashboard config.
    public func load(_ urlPath: String, force: Bool = false) async {
        let document = document(for: urlPath)
        document.beginLoading()
        do {
            let raw = try await fetchConfig(urlPath: urlPath, force: force)
            let parser = parser
            let config = await Task.detached(priority: .userInitiated) { parser.parse(raw) }.value
            if document.apply(config, stale: false) {
                HALog.dashboard.info("Dashboard \(urlPath, privacy: .public) updated (revision \(document.revision))")
                cache.store(raw, urlPath: urlPath)
            }
        } catch {
            document.fail(error.localizedDescription)
            HALog.dashboard.error("Loading dashboard \(urlPath, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Starts listening for `lovelace_updated`, `panels_updated` and reconnects. Idempotent.
    public func startSynchronization() {
        guard syncTasks.isEmpty else { return }
        let api = api
        syncTasks.append(Task { [weak self] in
            let updates = await api.lovelaceUpdates()
            do {
                for try await urlPath in updates {
                    // Legacy events for the default dashboard carry no url_path.
                    self?.scheduleReload(urlPath ?? "lovelace")
                }
            } catch {
                HALog.dashboard.error("lovelace_updated subscription ended: \(error.localizedDescription, privacy: .public)")
            }
        })
        syncTasks.append(Task { [weak self] in
            let updates = await api.panelUpdates()
            do {
                for try await _ in updates { await self?.refreshDashboards() }
            } catch {
                HALog.dashboard.error("panels_updated subscription ended: \(error.localizedDescription, privacy: .public)")
            }
        })
        syncTasks.append(Task { [weak self] in
            for await _ in await api.reconnections() {
                await self?.resynchronize()
            }
        })
    }

    public func stopSynchronization() {
        syncTasks.forEach { $0.cancel() }
        syncTasks.removeAll()
        pendingReloads.values.forEach { $0.cancel() }
        pendingReloads.removeAll()
    }

    // MARK: - Internals

    /// The strategy config the frontend's built-in panel generates its views from
    /// (ha-panel-home / -light / -climate / -security / -maintenance).
    private func panelConfig(_ panel: String) async throws -> JSONValue {
        switch panel {
        case "home":
            async let home = api.fetchSystemData(key: "home")
            async let security = api.fetchSystemData(key: "security")
            let homeData: JSONValue? = (try? await home) ?? nil
            let securityData: JSONValue? = (try? await security) ?? nil
            var strategy: [String: JSONValue] = ["type": "home", "home_panel": true]
            if let alerts = securityData?["alert_entities"] { strategy["alert_entities"] = alerts }
            for key in ["favorite_entities", "hide_welcome_message", "hide_suggested_entities", "shortcuts"] {
                if let value = homeData?[key] { strategy[key] = value }
            }
            return ["strategy": .object(strategy)]
        case "security":
            let data: JSONValue? = (try? await api.fetchSystemData(key: "security")) ?? nil
            var strategy: [String: JSONValue] = ["type": "security"]
            for key in ["alert_entities", "favorite_entities"] { if let value = data?[key] { strategy[key] = value } }
            return ["views": [["strategy": .object(strategy)]]]
        default:
            return ["views": [["strategy": ["type": .string(panel)]]]]
        }
    }

    /// Reloads the list and every dashboard that has been opened.
    func resynchronize() async {
        await refreshDashboards()
        for urlPath in documents.keys { scheduleReload(urlPath) }
    }

    /// Only dashboards that were opened are reloaded; the rest load lazily when shown.
    func scheduleReload(_ urlPath: String) {
        guard documents[urlPath] != nil else { return }
        pendingReloads[urlPath]?.cancel()
        let delay = debounce
        pendingReloads[urlPath] = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.load(urlPath)
            self?.pendingReloads[urlPath] = nil
        }
    }

    private func fetchConfig(urlPath: String, force: Bool) async throws -> JSONValue {
        if dashboards.first(where: { $0.urlPath == urlPath })?.mode == .panel {
            return try await panelConfig(urlPath)
        }
        if dashboards.first(where: { $0.urlPath == urlPath })?.mode == .energy {
            let prefs: EnergyPreferences
            do {
                prefs = EnergyPreferences(json: try await api.fetchEnergyPreferences())
            } catch HAError.server(code: "not_found", message: _) {
                prefs = .empty
            }
            return EnergyStrategy.config(prefs)
        }
        do {
            return try await api.fetchConfig(urlPath: urlPath, force: force)
        } catch HAError.server(let code, _) where code == "config_not_found" {
            guard urlPath == "lovelace" else { throw HAError.server(code: code, message: String(localized: "Dashboard nicht gefunden")) }
            // Older cores keep the default dashboard under `None`; an unconfigured default
            // dashboard is auto-generated by the `original-states` strategy in the frontend.
            do {
                return try await api.fetchConfig(urlPath: nil, force: force)
            } catch HAError.server(let code, _) where code == "config_not_found" {
                return DashboardParser.originalStatesStrategy.raw
            }
        }
    }
}
