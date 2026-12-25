import AppIntents
import HACore
import HADashboard
import SwiftUI
import WidgetKit

// Control Center, Smart Stack and Action button controls on watchOS 26, modelled on the
// iPhone's controls (`HausmeisterWidgets/Controls`). The configured entity's state comes from
// the server over REST; offline the toggle shows "off" and the name, never a guessed state.

// MARK: - Entities for the pickers

/// Catalogue entities of some domains, one type per picker so each control only offers
/// what fits.
nonisolated protocol WatchDomainAppEntity: AppEntity where ID == String {
    static var domains: Set<String> { get }
    init(id: String, name: String, icon: String?, area: String?)
}

nonisolated extension WatchDomainAppEntity {
    static func resolve(_ ids: [String]) -> [Self] {
        let catalog = ComplicationData.catalog
        return ids.map { id in
            let entry = catalog.entity(id)
            return Self(id: id, name: entry?.name ?? id, icon: entry?.icon, area: entry?.area)
        }
    }

    /// Favourites first, then the rest of the matching catalogue entities.
    static func suggested(matching text: String = "") -> [Self] {
        let catalog = ComplicationData.catalog
        let favorites = ComplicationData.favorites
        var all = catalog.entities(domains: domains)
        all.sort { (favorites.firstIndex(of: $0.id) ?? .max) < (favorites.firstIndex(of: $1.id) ?? .max) }
        let needle = text.trimmingCharacters(in: .whitespaces)
        if !needle.isEmpty {
            all = all.filter { $0.name.localizedStandardContains(needle) || $0.id.localizedStandardContains(needle)
                || ($0.area?.localizedStandardContains(needle) ?? false) }
        }
        return all.map { Self(id: $0.id, name: $0.name, icon: $0.icon, area: $0.area) }
    }

    static func representation(name: String, id: String, icon: String?, area: String?) -> DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(area ?? id)",
                              image: .init(systemName: EntityIcon.symbol(icon: icon, state: nil, entityID: id)))
    }
}

/// What a watch tap may switch (the watch app's rule: no locks).
nonisolated struct WatchSwitchableAppEntity: WatchDomainAppEntity {
    static let domains = ComplicationData.tapToggleDomains
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Schaltbares Gerät"
    static let defaultQuery = WatchSwitchableQuery()

    let id: String
    let name: String
    let icon: String?
    let area: String?

    var displayRepresentation: DisplayRepresentation { Self.representation(name: name, id: id, icon: icon, area: area) }
}

nonisolated struct WatchSwitchableQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [WatchSwitchableAppEntity] { WatchSwitchableAppEntity.resolve(identifiers) }
    func entities(matching string: String) async throws -> [WatchSwitchableAppEntity] { WatchSwitchableAppEntity.suggested(matching: string) }
    func suggestedEntities() async throws -> [WatchSwitchableAppEntity] { WatchSwitchableAppEntity.suggested() }
}

nonisolated struct WatchRunnableAppEntity: WatchDomainAppEntity {
    static let domains = IntentActions.runnableDomains
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Skript oder Szene"
    static let defaultQuery = WatchRunnableQuery()

    let id: String
    let name: String
    let icon: String?
    let area: String?

    var displayRepresentation: DisplayRepresentation { Self.representation(name: name, id: id, icon: icon, area: area) }
}

nonisolated struct WatchRunnableQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [WatchRunnableAppEntity] { WatchRunnableAppEntity.resolve(identifiers) }
    func entities(matching string: String) async throws -> [WatchRunnableAppEntity] { WatchRunnableAppEntity.suggested(matching: string) }
    func suggestedEntities() async throws -> [WatchRunnableAppEntity] { WatchRunnableAppEntity.suggested() }
}

// MARK: - Actions

/// Turns an entity on or off (the toggle's target state, not a blind toggle).
@available(watchOS 11.0, *)
struct WatchSetSwitchStateIntent: nonisolated SetValueIntent {
    static let title: LocalizedStringResource = "Gerät schalten"
    static let isDiscoverable = false

    @Parameter(title: "Entität") var entityID: String
    @Parameter(title: "Eingeschaltet") var value: Bool

    init() {}

    init(entityID: String) {
        self.entityID = entityID
    }

    func perform() async throws -> some IntentResult {
        try await WatchActions.call(IntentActions.turn(entityID, on: value))
        return .result()
    }
}

/// Runs a script or scene, triggers an automation, presses a button.
struct WatchRunIntent: nonisolated AppIntent {
    static let title: LocalizedStringResource = "Ausführen"
    static let isDiscoverable = false

