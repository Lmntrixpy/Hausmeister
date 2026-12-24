import Foundation
import HACore
import Testing
@testable import HADashboard

/// Scriptable `DashboardAPI` with controllable event streams.
final class MockDashboardAPI: DashboardAPI, @unchecked Sendable {
    private let lock = NSLock()
    private var configs: [String?: Result<JSONValue, HAError>] = [:]
    private var _fetches: [String?] = []
    private var lovelaceContinuation: AsyncThrowingStream<String?, Error>.Continuation?
    private var reconnectContinuation: AsyncStream<Void>.Continuation?
    var panels: JSONValue = [:]
    var panelsError: HAError?
    var defaultPanel: String?

    var fetches: [String?] { lock.withLock { _fetches } }

    func setConfig(_ urlPath: String?, _ result: Result<JSONValue, HAError>) {
        lock.withLock { configs[urlPath] = result }
    }

    func emitLovelaceUpdated(_ urlPath: String?) { lock.withLock { lovelaceContinuation }?.yield(urlPath) }
    func emitReconnect() { lock.withLock { reconnectContinuation }?.yield() }
    var isSubscribed: Bool { lock.withLock { lovelaceContinuation != nil && reconnectContinuation != nil } }

    func fetchPanels() async throws -> JSONValue {
        if let panelsError { throw panelsError }
        return panels
    }
    func fetchDefaultPanel() async throws -> String? { defaultPanel }
    func fetchDashboardList() async throws -> JSONValue { [] }

    func fetchConfig(urlPath: String?, force: Bool) async throws -> JSONValue {
        let result = lock.withLock { () -> Result<JSONValue, HAError>? in
            _fetches.append(urlPath)
            return configs[urlPath]
        }
        guard let result else { throw HAError.server(code: "config_not_found", message: "") }
        return try result.get()
    }

    func lovelaceUpdates() async -> AsyncThrowingStream<String?, Error> {
        let (stream, continuation) = AsyncThrowingStream<String?, Error>.makeStream()
        lock.withLock { lovelaceContinuation = continuation }
        return stream
    }

    func panelUpdates() async -> AsyncThrowingStream<Void, Error> {
        AsyncThrowingStream { _ in }
    }

    func reconnections() async -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        lock.withLock { reconnectContinuation = continuation }
        return stream
    }
}

func eventually(timeout: Duration = .seconds(3), _ condition: @escaping @MainActor () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}

@MainActor
@Suite("Dashboard repository")
struct RepositoryTests {
    let v1: JSONValue = ["views": [["path": "home", "cards": [["type": "tile", "entity": "light.a"]]]]]
    let v2: JSONValue = ["views": [["path": "home", "cards": [["type": "tile", "entity": "light.a"], ["type": "tile", "entity": "light.b"]]]]]

    @Test func loadsAndParsesDashboard() async {
        let api = MockDashboardAPI()
        api.setConfig("lovelace", .success(v1))
        let repository = DashboardRepository(api: api)
        await repository.load("lovelace")
        let document = repository.document(for: "lovelace")
        #expect(document.config?.views.first?.cards.first?.entity == "light.a")
        #expect(document.revision == 1)
        #expect(document.error == nil)
    }

    @Test func fallsBackToLegacyDefaultAndStrategy() async {
        let api = MockDashboardAPI()
        api.setConfig(nil, .success(v1))
        let repository = DashboardRepository(api: api)
        await repository.load("lovelace")
        #expect(api.fetches == ["lovelace", nil])
        #expect(repository.document(for: "lovelace").config?.views.count == 1)

        let empty = MockDashboardAPI()
        let other = DashboardRepository(api: empty)
        await other.load("lovelace")
        #expect(other.document(for: "lovelace").config?.content == .strategy(type: "original-states", options: ["type": "original-states"]))
    }

    @Test func failedReloadKeepsLastGoodConfig() async {
        let api = MockDashboardAPI()
        api.setConfig("lovelace", .success(v1))
        let repository = DashboardRepository(api: api)
        await repository.load("lovelace")
        api.setConfig("lovelace", .failure(.connectionLost))
        await repository.load("lovelace")
        let document = repository.document(for: "lovelace")
        #expect(document.config != nil)
        #expect(document.error != nil)
    }

    @Test func reloadsOnLovelaceUpdatedWithDebounce() async {
        let api = MockDashboardAPI()
        api.setConfig("lovelace", .success(v1))
        let repository = DashboardRepository(api: api, debounce: .milliseconds(50))
        await repository.load("lovelace")
        repository.startSynchronization()
        #expect(await eventually { api.isSubscribed })

        api.setConfig("lovelace", .success(v2))
        // A burst of events (the editor saves several times) results in a single fetch.
        api.emitLovelaceUpdated("lovelace")
        api.emitLovelaceUpdated("lovelace")
        api.emitLovelaceUpdated("lovelace")
        let document = repository.document(for: "lovelace")
        #expect(await eventually { document.revision == 2 })
        #expect(document.config?.views.first?.cards.count == 2)
        #expect(document.lastDiff?.changedViews == [StableID("view:home")])
        try? await Task.sleep(for: .milliseconds(150))
        #expect(api.fetches.count == 2)

        // Events for dashboards that were never opened do not trigger fetches.
        api.emitLovelaceUpdated("dashboard-other")
        try? await Task.sleep(for: .milliseconds(150))
        #expect(api.fetches.count == 2)
        repository.stopSynchronization()
    }

