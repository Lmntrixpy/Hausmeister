import Foundation
import HACore
import HADashboard
import Observation
import WatchConnectivity
import WatchKit
import WidgetKit

/// State of the watch app: server and sign-in received from the iPhone, the entity catalogue
/// (names, icons, state texts) and the live states it fetched itself.
///
/// The watch talks to Home Assistant over REST only, like the widgets (`HAExtensionSession`):
/// watchOS does not allow WebSockets outside audio apps. Values are always fetched, never
/// remembered or simulated; offline the app shows "—".
@MainActor
@Observable
final class WatchModel: NSObject {
    enum Status: Equatable {
        case loading
        case ok
        case offline
        case notSignedIn
    }

    private(set) var server: HAServerConfiguration?
    private(set) var hasCredentials: Bool
    private(set) var favorites: [String]
    private(set) var catalog: HAWidgetCatalog
    private(set) var states: [String: HAEntityState] = [:]
    private(set) var status: Status = .loading
    private(set) var busy: Set<String> = []
    /// Last failed action, shown as an alert.
    var actionError: String?

    @ObservationIgnored private var session: HAExtensionSession?
    @ObservationIgnored private let serverStore = HAServerStore()
    @ObservationIgnored private let credentialStore = CredentialStore()
    @ObservationIgnored private let catalogStore = HAWidgetCatalogStore()
    @ObservationIgnored private var requestedCatalog = false
    @ObservationIgnored private var catalogRetry: Task<Void, Never>?

    static let favoritesKey = "Hausmeister.watchFavorites"

    /// Favourites live in the App Group so the complications can offer them. Version 1.6
    /// kept them in the standard defaults: moved once.
    private static func loadFavorites() -> [String] {
        let shared = HASharedContainer.defaults
        if let favorites = shared.stringArray(forKey: favoritesKey) { return favorites }
        guard let old = UserDefaults.standard.stringArray(forKey: favoritesKey) else { return [] }
        shared.set(old, forKey: favoritesKey)
        UserDefaults.standard.removeObject(forKey: favoritesKey)
        return old
    }

    override init() {
        let server = HAServerStore().load()
        let credentials = CredentialStore()
        self.server = server
        hasCredentials = server.flatMap { try? credentials.load(serverID: $0.id) } != nil
        favorites = Self.loadFavorites()
        catalog = HAWidgetCatalogStore().load() ?? .empty
        super.init()
    }

    var isSignedIn: Bool { server != nil && hasCredentials }

    // MARK: WatchConnectivity

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func apply(_ context: HAWatchContext) {
        var changed = false
        if let server = context.server, let credentials = context.credentials {
            let switched = self.server.map { $0.id != server.id } ?? false
            if switched, let old = self.server {
                try? credentialStore.delete(serverID: old.id)
                // Names, icons and states of the other home.
                states = [:]
                catalogStore.delete()
                catalog = .empty
                status = .loading
                if server.isDemo { Task { await DemoServer.shared.reset() } }
                requestCatalogUntilReceived()
            }
            let stored = try? credentialStore.load(serverID: server.id)
            if let new = HAWatchContext.credentialsToStore(incoming: credentials, stored: stored) {
                try? credentialStore.save(new, serverID: server.id)
                session = nil
                changed = true
            }
            if self.server != server {
                serverStore.save(server)
                self.server = server
                session = nil
                changed = true
            }
            hasCredentials = true
        } else {
            changed = server != nil
            if let old = server { try? credentialStore.delete(serverID: old.id) }
            serverStore.clear()
            catalogStore.delete()
            server = nil
            hasCredentials = false
            catalog = .empty
            states = [:]
            session = nil
        }
        if favorites != context.favorites {
            favorites = context.favorites
            changed = true
            HASharedContainer.defaults.set(context.favorites, forKey: Self.favoritesKey)
            // Favourites are what the watch face editor suggests for complications.
            WidgetCenter.shared.invalidateConfigurationRecommendations()
        }
        if changed { WidgetCenter.shared.reloadAllTimelines() }
        requestCatalogIfNeeded()
    }

