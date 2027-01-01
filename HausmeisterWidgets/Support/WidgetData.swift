import Foundation
import HACore
import HADashboard

/// One entity as a widget shows it. Values always come from the server; offline the state
/// is "—", never a remembered or invented value.
nonisolated struct WidgetItem: Identifiable, Hashable {
    enum Kind: Hashable { case switchable, runnable, display }

    /// `HAScopedID`: entity and home.
    let id: String
    let name: String
    let symbol: String
    let stateText: String
    let isOn: Bool
    let isAvailable: Bool
    let kind: Kind
    /// Numeric state for gauges.
    let number: Double?
    let unit: String?

    var domain: String { HAEntityID.domain(of: id) }
    var detailsURL: URL {
        let target = HAScopedID(id)
        return HADeepLink.entity(target.id).url(home: IntentBackend.home(of: target))
    }

    /// Only domains where a tap clearly means "switch": climate, cameras and media players
    /// open the details instead (as tile cards do).
    static let tapToggleDomains: Set<String> = ["light", "switch", "input_boolean", "fan", "cover", "valve", "lock", "siren", "humidifier", "group", "automation"]

    static func kind(for entityID: String) -> Kind {
        let domain = HAEntityID.domain(of: entityID)
        if domain == "automation" { return .switchable }
        if IntentActions.runnableDomains.contains(domain) { return .runnable }
        if tapToggleDomains.contains(domain) { return .switchable }
        return .display
    }
}

nonisolated enum WidgetStatus: Hashable {
    case ok
    case notConfigured
    case notSignedIn
    case offline
}

nonisolated struct WidgetSnapshot: Hashable {
    let status: WidgetStatus
    let items: [WidgetItem]

    static let notConfigured = WidgetSnapshot(status: .notConfigured, items: [])
}

nonisolated enum WidgetLoader {
    /// Loads the states of `ids` (in that order). The demo shows examples instead of an
    /// empty widget or of entities of the user's own home.
    static func load(_ configured: [String], demo examples: ArraySlice<String>) async -> WidgetSnapshot {
        let isDemo = HAServerStore().isDemoActive
        let ids = isDemo ? DemoExamples.resolve(configured.map { HAScopedID($0).id }, examples: Array(examples)) : configured
        guard !ids.isEmpty else { return .notConfigured }
        // One widget can show several homes; each is asked for its own entities.
        let groups = Dictionary(grouping: ids.map { HAScopedID($0) }, by: IntentBackend.home(of:))
        let parts = await withTaskGroup(of: WidgetSnapshot.self) { group in
            for (home, targets) in groups { group.addTask { await load(targets, home: home) } }
            return await group.reduce(into: [WidgetSnapshot]()) { $0.append($1) }
        }
        let items = Dictionary(parts.flatMap(\.items).map { ($0.id, $0) }) { a, _ in a }
        // Signed out everywhere is a message; otherwise the reachable homes stay visible.
        if parts.allSatisfy({ $0.status == .notSignedIn }) { return WidgetSnapshot(status: .notSignedIn, items: []) }
        return WidgetSnapshot(status: parts.allSatisfy { $0.status == .ok } ? .ok : .offline, items: ids.compactMap { items[$0] })
    }

    private static func load(_ targets: [HAScopedID], home: UUID?) async -> WidgetSnapshot {
        let catalog = IntentBackend.catalog(home: home)
        guard let home, let session = try? await IntentBackend.session(home: home) else {
            return WidgetSnapshot(status: .notSignedIn, items: targets.map { item($0, state: nil, catalog: catalog) })
        }
        do {
            let states = try await session.states(targets.map(\.id))
            return WidgetSnapshot(status: .ok, items: targets.map { item($0, state: states[$0.id], catalog: catalog) })
        } catch {
            return WidgetSnapshot(status: .offline, items: targets.map { item($0, state: nil, catalog: catalog) })
        }
    }

    static func item(_ target: HAScopedID, state: HAEntityState?, catalog: HAWidgetCatalog) -> WidgetItem {
        let entry = catalog.entity(target.id)
        let available = state.map { !$0.isUnavailable } ?? false
        let number = state.flatMap { Double($0.state) }
        return WidgetItem(
            id: target.text,
            name: state?.friendlyName ?? entry?.name ?? target.id,
            symbol: EntityIcon.symbol(icon: entry?.icon, state: state, entityID: target.id),
            stateText: state.map { IntentBackend.displayState($0, catalog: catalog) } ?? "—",
            isOn: IntentActions.isOn(state),
            isAvailable: available,
            kind: WidgetItem.kind(for: target.id),
            number: number,
            unit: state?.unitOfMeasurement
        )
    }

    /// Placeholder content for the widget gallery (redacted, so no fake values are shown).
    static func placeholder(count: Int) -> WidgetSnapshot {
        let items = (0..<count).map { index in
            WidgetItem(id: "light.placeholder_\(index)", name: String(localized: "Licht"), symbol: "lightbulb.fill",
                       stateText: String(localized: "Ein"), isOn: index.isMultiple(of: 2), isAvailable: true,
                       kind: .switchable, number: nil, unit: nil)
        }
        return WidgetSnapshot(status: .ok, items: items)
    }
}