    @Parameter(title: "Entität") var entityID: String

    init() {}

    init(entityID: String) {
        self.entityID = entityID
    }

    func perform() async throws -> some IntentResult {
        try await WatchActions.call(IntentActions.run(entityID))
        return .result()
    }
}

nonisolated enum WatchActions {
    /// Calls the service, then gives Home Assistant a moment before widgets and controls
    /// reload, so they show the new state (the iPhone's `ControlRefreshDelay`).
    static func call(_ call: HAServiceCall) async throws {
        let session = try await HAExtensionSession.current()
        _ = try await session.rest.callService(call)
        try? await Task.sleep(for: .milliseconds(600))
        WidgetCenter.shared.reloadAllTimelines()
        if #available(watchOS 26.0, *) { ControlCenter.shared.reloadAllControls() }
    }
}

// MARK: - Toggle control

nonisolated struct WatchToggleValue: Sendable {
    let entityID: String?
    let name: String
    let isOn: Bool
    let symbol: String
}

@available(watchOS 26.0, *)
struct WatchToggleConfiguration: nonisolated ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Gerät"
    @Parameter(title: "Gerät") var entity: WatchSwitchableAppEntity?
}

@available(watchOS 26.0, *)
nonisolated struct WatchToggleProvider: AppIntentControlValueProvider {
    func previewValue(configuration: WatchToggleConfiguration) -> WatchToggleValue {
        WatchToggleValue(entityID: configuration.entity?.id, name: configuration.entity?.name ?? String(localized: "Gerät"),
                         isOn: true, symbol: symbol(configuration.entity?.id, icon: configuration.entity?.icon, state: nil))
    }

    func currentValue(configuration: WatchToggleConfiguration) async throws -> WatchToggleValue {
        guard let id = configuration.entity?.id else { return previewValue(configuration: configuration) }
        let catalog = ComplicationData.catalog
        let state = try? await HAExtensionSession.current().rest.state(entityID: id)
        return WatchToggleValue(entityID: id, name: catalog.entity(id)?.name ?? state?.friendlyName ?? id,
                                isOn: IntentActions.isOn(state), symbol: symbol(id, icon: catalog.entity(id)?.icon, state: state))
    }

    private func symbol(_ id: String?, icon: String?, state: HAEntityState?) -> String {
        guard let id else { return "power" }
        return EntityIcon.symbol(icon: icon, state: state, entityID: id)
    }
}

@available(watchOS 26.0, *)
struct WatchToggleControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "watch.control.toggle", provider: WatchToggleProvider()) { value in
            ControlWidgetToggle(isOn: value.isOn, action: WatchSetSwitchStateIntent(entityID: value.entityID ?? "")) {
                Text(value.name)
            } valueLabel: { isOn in
                Label(isOn ? "Ein" : "Aus", systemImage: value.symbol)
            }
            .disabled(value.entityID == nil)
        }
        .displayName("Gerät schalten")
        .description("Schaltet ein Licht, einen Schalter, Ventilator oder eine Abdeckung.")
        .promptsForUserConfiguration()
    }
}

// MARK: - Run control

@available(watchOS 26.0, *)
struct WatchRunConfiguration: nonisolated ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Skript oder Szene"
    @Parameter(title: "Skript oder Szene") var entity: WatchRunnableAppEntity?
}

nonisolated struct WatchRunValue: Sendable {
    let entityID: String?
    let name: String
    let symbol: String
}

@available(watchOS 26.0, *)
nonisolated struct WatchRunProvider: AppIntentControlValueProvider {
    func previewValue(configuration: WatchRunConfiguration) -> WatchRunValue {
        let entity = configuration.entity
        return WatchRunValue(entityID: entity?.id, name: entity?.name ?? String(localized: "Skript oder Szene"),
                             symbol: entity.map { EntityIcon.symbol(icon: $0.icon, state: nil, entityID: $0.id) } ?? "play.fill")
    }

    /// Nothing to fetch: a button has no state.
    func currentValue(configuration: WatchRunConfiguration) async throws -> WatchRunValue {
        previewValue(configuration: configuration)
    }
}

@available(watchOS 26.0, *)
struct WatchRunControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "watch.control.run", provider: WatchRunProvider()) { value in
            ControlWidgetButton(action: WatchRunIntent(entityID: value.entityID ?? "")) {
                Label(value.name, systemImage: value.symbol)
            }
            .disabled(value.entityID == nil)
        }
        .displayName("Skript oder Szene")
        .description("Führt ein Skript, eine Szene oder eine Automation aus.")
        .promptsForUserConfiguration()
    }
}
