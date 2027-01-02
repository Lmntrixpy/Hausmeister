import CryptoKit
import Foundation
import HACore
import Observation
import os
import WatchConnectivity

/// Hands the Apple Watch app what it needs to talk to Home Assistant on its own: the homes
/// with a copy of each sign-in (`HAWatchContext`), the favourites chosen here and the widget
/// catalogues for names, icons and state texts. The watch never gets live states from the
/// iPhone; it fetches them itself.
@MainActor
@Observable
final class WatchSync: NSObject {
    static let shared = WatchSync()

    private(set) var isPaired = false
    private(set) var isWatchAppInstalled = false
    /// Favourites of the open home.
    private(set) var favorites: [String] = []

    @ObservationIgnored private var serverID: UUID?
    @ObservationIgnored private var context = HAWatchContext.signedOut
    @ObservationIgnored private let credentialStore = CredentialStore()
    @ObservationIgnored private let accessStore = HAServerAccessStore()
    /// The watch app asked for the context itself, so it is installed whatever
    /// `isWatchAppInstalled` says (it lags behind after a fresh install).
    private(set) var watchAppAsked = false
    /// Encoded context for replies, which arrive on WatchConnectivity's queue.
    private nonisolated let replyContext = OSAllocatedUnfairLock<[String: Data]>(initialState: [:])

    private static func catalogHashKey(_ home: UUID) -> String { "Hausmeister.watchCatalogHash.\(home.uuidString)" }
    static func favoritesKey(_ serverID: UUID) -> String { "Hausmeister.watchFavorites.\(serverID.uuidString)" }

    func activate() {
        guard WCSession.isSupported(), WCSession.default.delegate == nil else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // MARK: Called by the app

    /// Homes, sign-ins or favourites changed (launch, login, sign-out, another home opened):
    /// sends them all. During the demo the watch only gets the demo.
    func update() {
        activate()
        let store = HAServerStore()
        let active = store.load()
        serverID = active?.id
        favorites = active.map(Self.storedFavorites) ?? []
        let homes = (store.isDemoActive ? [.demo] : store.homes()).compactMap { server -> HAWatchContext.Home? in
            guard let credentials = try? credentialStore.load(serverID: server.id) else { return nil }
            return HAWatchContext.Home(server: server, credentials: credentials, favorites: Self.storedFavorites(server),
                                       access: try? accessStore.load(serverID: server.id))
        }
        context = HAWatchContext(homes: homes, activeID: active?.id)
        sendContext()
    }

    /// Signed out of a home.
    func forget(home: UUID) {
        UserDefaults.standard.removeObject(forKey: Self.catalogHashKey(home))
    }

    private static func storedFavorites(_ server: HAServerConfiguration) -> [String] {
        UserDefaults.standard.stringArray(forKey: favoritesKey(server.id)) ?? (server.isDemo ? DemoExamples.entities : [])
    }

    func setFavorites(_ ids: [String]) {
        guard let serverID else { return }
        UserDefaults.standard.set(ids, forKey: Self.favoritesKey(serverID))
        update()
    }

    /// After a widget catalogue was written: sends it when the watch does not have it yet.
    func catalogChanged() {
        sendCatalogsIfNeeded()
    }

    // MARK: Sending

    private var canSend: Bool {
        WCSession.isSupported() && WCSession.default.activationState == .activated
            && WCSession.default.isPaired && (WCSession.default.isWatchAppInstalled || watchAppAsked)
    }

    private func sendContext() {
        let encoded = ((try? context.dictionary()) ?? [:]).compactMapValues { $0 as? Data }
        replyContext.withLock { $0 = encoded }
        guard canSend else { return }
        do {
            try WCSession.default.updateApplicationContext(context.dictionary())
        } catch {
            HALog.auth.error("Sending the watch context failed: \(error.localizedDescription, privacy: .public)")
        }
        sendCatalogsIfNeeded()
    }

    private func sendCatalogsIfNeeded(force: Bool = false) {
        guard canSend else { return }
        for home in context.homes { sendCatalogIfNeeded(home: home.id, force: force) }
    }

    /// Transfers a home's catalogue file when its content differs from what was sent last.
    private func sendCatalogIfNeeded(home: UUID, force: Bool) {
        let url = HAWidgetCatalogStore(serverID: home).url
        guard let data = try? Data(contentsOf: url) else { return }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard force || UserDefaults.standard.string(forKey: Self.catalogHashKey(home)) != hash else { return }
        // A newer catalogue replaces transfers still waiting.
        for transfer in WCSession.default.outstandingFileTransfers
        where transfer.file.metadata?[HAWatchMessage.catalogFile] as? String == home.uuidString {
            transfer.cancel()
        }
        WCSession.default.transferFile(url, metadata: [HAWatchMessage.catalogFile: home.uuidString])
        UserDefaults.standard.set(hash, forKey: Self.catalogHashKey(home))
    }

    private func sessionStateChanged(paired: Bool, installed: Bool) {
        let newlyInstalled = installed && !isWatchAppInstalled
        isPaired = paired
        isWatchAppInstalled = installed
        if newlyInstalled {
            // A (re)installed watch app has nothing: send everything again.
            for home in context.homes { forget(home: home.id) }
            sendContext()
        }
    }
}

extension WatchSync: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
        let paired = session.isPaired, installed = session.isWatchAppInstalled
        Task { @MainActor in
            self.sessionStateChanged(paired: paired, installed: installed)
            self.sendContext()
        }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        let paired = session.isPaired, installed = session.isWatchAppInstalled
        Task { @MainActor in self.sessionStateChanged(paired: paired, installed: installed) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard message[HAWatchMessage.requestContext] != nil else { return replyHandler([:]) }
        var reply: [String: Any] = replyContext.withLock { $0 }
        // The file transfer may be refused while the iPhone does not know the watch app yet.
        if let home = (message[HAWatchMessage.catalogData] as? String).flatMap(UUID.init(uuidString:)), !reply.isEmpty,
           let file = try? Data(contentsOf: HAWidgetCatalogStore(serverID: home).url),
           let compressed = HAWatchMessage.compressCatalog(file) {
            reply[HAWatchMessage.catalogData] = compressed
        }
        replyHandler(reply)
        let needsCatalog = message[HAWatchMessage.catalogData] != nil
        Task { @MainActor in
            self.watchAppAsked = true
            self.sendCatalogsIfNeeded(force: needsCatalog)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard userInfo[HAWatchMessage.requestCatalog] != nil else { return }
        Task { @MainActor in self.sendCatalogsIfNeeded(force: true) }
    }

    /// A failed transfer is retried with the next catalogue change or watch request.
    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: (any Error)?) {
        guard error != nil, let home = (fileTransfer.file.metadata?[HAWatchMessage.catalogFile] as? String).flatMap(UUID.init(uuidString:))
        else { return }
        Task { @MainActor in self.forget(home: home) }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// Switching to another watch: activate again for the new one.
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
}
