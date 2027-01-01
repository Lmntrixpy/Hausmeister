import Foundation
import Observation

/// The connection to one Home Assistant server, as seen by the UI.
///
/// Composes `AuthenticationManager`, `ServerURLResolver`, `HARESTClient`,
/// `HAWebSocketConnection` and `EntityStore`, and keeps the store in sync:
/// - after every (re)connection: `get_config`, `auth/current_user`, `get_states` snapshot;
/// - continuously: `state_changed` events, applied per entity.
@MainActor
@Observable
public final class HomeAssistantClient {
    public struct Dependencies: Sendable {
        public var credentialStore: CredentialStore
        public var httpTransport: any HTTPTransport
        public var webSocketFactory: any WebSocketTransportFactory

        public init(
            credentialStore: CredentialStore = CredentialStore(),
            httpTransport: any HTTPTransport = URLSessionHTTPTransport(),
            webSocketFactory: any WebSocketTransportFactory = URLSessionWebSocketTransportFactory()
        ) {
            self.credentialStore = credentialStore
            self.httpTransport = httpTransport
            self.webSocketFactory = webSocketFactory
        }
    }

    public let server: HAServerConfiguration
    public let entities = EntityStore()

    public private(set) var connectionState: HAWebSocketConnection.State = .idle
    public private(set) var config: HAConfig?
    public private(set) var currentUser: HAUser?
    /// Set once the stored credentials became unusable; the UI should present the login.
    public private(set) var needsReauthentication = false
    /// Incremented after each successful (re)connection + resync. Other components
    /// (e.g. the dashboard repository) observe it to refresh their own data.
    public private(set) var connectionEpoch = 0
    public private(set) var lastSyncError: String?
    /// `get_services`: domain → available services. Used e.g. to decide how to toggle.
    public private(set) var services: [String: Set<String>] = [:]
    /// Input fields of the scripts that have some, by object id.
    public private(set) var scriptFields: [String: [HAScriptField]] = [:]
    /// Entity state translations in the user's language.
    public private(set) var translations: HATranslations = .empty
    /// Entity / device / area / floor / label registries (names, membership), refreshed on resync
    /// and when one of them changes on the server.
    public private(set) var registry: HARegistry = .empty
    /// Themes from `frontend/get_themes`, refreshed on `themes_updated`.
    public private(set) var themes: HAThemes = .empty
    /// The user's theme choice (frontend user data `theme`), live.
    public private(set) var themeSettings: HAThemeSettings?
    /// Home Assistant's persistent notifications, newest first, live.
    public private(set) var notifications: [HAPersistentNotification] = []

    @ObservationIgnored public let auth: AuthenticationManager
    @ObservationIgnored public let connection: HAWebSocketConnection
    @ObservationIgnored public let rest: HARESTClient
    @ObservationIgnored private let resolver: ServerURLResolver
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var registryTask: Task<Void, Never>?
    @ObservationIgnored private var registryRequest = 0

    public init(server: HAServerConfiguration, dependencies: Dependencies = Dependencies()) {
        self.server = server
        let resolver = ServerURLResolver(candidates: server.candidateURLs, transport: dependencies.httpTransport)
        let baseURL: @Sendable () async throws -> URL = { try await resolver.activeURL() }
        let auth = AuthenticationManager(
            serverID: server.id,
            credentialStore: dependencies.credentialStore,
            tokenEndpoint: TokenEndpoint(transport: dependencies.httpTransport),
            baseURL: baseURL
        )
        let token: @Sendable (Bool) async throws -> String = { force in try await auth.accessToken(forceRefresh: force) }
        self.resolver = resolver
        self.auth = auth
        self.rest = HARESTClient(transport: dependencies.httpTransport, baseURL: baseURL, accessToken: token)
        self.connection = HAWebSocketConnection(
            baseURL: baseURL,
            accessToken: token,
            connectionFailed: { await resolver.invalidate() },
            factory: dependencies.webSocketFactory
        )
    }

    // MARK: - Lifecycle