    @Test func identicalReloadDoesNotChangeRevision() async {
        let api = MockDashboardAPI()
        api.setConfig("lovelace", .success(v1))
        let repository = DashboardRepository(api: api)
        await repository.load("lovelace")
        await repository.load("lovelace")
        #expect(repository.document(for: "lovelace").revision == 1)
    }

    @Test func reconnectResynchronizesOpenDashboards() async {
        let api = MockDashboardAPI()
        api.panels = ["lovelace": ["component_name": "lovelace", "url_path": "lovelace", "config": ["mode": "storage"]]]
        api.setConfig("lovelace", .success(v1))
        let repository = DashboardRepository(api: api, debounce: .milliseconds(10))
        await repository.load("lovelace")
        repository.startSynchronization()
        #expect(await eventually { api.isSubscribed })
        api.setConfig("lovelace", .success(v2))
        api.emitReconnect()
        #expect(await eventually { repository.document(for: "lovelace").revision == 2 })
        #expect(repository.dashboards.map(\.urlPath) == ["lovelace"])
        repository.stopSynchronization()
    }

    @Test func servesCachedConfigWhileOffline() async {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = FileDashboardCache(namespace: "test", baseDirectory: directory)

        let api = MockDashboardAPI()
        api.setConfig("lovelace", .success(v1))
        await DashboardRepository(api: api, cache: cache).load("lovelace")

        let offline = MockDashboardAPI()
        offline.setConfig("lovelace", .failure(.notConnected))
        let repository = DashboardRepository(api: offline, cache: cache)
        let document = repository.document(for: "lovelace")
        #expect(document.isStale)
        #expect(document.config?.views.first?.cards.first?.entity == "light.a")
    }

    @Test func dashboardListSurvivesOfflineStart() async {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = FileDashboardCache(namespace: "test", baseDirectory: directory)

        let api = MockDashboardAPI()
        api.panels = [
            "lovelace": ["component_name": "lovelace", "url_path": "lovelace", "config": ["mode": "storage"]],
            "zimmer-haus": ["component_name": "lovelace", "url_path": "zimmer-haus", "title": "Haus", "config": ["mode": "storage"]],
        ]
        api.defaultPanel = "zimmer-haus"
        let online = DashboardRepository(api: api, cache: cache)
        await online.refreshDashboards()
        #expect(online.serverDefaultPanel == "zimmer-haus")
        #expect(!online.isListStale)

        // Next launch without a connection: the list and HA's default come from the cache.
        let offline = MockDashboardAPI()
        offline.panelsError = .notConnected
        let repository = DashboardRepository(api: offline, cache: cache)
        #expect(repository.isListStale)
        #expect(Set(repository.dashboards.map(\.urlPath)) == ["lovelace", "zimmer-haus"])
        #expect(repository.startDashboard(preferred: nil) == "zimmer-haus")
        await repository.refreshDashboards()
        #expect(repository.dashboards.count == 2)
        #expect(repository.listError != nil)
        #expect(repository.isListStale)
    }
}

@Suite("Start dashboard")
struct StartDashboardTests {
    private let dashboards = [
        DashboardSummary(urlPath: "lovelace", title: "Übersicht", icon: nil, mode: .storage, requireAdmin: false, showInSidebar: true),
        DashboardSummary(urlPath: "zimmer-haus", title: "Haus", icon: nil, mode: .storage, requireAdmin: false, showInSidebar: true),
        DashboardSummary(urlPath: "status-home", title: "Status", icon: nil, mode: .storage, requireAdmin: false, showInSidebar: false),
    ]

    @Test func order() {
        // App choice > HA default > overview > first.
        #expect(DashboardRepository.startDashboard(preferred: "status-home", serverDefault: "zimmer-haus", dashboards: dashboards) == "status-home")
        #expect(DashboardRepository.startDashboard(preferred: nil, serverDefault: "zimmer-haus", dashboards: dashboards) == "zimmer-haus")
        #expect(DashboardRepository.startDashboard(preferred: nil, serverDefault: nil, dashboards: dashboards) == "lovelace")
        // Deleted choices and panels the app can't show (HA's new "home" panel) are skipped.
        #expect(DashboardRepository.startDashboard(preferred: "gone", serverDefault: "home", dashboards: dashboards) == "lovelace")
        #expect(DashboardRepository.startDashboard(preferred: nil, serverDefault: nil, dashboards: Array(dashboards.dropFirst())) == "zimmer-haus")
        #expect(DashboardRepository.startDashboard(preferred: nil, serverDefault: nil, dashboards: []) == nil)
    }
}