    /// After a switch to another home (demo mode): the iPhone writes the new catalogue a
    /// moment after it sends the server.
    private func requestCatalogUntilReceived() {
        catalogRetry?.cancel()
        catalogRetry = Task { [weak self] in
            for _ in 0..<5 {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self, self.catalog.entities.isEmpty else { return }
                self.requestContextIfNeeded()
            }
        }
    }

    /// Asks the running iPhone app for the context directly, whenever this app comes up:
    /// the iPhone may have switched servers (demo mode) or may not know yet that this app is
    /// installed (it then sends no context on its own).
    func requestContextIfNeeded() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              WCSession.default.isReachable
        else { return }
        var message: [String: Any] = [HAWatchMessage.requestContext: true]
        if catalog.entities.isEmpty { message[HAWatchMessage.catalogData] = true }
        WCSession.default.sendMessage(message, replyHandler: contextReplyHandler(), errorHandler: nil)
    }

    /// Built outside the main actor: WatchConnectivity calls it on its own queue.
    private nonisolated func contextReplyHandler() -> @Sendable ([String: Any]) -> Void {
        { [weak self] reply in
            guard let context = HAWatchContext(dictionary: reply) else { return }
            let catalog = (reply[HAWatchMessage.catalogData] as? Data).flatMap(HAWatchMessage.decompressCatalog)
            Task { @MainActor in
                self?.apply(context)
                if let catalog { self?.receiveCatalog(catalog) }
            }
        }
    }

    func receiveCatalog(_ catalog: HAWidgetCatalog) {
        guard isSignedIn else { return }
        if self.catalog != catalog { self.catalog = catalog }
        guard catalogStore.save(catalog) else { return }
        WidgetCenter.shared.invalidateConfigurationRecommendations()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// The iPhone sends the catalogue when it changes; a freshly installed watch app asks
    /// for it once (queued until the iPhone app runs).
    private func requestCatalogIfNeeded() {
        guard isSignedIn, catalog.entities.isEmpty, !requestedCatalog,
              WCSession.isSupported(), WCSession.default.activationState == .activated
        else { return }
        requestedCatalog = true
        WCSession.default.transferUserInfo([HAWatchMessage.requestCatalog: true])
    }

    // MARK: Home Assistant

    private func currentSession() async throws -> HAExtensionSession {
        if let session { return session }
        let session = try await HAExtensionSession.current(serverStore: serverStore, credentialStore: credentialStore)
        self.session = session
        return session
    }

    /// Fetches the states of `ids` (one request each, or all states for more than 25).
    func refresh(_ ids: [String]) async {
        guard isSignedIn, !ids.isEmpty else { return }
        do {
            let fetched = try await currentSession().states(ids)
            for (id, state) in fetched where states[id] != state { states[id] = state }
            status = .ok
        } catch HAError.notAuthenticated, HAError.reauthenticationRequired {
            signInLost()
        } catch is CancellationError {
        } catch {
            if (error as? URLError)?.code == .cancelled { return }
            status = .offline
        }
    }

    /// Credentials missing or rejected: wait for the iPhone to send new ones.
    private func signInLost() {
        session = nil
        hasCredentials = server.flatMap { try? credentialStore.load(serverID: $0.id) } != nil
        status = .notSignedIn
    }

    func perform(_ call: HAServiceCall, for entityID: String) async {
        busy.insert(entityID)
        defer { busy.remove(entityID) }
        do {
            let changed = try await currentSession().rest.callService(call)
            for state in changed where state.entityID == entityID { states[entityID] = state }
            WKInterfaceDevice.current().play(.click)
            // Like the widgets: give Home Assistant a moment to report the new state.
            try? await Task.sleep(for: .milliseconds(600))
            await refresh([entityID])
            WidgetCenter.shared.reloadAllTimelines()
            if #available(watchOS 26.0, *) { ControlCenter.shared.reloadAllControls() }
        } catch HAError.notAuthenticated, HAError.reauthenticationRequired {
            signInLost()
            WKInterfaceDevice.current().play(.failure)
        } catch {
            actionError = error.localizedDescription
            WKInterfaceDevice.current().play(.failure)
        }
    }

    /// Tap on a row: run scripts and scenes, switch what can be switched. nil means the
    /// row opens the details instead.
    func primaryAction(_ entityID: String) -> HAServiceCall? {
        switch WatchEntity.kind(of: entityID) {
        case .runnable: IntentActions.run(entityID)
        case .switchable: IntentActions.toggle(entityID, currentState: states[entityID]?.state)
        case .display: nil
        }
    }

    // MARK: Presentation

    func entity(_ id: String) -> WatchEntity {
        WatchEntity(id: id, state: states[id], catalog: catalog, isBusy: busy.contains(id))
    }

    /// Catalogue entities grouped by area (no area last), each sorted by name.
    var areas: [(name: String?, entities: [HAWidgetCatalog.Entity])] {
        let grouped = Dictionary(grouping: catalog.entities(domains: nil)) { $0.area }
        return grouped.keys.sorted { a, b in
            switch (a, b) {
            case (nil, _): false
            case (_, nil): true
            case let (a?, b?): a.localizedStandardCompare(b) == .orderedAscending
            }
        }.map { ($0, grouped[$0] ?? []) }
    }

    var runnables: [HAWidgetCatalog.Entity] {
        catalog.entities(domains: ["scene", "script"])
    }
}