    public func start() {
        guard tasks.isEmpty else { return }
        needsReauthentication = false
        tasks.append(Task { [weak self] in await self?.observeConnectionState() })
        tasks.append(Task { [weak self] in await self?.observeAuthEvents() })
        tasks.append(Task { [weak self] in await self?.observeStateChanges() })
        tasks.append(Task { [weak self] in await self?.observeThemes() })
        tasks.append(Task { [weak self] in await self?.observeNotifications() })
        tasks.append(Task { [weak self] in await self?.observeRegistries() })
        Task { await connection.start() }
    }

    public func stop() {
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        syncTask?.cancel()
        registryTask?.cancel()
        Task { await connection.stop(finishSubscriptions: true) }
    }

    /// Call when the scene becomes active or the network path changes.
    public func resume() {
        Task {
            await resolver.invalidate()
            await connection.reconnectNow()
        }
    }

    public func signOut(revoke: Bool = true) async {
        stop()
        await auth.signOut(revoke: revoke)
        entities.reset()
    }

    // MARK: - Commands

    /// Executes a service call. Uses the WebSocket when connected, otherwise the REST API.
    /// The resulting state change arrives through `state_changed`; nothing is simulated locally.
    public func callService(_ call: HAServiceCall) async throws {
        if connectionState.isConnected {
            _ = try await connection.send(call.webSocketCommand)
        } else {
            try await rest.callService(call)
        }
    }

    /// Sends a raw WebSocket command (for APIs without a typed wrapper).
    public func send(_ command: [String: JSONValue]) async throws -> JSONValue {
        try await connection.send(command)
    }

    // MARK: - Synchronisation

    private func observeConnectionState() async {
        for await state in await connection.stateUpdates() {
            connectionState = state
            switch state {
            case .connected:
                syncTask?.cancel()
                syncTask = Task { await resync() }
            case .authenticationFailed:
                await auth.invalidateCredentials()
            default:
                break
            }
        }
    }

    private func observeAuthEvents() async {
        for await event in await auth.events() {
            switch event {
            case .reauthenticationRequired:
                needsReauthentication = true
                await connection.stop()
            }
        }
    }

