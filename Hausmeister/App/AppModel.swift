import Foundation
import HACore
import HADashboard
import HARendering
import HATerminal
import Observation

/// Composition root: creates and owns the per-server object graph and decides whether
/// onboarding or the main UI is shown. Of several homes only the open one has a session.
@MainActor
@Observable
final class AppModel {
    /// Everything that belongs to one signed-in server.
    @MainActor
    final class Session: Identifiable {
        let client: HomeAssistantClient
        let dashboards: DashboardRepository
        let liveActivities: LiveActivityController
        /// SSH shell; kept for the session, so leaving the screen keeps the connection.
        let terminal = TerminalController()
        /// Conversation with Assist; kept for the session.
        let assist: AssistChat

        nonisolated var id: UUID { serverID }
        let serverID: UUID

        init(server: HAServerConfiguration, dependencies: HomeAssistantClient.Dependencies) {
            serverID = server.id
            client = HomeAssistantClient(server: server, dependencies: dependencies)
            dashboards = DashboardRepository(
                api: LiveDashboardAPI(connection: client.connection),
                cache: FileDashboardCache(namespace: server.id.uuidString)
            )
            dashboards.localSidebar = SidebarPreferences.load(serverID: server.id)
            liveActivities = LiveActivityController(client: client)
            assist = AssistChat(client: client, audio: AssistAudioEngine())
        }

        func start() {
            client.start()
            dashboards.startSynchronization()
            // Local push: notifications over this connection while the app runs.
            MobileAppService.shared.attach(client.connection, server: client.server)
            // Apple Watch: servers and sign-ins for its own REST access.
            WatchSync.shared.update()
        }

        func stop() {
            assist.stop()
            dashboards.stopSynchronization()
            client.stop()
            terminal.session.disconnect()
            MobileAppService.shared.detach()
        }
    }

    enum Phase {
        case onboarding(existing: HAServerConfiguration?)
        case signedIn(Session)
    }

    /// The app's model, for App Intents that run in the app.
    private(set) static weak var current: AppModel?

    private(set) var phase: Phase
    /// The user's homes, in the order they were added (without the demo).
    private(set) var homes: [HAServerConfiguration]
    let dependencies: HomeAssistantClient.Dependencies
    private let serverStore: HAServerStore
    private let accessStore = HAServerAccessStore()
    /// The keychain can't be observed: counts the changes for views that show `access(of:)`.
    private var accessChanges = 0
    private let networkMonitor = NetworkMonitor()

    init(dependencies: HomeAssistantClient.Dependencies = .init(), serverStore: HAServerStore = HAServerStore()) {
        self.dependencies = dependencies
        self.serverStore = serverStore
        Self.adoptSingleHome(serverStore)
        homes = serverStore.homes()
        phase = .onboarding(existing: serverStore.load())
        Self.current = self
        openStoredServer()
        CloudSync.shared.onPull = { [weak self] in self?.applyPulled($0) }
        networkMonitor.start { [weak self] in
            Task { @MainActor in self?.session?.client.resume() }
        }
    }

    var session: Session? {
        if case .signedIn(let session) = phase { return session }
        return nil
    }

    /// The home on screen, also when it only shows its login.
    var openHomeID: UUID? {
        switch phase {
        case .signedIn(let session): session.serverID
        case .onboarding(let existing): existing?.id
        }
    }

    /// Up to version 2.6 there was one home; its catalogue and push server had no id.
    static func adoptSingleHome(_ store: HAServerStore = HAServerStore()) {
        guard let first = store.homes().first else { return }
        HAWidgetCatalogStore(serverID: first.id).adoptLegacyFile()
        MobileAppPreferences.adoptSingleHomeValues(home: first.id)
    }

    // MARK: - Homes

    /// Shows another of the user's homes. Also leaves the demo.
    /// - Parameter byFocus: a focus filter does it, and undoes it when the focus ends.
    func open(home id: UUID, byFocus: Bool = false) {
        guard id != openHomeID, homes.contains(where: { $0.id == id }) else { return }
        if !byFocus { FocusController.shared.homeChosen() }
        serverStore.activate(id)
        guard !serverStore.isDemoActive else { return switchServer(demo: false) }
        session?.stop()
        openStoredServer()
        WidgetSync.homeChanged()
    }

    /// Takes over the name set in Home Assistant, so homes can be told apart while closed.
    func rename(home id: UUID, to name: String) {
        guard !name.isEmpty, var server = serverStore.home(id), server.name != name else { return }
        server.name = name
        serverStore.save(server)
        homes = serverStore.homes()
        WatchSync.shared.update()
    }

    private func hasCredentials(_ server: HAServerConfiguration) -> Bool {
        (try? dependencies.credentialStore.load(serverID: server.id)) != nil
    }

    // MARK: - Demo

    /// The app shows the simulated home instead of the user's own server.
    var isDemo: Bool { session?.client.server.isDemo ?? false }

    /// The user's own server while the demo runs, i.e. what leaving the demo returns to.
    var homeServer: HAServerConfiguration? { serverStore.loadHome() }

    /// Opens the demo home as a second server. The user's own server stays signed in.
    func startDemo() {
        guard !isDemo else { return }
        switchServer(demo: true)
    }

    /// Back to the user's own server, or to the login when there is none.
    func endDemo() {
        guard isDemo else { return }
        switchServer(demo: false)
    }

