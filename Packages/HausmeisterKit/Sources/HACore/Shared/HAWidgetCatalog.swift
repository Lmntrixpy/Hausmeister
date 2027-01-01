import Foundation

/// Snapshot the app writes to the App Group for its extensions (widgets, controls,
/// Shortcuts pickers): which entities and dashboards exist, how they are named, and how
/// states are worded. Only metadata: live states are always fetched from the server.
public struct HAWidgetCatalog: Codable, Sendable, Equatable {
    public struct Entity: Codable, Sendable, Equatable, Identifiable {
        public let id: String
        public let name: String
        public let icon: String?
        public let area: String?
        public let deviceClass: String?
        /// Registry display precision (`dp`).
        public let precision: Int?

        public init(id: String, name: String, icon: String?, area: String?, deviceClass: String?, precision: Int?) {
            self.id = id
            self.name = name
            self.icon = icon
            self.area = area
            self.deviceClass = deviceClass
            self.precision = precision
        }

        public var domain: String { HAEntityID.domain(of: id) }
    }

    public struct Dashboard: Codable, Sendable, Equatable, Identifiable {
        /// `url_path`; the default dashboard is `lovelace`.
        public let id: String
        public let title: String
        public let icon: String?

        public init(id: String, title: String, icon: String?) {
            self.id = id
            self.title = title
            self.icon = icon
        }
    }

    public var entities: [Entity]
    public var dashboards: [Dashboard]
    public var language: String
    /// `entity_component` translations, as `HATranslations` uses them.
    public var translations: [String: String]
    /// Agent and language of the preferred assistant; nil leaves the choice to Home Assistant.
    public var assistAgentID: String?
    public var assistLanguage: String?

    public init(entities: [Entity], dashboards: [Dashboard], language: String, translations: [String: String],
                assistAgentID: String? = nil, assistLanguage: String? = nil) {
        self.entities = entities
        self.dashboards = dashboards
        self.language = language
        self.translations = translations
        self.assistAgentID = assistAgentID
        self.assistLanguage = assistLanguage
    }

    public static let empty = HAWidgetCatalog(entities: [], dashboards: [], language: "en", translations: [:])

    public var stateTranslations: HATranslations { HATranslations(language: language, resources: translations) }

    public func entity(_ id: String) -> Entity? { entities.first { $0.id == id } }

    /// Entities of the given domains (all when nil), sorted by name.
    public func entities(domains: Set<String>?) -> [Entity] {
        entities.filter { domains?.contains($0.domain) ?? true }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Builds the catalogue from the app's live data. Hidden entities are left out, as in the
    /// frontend's entity pickers.
    public static func make(
        states: [HAEntityState],
        registry: HARegistry,
        translations: HATranslations,
        dashboards: [Dashboard],
        assistant: HAAssistPipeline? = nil
    ) -> HAWidgetCatalog {
        let entities = states.compactMap { state -> Entity? in
            let entry = registry.entities[state.entityID]
            if entry?.isHidden == true { return nil }
            return Entity(
                id: state.entityID,
                name: state.friendlyName,
                icon: state.icon,
                area: registry.areaName(of: state.entityID),
                deviceClass: state.deviceClass,
                precision: entry?.displayPrecision
            )
        }
        let relevant = translations.resources(containing: ".entity_component.")
        return HAWidgetCatalog(entities: entities, dashboards: dashboards, language: translations.language, translations: relevant,
                               assistAgentID: assistant?.agentID, assistLanguage: assistant?.language)
    }
}

/// Reads and writes the catalogue file of one home in the shared container.
public struct HAWidgetCatalogStore: Sendable {
    public let url: URL
    /// Up to version 2.6 there was one file for the only server (and one the demo set aside).
    private let legacyURL: URL
    private let legacyHomeURL: URL

    public init(serverID: UUID, directory: URL = HASharedContainer.directory) {
        url = directory.appending(path: "widget-catalog-\(serverID.uuidString).json")
        legacyURL = directory.appending(path: "widget-catalog.json")
        legacyHomeURL = directory.appending(path: "widget-catalog-home.json")
    }

    /// The catalogue of the server in use (the active home or the demo); nil without one.
    public static var active: HAWidgetCatalogStore? {
        HAServerStore().load().map { HAWidgetCatalogStore(serverID: $0.id) }
    }

    public func load() -> HAWidgetCatalog? {
        // The old file stays readable until the app has run once and moved it.
        guard let data = (try? Data(contentsOf: url)) ?? (try? Data(contentsOf: legacyURL)) else { return nil }
        return try? JSONDecoder().decode(HAWidgetCatalog.self, from: data)
    }

    /// Writes only when the content changed (returns whether it did).
    @discardableResult
    public func save(_ catalog: HAWidgetCatalog) -> Bool {
        if load() == catalog, FileManager.default.fileExists(atPath: url.path()) { return false }
        guard let data = try? JSONEncoder().encode(catalog) else { return false }
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            HALog.entities.error("Writing widget catalogue failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    public func delete() {
        try? FileManager.default.removeItem(at: url)
    }

    /// Takes over the file of earlier versions. Called for the home that was the only server.
    public func adoptLegacyFile() {
        let files = FileManager.default
        // While the demo ran, the own home's catalogue was set aside and the main file is the demo's.
        let source = files.fileExists(atPath: legacyHomeURL.path()) ? legacyHomeURL : legacyURL
        if !files.fileExists(atPath: url.path()) { try? files.moveItem(at: source, to: url) }
        try? files.removeItem(at: legacyURL)
        try? files.removeItem(at: legacyHomeURL)
    }
}
