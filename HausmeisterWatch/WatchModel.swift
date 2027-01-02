import Foundation
import HACore
import HADashboard
import Observation
import WatchConnectivity
import WatchKit
import WidgetKit

/// State of the watch app: homes and sign-ins received from the iPhone, the entity catalogue
/// (names, icons, state texts) and the live states it fetched itself. Shows one home at a
/// time; the others can be opened here too, without the iPhone.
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

    /// The home on screen.
    private(set) var server: HAServerConfiguration?
    private(set) var homes: [HAServerConfiguration]
    private(set) var hasCredentials: Bool
    private(set) var favorites: [String]
    private(set) var catalog: HAWidgetCatalog
    private(set) var states: [String: HAEntityState] = [:]
    private(set) var status: Status = .loading
    private(set) var busy: Set<String> = []
    struct AssistMessage: Identifiable, Equatable {
        let id = UUID()
        let isUser: Bool
        var text: String
        var isError = false
    }

    /// The conversation with Assist in the home on screen.
    private(set) var assistMessages: [AssistMessage] = []
    private(set) var isAssistResponding = false
    @ObservationIgnored private var assistConversationID: String?
    @ObservationIgnored private var assistTask: Task<Void, Never>?
    /// Last failed action, shown as an alert.
    var actionError: String?

    @ObservationIgnored private var session: HAExtensionSession?
    @ObservationIgnored private let serverStore = HAServerStore()
    @ObservationIgnored private let credentialStore = CredentialStore()
    @ObservationIgnored private let accessStore = HAServerAccessStore()
    @ObservationIgnored private var requestedCatalog = false
    @ObservationIgnored private var catalogRetry: Task<Void, Never>?

    /// The home last open on the iPhone, to notice when it switches.
    private static let phoneHomeKey = "Hausmeister.watch.phoneHome"

    override init() {
        let server = HAServerStore().load()
        let credentials = CredentialStore()
        self.server = server
        hasCredentials = server.flatMap { try? credentials.load(serverID: $0.id) } != nil
        let homes = HAServerStore().homes()
        self.homes = homes
        if let first = homes.first { HAWidgetCatalogStore(serverID: first.id).adoptLegacyFile() }
        favorites = server.map { HAWatchFavorites.load(home: $0.id) } ?? []
        catalog = server.flatMap { HAWidgetCatalogStore(serverID: $0.id).load() } ?? .empty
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
        let previous = server
        let defaults = HASharedContainer.defaults
        let show = context.homeToShow(current: previous?.id, lastActiveID: defaults.string(forKey: Self.phoneHomeKey).flatMap(UUID.init(uuidString:)))
        defaults.set(context.activeID?.uuidString, forKey: Self.phoneHomeKey)

        // Homes the iPhone signed out of (or that the demo replaces): forget everything.
        for old in serverStore.homes() where !context.homes.contains(where: { $0.id == old.id }) {
            try? credentialStore.delete(serverID: old.id)
            try? accessStore.save(nil, serverID: old.id)
            HAWidgetCatalogStore(serverID: old.id).delete()
            HAWatchFavorites.save(nil, home: old.id)
            changed = true
        }
        for home in context.homes {
            let stored = try? credentialStore.load(serverID: home.id)
            if let new = HAWatchContext.credentialsToStore(incoming: home.credentials, stored: stored) {
                try? credentialStore.save(new, serverID: home.id)
                if home.id == previous?.id { session = nil }
                changed = true
            }
            if home.access != (try? accessStore.load(serverID: home.id)) {
                try? accessStore.save(home.access, serverID: home.id)
                changed = true
            }
            if HAWatchFavorites.save(home.favorites, home: home.id) {
                changed = true
                // Favourites are what the watch face editor suggests for complications.
                WidgetCenter.shared.invalidateConfigurationRecommendations()
            }
        }
        let servers = context.homes.map(\.server)
        if serverStore.homes() != servers {
            serverStore.replace(with: servers)
            changed = true
        }
        HAServerAccessRegistry.shared.reload()
        homes = servers
        if let show { serverStore.activate(show) }
        if servers.isEmpty { serverStore.clear() }

        if previous?.id != show {
            if show == HAServerConfiguration.demo.id { Task { await DemoServer.shared.reset() } }
            showActiveHome()
            changed = true
        } else {
            if server != serverStore.load() {
                server = serverStore.load()
                session = nil
            }
            favorites = server.map { HAWatchFavorites.load(home: $0.id) } ?? []
            hasCredentials = server.flatMap { try? credentialStore.load(serverID: $0.id) } != nil
        }
        if changed { WidgetCenter.shared.reloadAllTimelines() }
        requestCatalogIfNeeded()
    }

    /// Opens another home, chosen on the watch. Stays until the iPhone switches homes.
    func open(home id: UUID) {
        guard id != server?.id, homes.contains(where: { $0.id == id }) else { return }
        serverStore.activate(id)
        showActiveHome()
        WidgetCenter.shared.invalidateConfigurationRecommendations()
        WidgetCenter.shared.reloadAllTimelines()
        requestCatalogIfNeeded()
    }

    /// Loads the active home; nothing of the previous one stays on screen.
    private func showActiveHome() {
        server = serverStore.load()
        session = nil
        states = [:]
        busy = []
        resetAssist()
        status = .loading
        hasCredentials = server.flatMap { try? credentialStore.load(serverID: $0.id) } != nil
        favorites = server.map { HAWatchFavorites.load(home: $0.id) } ?? []
        catalog = server.flatMap { HAWidgetCatalogStore(serverID: $0.id).load() } ?? .empty
        requestedCatalog = false
        if server != nil, catalog.entities.isEmpty { requestCatalogUntilReceived() }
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
        let missing = catalog.entities.isEmpty ? server?.id : nil
        if let missing { message[HAWatchMessage.catalogData] = missing.uuidString }
        WCSession.default.sendMessage(message, replyHandler: contextReplyHandler(catalogOf: missing), errorHandler: nil)
    }

    /// Built outside the main actor: WatchConnectivity calls it on its own queue.
    private nonisolated func contextReplyHandler(catalogOf home: UUID?) -> @Sendable ([String: Any]) -> Void {
        { [weak self] reply in
            guard let context = HAWatchContext(dictionary: reply) else { return }
            let catalog = (reply[HAWatchMessage.catalogData] as? Data).flatMap(HAWatchMessage.decompressCatalog)
            Task { @MainActor in
                self?.apply(context)
                if let catalog, let home { self?.receiveCatalog(catalog, home: home) }
            }
        }
    }

    func receiveCatalog(_ catalog: HAWidgetCatalog, home: UUID) {
        guard homes.contains(where: { $0.id == home }) else { return }
        if home == server?.id, self.catalog != catalog { self.catalog = catalog }
        guard HAWidgetCatalogStore(serverID: home).save(catalog) else { return }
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
        let home = server?.id
        do {
            let fetched = try await currentSession().states(ids)
            // Another home was opened meanwhile.
            guard home == server?.id else { return }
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

    // MARK: Assist

    /// Sends a sentence to the preferred assistant. It is never sent twice: it may have switched
    /// something already.
    func ask(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isAssistResponding else { return }
        assistMessages.append(AssistMessage(isUser: true, text: text))
        var answer = AssistMessage(isUser: false, text: "")
        assistMessages.append(answer)
        isAssistResponding = true
        assistTask = Task {
            do {
                let reply = try await currentSession().rest.converse(
                    text, agentID: catalog.assistAgentID, language: catalog.assistLanguage, conversationID: assistConversationID
                )
                guard !Task.isCancelled else { return }
                assistConversationID = reply.conversationID
                answer.text = reply.text.isEmpty ? String(localized: "Keine Antwort erhalten.") : reply.text
                answer.isError = reply.isError || reply.text.isEmpty
            } catch {
                guard !Task.isCancelled else { return }
                if case HAError.notAuthenticated = error { signInLost() }
                answer.text = error.localizedDescription
                answer.isError = true
            }
            if let index = assistMessages.firstIndex(where: { $0.id == answer.id }) { assistMessages[index] = answer }
            isAssistResponding = false
            WKInterfaceDevice.current().play(answer.isError ? .failure : .success)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// Starts a new conversation.
    func resetAssist() {
        assistTask?.cancel()
        assistMessages = []
        assistConversationID = nil
        isAssistResponding = false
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
        guard let home = (file.metadata?[HAWatchMessage.catalogFile] as? String).flatMap(UUID.init(uuidString:)),
              let data = try? Data(contentsOf: file.fileURL),
              let catalog = try? JSONDecoder().decode(HAWidgetCatalog.self, from: data)
        else { return }
        Task { @MainActor in self.receiveCatalog(catalog, home: home) }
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