    private func switchServer(demo: Bool) {
        session?.stop()
        serverStore.setDemoActive(demo)
        HAWidgetCatalogStore(serverID: HAServerConfiguration.demo.id).delete()
        LiveActivityController.endAll()
        WidgetSync.homeChanged()
        Task {
            // Every demo starts from the original home.
            await DemoServer.shared.reset()
            if let server = serverStore.load() { MobileAppService.shared.signedIn(home: server.id) }
            openStoredServer()
            if session == nil { WatchSync.shared.update() }
        }
    }

    // MARK: - Access proxy

    /// Client certificate and headers of a home.
    func access(of server: HAServerConfiguration) -> HAServerAccess {
        _ = accessChanges
        return (try? accessStore.load(serverID: server.id)) ?? HAServerAccess()
    }

    func setAccess(_ access: HAServerAccess, for server: HAServerConfiguration) throws {
        try accessStore.save(access, serverID: server.id)
        accessChanged()
        CloudSync.shared.sync()
        WatchSync.shared.update()
        WidgetSync.reloadExtensions()
        if session?.serverID == server.id { session?.client.resume() }
    }

    private func accessChanged() {
        HAServerAccessRegistry.shared.reload()
        accessChanges += 1
    }

    /// Signs in to a new home, or again to a stored one, and opens it.
    /// - Parameter access: nil keeps what is stored.
    func completeLogin(server: HAServerConfiguration, credentials: HACredentials, access: HAServerAccess? = nil) throws {
        if let access { try accessStore.save(access, serverID: server.id) }
        try dependencies.credentialStore.save(credentials, serverID: server.id)
        serverStore.save(server)
        accessChanged()
        serverStore.activate(server.id)
        session?.stop()
        CloudSync.shared.addressEntered(server)
        // Before the session exists, so it starts with the settings from iCloud.
        CloudSync.shared.sync()
        homes = serverStore.homes()
        MobileAppService.shared.signedIn(home: server.id)
        openStoredServer()
        WidgetSync.homeChanged()
    }

    /// Credentials were rejected: keep the server, ask for a new login.
    func requireReauthentication() {
        guard let session else { return }
        session.stop()
        // Another device may have signed in again already.
        phase = .onboarding(existing: session.client.server)
        let login = CloudSync.shared.key("login", of: session.client.server)
        if CloudSync.shared.sync().contains(login) { openStoredServer() }
    }

    // MARK: - iCloud

    /// Connects to a home saved by another device.
    func join(_ home: CloudHome) throws {
        guard let credentials = CloudSync.shared.login(of: home.id) else { throw HAError.notAuthenticated }
        CloudSync.shared.join(home)
        try completeLogin(server: home.server, credentials: credentials)
    }

    /// Starts a session for the active home, or asks for its login when there is none.
    private func openStoredServer() {
        guard let server = serverStore.load(), hasCredentials(server) else {
            phase = .onboarding(existing: serverStore.load())
            return
        }
        let session = Session(server: server, dependencies: dependencies)
        phase = .signedIn(session)
        session.start()
    }

    private func applyPulled(_ keys: Set<String>) {
        homes = serverStore.homes()
        accessChanged()
        if keys.contains(where: { $0.hasSuffix(".pushServer") }) { MobileAppService.shared.settingsChanged() }
        // Also for homes that are not open.
        if keys.contains(where: { key in [".login", ".access", ".server", ".watchFavorites"].contains { key.hasSuffix($0) } }) {
            WatchSync.shared.update()
        }
        guard let session else { return }
        func pulled(_ name: String) -> Bool { keys.contains(CloudSync.shared.key(name, of: session.client.server)) }
        if pulled("login") || pulled("access") || pulled("server") {
            // A new session reads everything else as well.
            session.stop()
            openStoredServer()
            // Signed out on all devices.
            if self.session == nil { WidgetSync.homeRemoved(session.serverID) }
            return
        }
        if pulled("sidebar") { session.dashboards.localSidebar = SidebarPreferences.load(serverID: session.serverID) }
        if pulled("quickActions") { QuickActionManager.apply(serverID: session.serverID) }
    }

    /// Signs out of a home and removes it. If it was open, the next one opens, or the login.
    /// - Parameter everywhere: also ends the sign-in shared through iCloud. Otherwise the
    ///   token stays valid for the other devices.
    func signOut(_ server: HAServerConfiguration, everywhere: Bool = true) async {
        let isShared = CloudSync.shared.isLoginShared(server)
        let revoke = everywhere || !isShared
        let isOpen = openHomeID == server.id
        if let session, session.serverID == server.id {
            session.dashboards.stopSynchronization()
            session.terminal.session.disconnect()
            MobileAppService.shared.detach()
            await session.client.signOut(revoke: revoke)
        } else {
            await HAExtensionSession(server: server, credentialStore: dependencies.credentialStore, transport: dependencies.httpTransport)
                .auth.signOut(revoke: revoke)
        }
        if everywhere, isShared { CloudSync.shared.deleteLogin(server) }
        CloudSync.shared.signedOut(server)
        // The shell's password and key belong to this server.
        SSHSecrets(serverID: server.id).clear()
        serverStore.remove(server.id)
        try? accessStore.save(nil, serverID: server.id)
        accessChanged()
        homes = serverStore.homes()
        MobileAppService.shared.signedOut(home: server.id)
        WatchSync.shared.forget(home: server.id)
        WidgetSync.homeRemoved(server.id)
        if isOpen { openStoredServer() }
        WatchSync.shared.update()
    }

    func sceneBecameActive() {
        CloudSync.shared.sync()
        session?.client.resume()
        session?.liveActivities.reload()
        Task { await MobileAppService.shared.refresh(trigger: .foreground) }
    }
}