    private func observeStateChanges() async {
        let stream = await connection.subscribeEvents("state_changed")
        // Decode off the main actor; apply on it.
        let changes = AsyncThrowingStream<HAStateChange, Error> { continuation in
            let task = Task.detached {
                do {
                    for try await event in stream {
                        if let change = HAStateChange(event: event) { continuation.yield(change) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        do {
            for try await change in changes { entities.apply(change) }
        } catch {
            HALog.entities.error("state_changed subscription ended: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Live-rendered Jinja template (`render_template` subscription), as used by markdown cards.
    /// Yields the rendered text each time an entity referenced by the template changes.
    public func renderTemplate(_ template: String, variables: [String: JSONValue] = [:]) -> AsyncThrowingStream<String, Error> {
        let connection = connection
        return AsyncThrowingStream { continuation in
            let task = Task {
                let stream = await connection.subscribe([
                    "type": "render_template",
                    "template": .string(template),
                    "variables": .object(variables),
                    "strict": false,
                    "report_errors": true,
                ])
                do {
                    for try await event in stream {
                        if let result = event["result"]?.stringCoerced {
                            continuation.yield(result)
                        } else if let error = event["error"]?.stringValue {
                            continuation.finish(throwing: HAError.server(code: "template_error", message: error))
                            return
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func loadTranslationsIfNeeded(fallbackLanguage: String?) async {
        // The frontend uses the user's language; the app uses the language iOS picked for the
        // app (de, en or fr, following the system), so HA's texts match the app's own.
        let language = Bundle.main.preferredLocalizations.first.map { String($0.prefix(2)) } ?? fallbackLanguage ?? "en"
        guard translations.language != language || translations == .empty else { return }
        do {
            async let titlesJSON = connection.send(["type": "frontend/get_translations", "language": .string(language), "category": "title"])
            let json = try await connection.send(["type": "frontend/get_translations", "language": .string(language), "category": "entity_component"])
            let titles = ((try? await titlesJSON)?["resources"]?.objectValue ?? [:]).compactMapValues(\.stringValue)
            translations = HATranslations(language: language, resources: ((json["resources"]?.objectValue ?? [:]).compactMapValues(\.stringValue))
                .merging(titles) { current, _ in current })
        } catch {
            HALog.entities.error("Loading translations failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func resync() async {
        do {
            async let configJSON = connection.send(["type": "get_config"])
            async let userJSON = connection.send(["type": "auth/current_user"])
            async let statesJSON = connection.send(["type": "get_states"], timeout: .seconds(60))
            async let servicesJSON = connection.send(["type": "get_services"])
            let (configValue, userValue, statesValue) = try await (configJSON, userJSON, statesJSON)
            if let servicesValue = try? await servicesJSON {
                let parsed = (servicesValue.objectValue ?? [:]).mapValues { Set(($0.objectValue ?? [:]).keys) }
                if parsed != services { services = parsed }
                let fields = HAScriptField.scripts(in: servicesValue)
                if fields != scriptFields { scriptFields = fields }
            }
            let states = await Task.detached { (statesValue.arrayValue ?? []).compactMap(HAEntityState.init(json:)) }.value
            guard !Task.isCancelled else { return }
            let newConfig = HAConfig(json: configValue)
            if newConfig != config { config = newConfig }
            let newUser = HAUser(json: userValue)
            if newUser != currentUser { currentUser = newUser }
            entities.replaceAll(with: states)
            await loadTranslationsIfNeeded(fallbackLanguage: newConfig.language)
            await loadRegistry()
            await loadThemes()
            lastSyncError = nil
            connectionEpoch += 1
        } catch {
            guard !Task.isCancelled else { return }
            lastSyncError = error.localizedDescription
            HALog.entities.error("Resync failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func loadThemes() async {
        guard let json = try? await connection.send(["type": "frontend/get_themes"]) else { return }
        let parsed = HAThemes(json: json)
        if parsed != themes { themes = parsed }
    }

    /// `themes_updated` (themes reloaded on the server) and the user's theme choice, which the
    /// frontend stores as user data and which `frontend/subscribe_user_data` pushes live.
    private func observeThemes() async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [weak self] in
                guard let stream = await self?.connection.subscribeEvents("themes_updated") else { return }
                do {
                    for try await _ in stream { await self?.loadThemes() }
                } catch {}
            }
            group.addTask { [weak self] in
                guard let stream = await self?.connection.subscribe(["type": "frontend/subscribe_user_data", "key": "theme"]) else { return }
                do {
                    for try await event in stream {
                        let settings = event["value"].flatMap { $0 == .null ? nil : HAThemeSettings(json: $0) }
                        await self?.applyThemeSettings(settings)
                    }
                } catch {}
            }
        }
    }

    private func observeNotifications() async {
        do {
            for try await message in await connection.subscribe(["type": "persistent_notification/subscribe"]) {
                let updated = HAPersistentNotification.apply(message, to: notifications)
                if updated != notifications { notifications = updated }
            }
        } catch {
            HALog.entities.error("Notification subscription ended: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func applyThemeSettings(_ settings: HAThemeSettings?) {
        if settings != themeSettings { themeSettings = settings }
    }

    /// Registry changes made elsewhere (names, areas, labels, …). Events come in bursts when an
    /// integration is set up, so they are collected before everything is loaded again.
    private func observeRegistries() async {
        await withTaskGroup(of: Void.self) { group in
            for registry in ["entity", "device", "area", "floor", "label"] {
                group.addTask { [weak self] in
                    guard let stream = await self?.connection.subscribeEvents("\(registry)_registry_updated") else { return }
                    do {
                        for try await _ in stream { await self?.scheduleRegistryReload() }
                    } catch {}
                }
            }
        }
    }

    private func scheduleRegistryReload() {
        registryTask?.cancel()
        registryTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            // Not cancelled by the next event: what is loaded by then is shown, and loaded again.
            Task { await self?.loadRegistry() }
        }
    }

    /// Loads the registries again, e.g. right after the app changed one.
    public func loadRegistry() async {
        registryRequest += 1
        let request = registryRequest
        do {
            async let entitiesJSON = connection.send(["type": "config/entity_registry/list_for_display"], timeout: .seconds(60))
            async let devicesJSON = connection.send(["type": "config/device_registry/list"], timeout: .seconds(60))
            async let areasJSON = connection.send(["type": "config/area_registry/list"])
            async let floorsJSON = connection.send(["type": "config/floor_registry/list"])
            async let labelsJSON = connection.send(["type": "config/label_registry/list"])
            let (e, d) = try await (entitiesJSON, devicesJSON)
            let a = (try? await areasJSON) ?? []
            let f = (try? await floorsJSON) ?? []
            let l = (try? await labelsJSON) ?? []
            let parsed = await Task.detached { HARegistry(entitiesForDisplay: e, devices: d, areas: a, floors: f, labels: l) }.value
            // A newer request has fresher data, whichever finishes first.
            guard request == registryRequest else { return }
            if parsed != registry { registry = parsed }
        } catch {
            HALog.entities.error("Loading registries failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

// MARK: - Data for cards

extension HomeAssistantClient {
    /// Translated, unit- and precision-aware state text (translations + registry display precision).
    public func displayState(_ state: HAEntityState) -> String {
        translations.displayState(state, precision: registry.entities[state.entityID]?.displayPrecision)
    }

    /// State history via `history/history_during_period` (compressed WebSocket format).
    public func history(entityIDs: [String], start: Date, end: Date? = nil) async throws -> [String: [HAHistoryPoint]] {
        var command: [String: JSONValue] = [
            "type": "history/history_during_period",
            "start_time": .string(HADate.format(start)),
            "entity_ids": .array(entityIDs.map(JSONValue.string)),
            "minimal_response": true,
            "no_attributes": true,
            "significant_changes_only": false,
        ]
        if let end { command["end_time"] = .string(HADate.format(end)) }
        let json = try await connection.send(command, timeout: .seconds(60))
        return await Task.detached { HAHistoryPoint.parseCompressed(json) }.value
    }

    /// Live forecast of a weather entity (`weather/subscribe_forecast`), `type` daily / hourly / twice_daily.
    public func subscribeForecast(entityID: String, type: String) -> AsyncThrowingStream<[JSONValue], Error> {
        let connection = connection
        return AsyncThrowingStream { continuation in
            let task = Task {
                let stream = await connection.subscribe([
                    "type": "weather/subscribe_forecast",
                    "entity_id": .string(entityID),
                    "forecast_type": .string(type),
                ])
                do {
                    for try await event in stream {
                        continuation.yield(event["forecast"]?.arrayValue ?? [])
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Calendar events in a time range (REST, there is no WebSocket command for it).
    public func calendarEvents(entityIDs: [String], start: Date, end: Date) async throws -> [HACalendarEvent] {
        try await withThrowingTaskGroup(of: [HACalendarEvent].self) { group in
            for id in entityIDs {
                let rest = rest
                group.addTask { try await rest.calendarEvents(entityID: id, start: start, end: end) }
            }
            var all: [HACalendarEvent] = []
            for try await events in group { all += events }
            return all.sorted { $0.start < $1.start }
        }
    }

    /// The server address currently in use (local or external), e.g. for the frontend runtime
    /// that renders custom cards.
    public func activeBaseURL() async throws -> URL {
        try await resolver.activeURL()
    }

    /// Absolute URL for a server-relative path such as an `entity_picture`
    /// (`/api/camera_proxy/…?token=…` – the token in the URL authorizes the request).
    public func absoluteURL(_ path: String) async -> URL? {
        if let url = URL(string: path), url.scheme != nil { return url }
        guard let base = try? await resolver.activeURL() else { return nil }
        return URL(string: path, relativeTo: base)?.absoluteURL
    }
}

extension HomeAssistantClient {
    public func fields(ofScript entityID: String) -> [HAScriptField] {
        scriptFields[HAEntityID.objectID(of: entityID)] ?? []
    }

    /// Scripts the frontend only runs once their fields are filled in (`hasRequiredScriptFields`).
    public func needsInput(_ entityID: String) -> Bool {
        HAEntityID.domain(of: entityID) == "script" && fields(ofScript: entityID).contains(where: \.isRequired)
    }
}
