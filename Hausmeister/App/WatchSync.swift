import CryptoKit
import Foundation
import HACore
import Observation
import os
import WatchConnectivity

/// Hands the Apple Watch app what it needs to talk to Home Assistant on its own: server,
/// a copy of the sign-in (`HAWatchContext`), the favourites chosen here and the widget
/// catalogue for names, icons and state texts. The watch never gets live states from the
/// iPhone; it fetches them itself.
@MainActor
@Observable
final class WatchSync: NSObject {
    static let shared = WatchSync()

    private(set) var isPaired = false
    private(set) var isWatchAppInstalled = false
    private(set) var favorites: [String] = []

    @ObservationIgnored private var serverID: UUID?
    @ObservationIgnored private var context = HAWatchContext.signedOut
    @ObservationIgnored private let credentialStore = CredentialStore()
    /// The watch app asked for the context itself, so it is installed whatever
    /// `isWatchAppInstalled` says (it lags behind after a fresh install).
    private(set) var watchAppAsked = false
    /// Encoded context for replies, which arrive on WatchConnectivity's queue.
    private nonisolated let replyContext = OSAllocatedUnfairLock<[String: Data]>(initialState: [:])

    private static let catalogHashKey = "Hausmeister.watchCatalogHash"
    static func favoritesKey(_ serverID: UUID) -> String { "Hausmeister.watchFavorites.\(serverID.uuidString)" }

    func activate() {
        guard WCSession.isSupported(), WCSession.default.delegate == nil else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // MARK: Called by the app

    /// Signed in (at launch or after a login): sends server, credentials and favourites.
    func signedIn(server: HAServerConfiguration) {
        activate()
        if serverID != server.id {
            serverID = server.id
            favorites = UserDefaults.standard.stringArray(forKey: Self.favoritesKey(server.id))
                ?? (server.isDemo ? DemoExamples.entities : [])
        }
        let credentials = try? credentialStore.load(serverID: server.id)
        context = HAWatchContext(server: server, credentials: credentials, favorites: favorites)
        sendContext()
    }

    func signedOut() {
        serverID = nil
        favorites = []
        context = .signedOut
        UserDefaults.standard.removeObject(forKey: Self.catalogHashKey)
        sendContext()
    }

    func setFavorites(_ ids: [String]) {
        guard let serverID else { return }
        favorites = ids
        UserDefaults.standard.set(ids, forKey: Self.favoritesKey(serverID))
        context.favorites = ids
        sendContext()
    }

    /// After the widget catalogue was written: sends it when the watch does not have it yet.
    func catalogChanged() {
        sendCatalogIfNeeded()
    }

    /// The stored favourites were replaced from iCloud.
    func favoritesPulled() {
        guard let serverID else { return }
        favorites = UserDefaults.standard.stringArray(forKey: Self.favoritesKey(serverID)) ?? []
        context.favorites = favorites
        sendContext()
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
        sendCatalogIfNeeded()
    }

    /// Transfers the catalogue file when its content differs from what was sent last.
    private func sendCatalogIfNeeded(force: Bool = false) {
        guard canSend, context.isSignedIn else { return }
        let url = HAWidgetCatalogStore().url
        guard let data = try? Data(contentsOf: url) else { return }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard force || UserDefaults.standard.string(forKey: Self.catalogHashKey) != hash else { return }
        // A newer catalogue replaces transfers still waiting.
        for transfer in WCSession.default.outstandingFileTransfers where transfer.file.metadata?[HAWatchMessage.catalogFile] != nil {
            transfer.cancel()
        }
        WCSession.default.transferFile(url, metadata: [HAWatchMessage.catalogFile: true])
        UserDefaults.standard.set(hash, forKey: Self.catalogHashKey)
    }

    private func sessionStateChanged(paired: Bool, installed: Bool) {
        let newlyInstalled = installed && !isWatchAppInstalled
        isPaired = paired
        isWatchAppInstalled = installed
        if newlyInstalled {
            // A (re)installed watch app has nothing: send everything again.
            UserDefaults.standard.removeObject(forKey: Self.catalogHashKey)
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
        if message[HAWatchMessage.catalogData] != nil, !reply.isEmpty,
           let file = try? Data(contentsOf: HAWidgetCatalogStore().url),
           let compressed = HAWatchMessage.compressCatalog(file) {
            reply[HAWatchMessage.catalogData] = compressed
        }
        replyHandler(reply)
        let needsCatalog = message[HAWatchMessage.catalogData] != nil
        Task { @MainActor in
            self.watchAppAsked = true
            self.sendCatalogIfNeeded(force: needsCatalog)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard userInfo[HAWatchMessage.requestCatalog] != nil else { return }
        Task { @MainActor in self.sendCatalogIfNeeded(force: true) }
    }

    /// A failed transfer is retried with the next catalogue change or watch request.
    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: (any Error)?) {
        guard error != nil, fileTransfer.file.metadata?[HAWatchMessage.catalogFile] != nil else { return }
        Task { @MainActor in UserDefaults.standard.removeObject(forKey: Self.catalogHashKey) }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// Switching to another watch: activate again for the new one.
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
}
