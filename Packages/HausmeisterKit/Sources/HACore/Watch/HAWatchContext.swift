import Foundation

/// What the iPhone app hands its Apple Watch app over WatchConnectivity (application
/// context): which server, how to sign in, and which entities the watch shows first.
///
/// The watch has its own Keychain and talks to Home Assistant itself over REST, like the
/// widgets do. It gets a copy of the refresh token (Home Assistant refresh tokens do not
/// rotate, so both devices can refresh independently), the same approach as the official
/// app. The access token is left out: it changes every 30 minutes, and WatchConnectivity
/// only delivers a context when its content changed.
///
/// With several homes it carries all of them, so the watch can switch without the iPhone.
public struct HAWatchContext: Codable, Sendable, Equatable {
    public struct Home: Codable, Sendable, Equatable, Identifiable {
        public var server: HAServerConfiguration
        public var credentials: HACredentials
        /// Entity IDs in display order, chosen in the iPhone settings.
        public var favorites: [String]
        /// Client certificate and headers; nil without (and from older versions of the app).
        public var access: HAServerAccess?
        public var id: UUID { server.id }

        public init(server: HAServerConfiguration, credentials: HACredentials, favorites: [String], access: HAServerAccess? = nil) {
            self.server = server
            self.credentials = HAWatchContext.transferable(credentials)
            self.favorites = favorites
            self.access = access
        }
    }

    /// Empty after signing out on the iPhone: the watch then forgets servers and credentials.
    public var homes: [Home]
    /// The home open on the iPhone.
    public var activeID: UUID?

    public init(homes: [Home], activeID: UUID?) {
        self.homes = homes
        self.activeID = activeID
    }

    public static let signedOut = HAWatchContext(homes: [], activeID: nil)

    public var isSignedIn: Bool { !homes.isEmpty }

    /// The home the watch shows after receiving this context. It follows the iPhone when that
    /// switched homes, and otherwise keeps what was chosen on the watch.
    public func homeToShow(current: UUID?, lastActiveID: UUID?) -> UUID? {
        if let current, homes.contains(where: { $0.id == current }), lastActiveID == activeID { return current }
        return homes.first { $0.id == activeID }?.id ?? homes.first?.id
    }

    // MARK: WatchConnectivity dictionaries

    public static let messageKey = "hausmeister.context"

    /// `[messageKey: Data]`, the property-list form `updateApplicationContext` accepts.
    public func dictionary() throws -> [String: Any] {
        [Self.messageKey: try JSONEncoder().encode(self)]
    }

    public init?(dictionary: [String: Any]) {
        guard let data = dictionary[Self.messageKey] as? Data,
              let decoded = try? JSONDecoder().decode(Self.self, from: data)
        else { return nil }
        self = decoded
    }

    // MARK: Credentials

    /// OAuth tokens without the current access token (expired, so the watch refreshes first).
    public static func transferable(_ credentials: HACredentials) -> HACredentials {
        guard case .oauth(var tokens) = credentials else { return credentials }
        tokens.accessToken = ""
        tokens.expiresAt = .distantPast
        return .oauth(tokens)
    }

    /// Credentials the watch should store, or nil to keep what it has. Its own refreshed
    /// tokens stay as long as the refresh token is the same one.
    public static func credentialsToStore(incoming: HACredentials, stored: HACredentials?) -> HACredentials? {
        if case .oauth(let new) = incoming, case .oauth(let old) = stored,
           new.refreshToken == old.refreshToken, new.clientID == old.clientID {
            return nil
        }
        return incoming == stored ? nil : incoming
    }
}

/// Messages between the two apps besides the context.
public enum HAWatchMessage {
    /// Watch → iPhone: please send the catalogues again (the watch has none yet).
    public static let requestCatalog = "hausmeister.requestCatalog"
    /// Watch → iPhone (live message): the reply is the current context. Covers the cases
    /// in which the iPhone does not know yet that the watch app is installed.
    public static let requestContext = "hausmeister.requestContext"
    /// Metadata key of the catalogue file transfer; the value is the home's id.
    public static let catalogFile = "hausmeister.catalog"
    /// In a context request: the home whose catalogue the watch lacks. In the reply: that
    /// catalogue file, LZFSE-compressed, if it fits into a message (`maxMessageCatalogSize`).
    public static let catalogData = "hausmeister.catalogData"
    /// WatchConnectivity rejects larger messages; bigger catalogues only go as a file.
    public static let maxMessageCatalogSize = 60_000

    /// Catalogue file contents → message payload, or nil when it is too large.
    public static func compressCatalog(_ data: Data) -> Data? {
        guard let compressed = try? (data as NSData).compressed(using: .lzfse) as Data,
              compressed.count <= maxMessageCatalogSize
        else { return nil }
        return compressed
    }

    public static func decompressCatalog(_ data: Data) -> HAWidgetCatalog? {
        guard let raw = try? (data as NSData).decompressed(using: .lzfse) as Data else { return nil }
        return try? JSONDecoder().decode(HAWidgetCatalog.self, from: raw)
    }
}

/// The favourites the watch keeps in its App Group, per home, for the app and its
/// complications.
public enum HAWatchFavorites {
    /// Up to version 2.6: the favourites of the only home.
    static let legacyKey = "Hausmeister.watchFavorites"

    static func key(_ home: UUID) -> String { "\(legacyKey).\(home.uuidString)" }

    public static func load(home: UUID, defaults: UserDefaults = HASharedContainer.defaults) -> [String] {
        defaults.stringArray(forKey: key(home)) ?? defaults.stringArray(forKey: legacyKey) ?? []
    }

    /// Returns whether something changed.
    @discardableResult
    public static func save(_ ids: [String]?, home: UUID, defaults: UserDefaults = HASharedContainer.defaults) -> Bool {
        defaults.removeObject(forKey: legacyKey)
        guard defaults.stringArray(forKey: key(home)) != ids else { return false }
        if let ids { defaults.set(ids, forKey: key(home)) } else { defaults.removeObject(forKey: key(home)) }
        return true
    }
}