extension WatchModel: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
        let context = HAWatchContext(dictionary: session.receivedApplicationContext)
        Task { @MainActor in
            if let context { self.apply(context) } else { self.requestCatalogIfNeeded() }
            self.requestContextIfNeeded()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.requestContextIfNeeded() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let context = HAWatchContext(dictionary: applicationContext) else { return }
        Task { @MainActor in self.apply(context) }
    }

    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // The file is deleted when this method returns: read it right away.
        guard file.metadata?[HAWatchMessage.catalogFile] != nil,
              let data = try? Data(contentsOf: file.fileURL),
              let catalog = try? JSONDecoder().decode(HAWidgetCatalog.self, from: data)
        else { return }
        Task { @MainActor in self.receiveCatalog(catalog) }
    }
}

/// One entity as a watch row or detail header shows it.
struct WatchEntity: Identifiable {
    enum Kind { case switchable, runnable, display }

    let id: String
    let state: HAEntityState?
    let name: String
    let symbol: String
    let stateText: String
    let isActive: Bool
    let isBusy: Bool

    init(id: String, state: HAEntityState?, catalog: HAWidgetCatalog, isBusy: Bool) {
        let entry = catalog.entity(id)
        self.id = id
        self.state = state
        name = entry?.name ?? state?.friendlyName ?? id
        symbol = EntityIcon.symbol(icon: entry?.icon, state: state, entityID: id)
        stateText = state.map { catalog.stateTranslations.displayState($0, precision: entry?.precision) } ?? "—"
        isActive = HAEntityState.isActive(state) && !WatchEntity.neutralDomains.contains(HAEntityID.domain(of: id))
        self.isBusy = isBusy
    }

    /// Domains `isActive` always counts as on (values, not switches): never tinted.
    static let neutralDomains: Set<String> = ["sensor", "weather", "sun", "number", "input_number", "input_select", "select",
                                              "input_text", "text", "event", "button", "input_button", "scene"]

    var domain: String { HAEntityID.domain(of: id) }
    var isAvailable: Bool { state.map { !$0.isUnavailable } ?? false }

    /// The widgets' rule (only domains where a tap clearly means "switch"), without locks:
    /// on the wrist a stray tap is easy, so unlocking takes the explicit button in the details.
    static let tapToggleDomains: Set<String> = ["light", "switch", "input_boolean", "fan", "cover", "valve", "siren", "humidifier", "group", "automation"]

    static func kind(of entityID: String) -> Kind {
        let domain = HAEntityID.domain(of: entityID)
        if domain == "automation" || tapToggleDomains.contains(domain) { return .switchable }
        if IntentActions.runnableDomains.contains(domain) { return .runnable }
        return .display
    }
}
