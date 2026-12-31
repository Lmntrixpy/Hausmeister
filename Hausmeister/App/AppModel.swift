import Foundation
import HACore
import HADashboard
import HATerminal
import Observation

/// Composition root: creates and owns the per-server object graph and decides whether
/// onboarding or the main UI is shown.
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
        }

        func start() {
            client.start()
            dashboards.startSynchronization()
            // Local push: notifications over this connection while the app runs.
            MobileAppService.shared.attach(client.connection)
            // Apple Watch: server and sign-in for its own REST access.
            WatchSync.shared.signedIn(server: client.server)
        }

        func stop() {
            dashboards.stopSynchronization()
            client.stop()
            terminal.session.disconnect()
        }
    }

    enum Phase {
        case onboarding(existing: HAServerConfiguration?)
        case signedIn(Session)
    }

    private(set) var phase: Phase
    let dependencies: HomeAssistantClient.Dependencies
    private let serverStore: HAServerStore
    private let networkMonitor = NetworkMonitor()

    init(dependencies: HomeAssistantClient.Dependencies = .init(), serverStore: HAServerStore = HAServerStore()) {
        self.dependencies = dependencies
        self.serverStore = serverStore
        if let server = serverStore.load(), (try? dependencies.credentialStore.load(serverID: server.id)) != nil {
            let session = Session(server: server, dependencies: dependencies)
            phase = .signedIn(session)
            session.start()
        } else {
            phase = .onboarding(existing: serverStore.load())
        }
        networkMonitor.start { [weak self] in
            Task { @MainActor in self?.session?.client.resume() }
        }
    }

    var session: Session? {
        if case .signedIn(let session) = phase { return session }
        return nil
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
        // Widgets, Spotlight and Live Activities of the other server's entities.
        if demo { HAWidgetCatalogStore().setAside() }
        WidgetSync.signedOut()
        serverStore.setDemoActive(demo)
        if !demo {
            HAWidgetCatalogStore().restore()
            WidgetSync.reloadExtensions()
        }
        Task {
            // Every demo starts from the original home.
            await DemoServer.shared.reset()
            MobileAppService.shared.signedIn()
            if let server = serverStore.load(), (try? dependencies.credentialStore.load(serverID: server.id)) != nil {
                let session = Session(server: server, dependencies: dependencies)
                phase = .signedIn(session)
                session.start()
            } else {
                WatchSync.shared.signedOut()
                phase = .onboarding(existing: serverStore.load())
            }
        }
    }

    func completeLogin(server: HAServerConfiguration, credentials: HACredentials) throws {
        try dependencies.credentialStore.save(credentials, serverID: server.id)
        serverStore.save(server)
        session?.stop()
        MobileAppService.shared.signedIn()
        let session = Session(server: server, dependencies: dependencies)
        phase = .signedIn(session)
        session.start()
    }

    /// Credentials were rejected: keep the server, ask for a new login.
    func requireReauthentication() {
        guard let session else { return }
        session.stop()
        phase = .onboarding(existing: session.client.server)
    }

    func signOut() async {
        guard let session else { return }
        session.dashboards.stopSynchronization()
        session.terminal.session.disconnect()
        await session.client.signOut()
        // The shell's password and key belong to this server.
        SSHSecrets(serverID: session.serverID).clear()
        serverStore.clear()
        WidgetSync.signedOut()
        WatchSync.shared.signedOut()
        MobileAppService.shared.signedOut()
        phase = .onboarding(existing: nil)
    }

    func sceneBecameActive() {
        session?.client.resume()
        session?.liveActivities.reload()
        Task { await MobileAppService.shared.refresh(trigger: .foreground) }
    }
}
