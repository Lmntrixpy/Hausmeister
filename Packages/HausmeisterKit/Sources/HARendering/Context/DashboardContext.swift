import Foundation
import HACore
import HADashboard
import Observation
import SwiftUI

/// A navigation target from a `navigate` action, e.g. `/zimmer-buero/1`.
public struct DashboardNavigationRequest: Sendable, Equatable {
    /// Dashboard url path; nil means "the current dashboard".
    public let dashboard: String?
    /// View path or index within the dashboard.
    public let view: String?

    public init(dashboard: String?, view: String?) {
        self.dashboard = dashboard
        self.view = view
    }

    /// Parses `navigation_path` values. Paths outside dashboards (`/config/...`, `/history`) yield nil.
    /// A path without leading slash (`areas-kitchen`) is relative to the current dashboard,
    /// like a relative URL in the frontend; query parameters (`?historyBack=1`) are ignored.
    public init?(path: String, currentDashboard: String) {
        let trimmed = path.split(whereSeparator: { $0 == "#" || $0 == "?" }).first.map(String.init) ?? ""
        let parts = trimmed.split(separator: "/").map(String.init)
        guard let first = parts.first else { return nil }
        if !trimmed.hasPrefix("/") {
            dashboard = nil
            view = first
            return
        }
        if ["config", "history", "logbook", "map", "profile", "developer-tools", "media-browser", "todo", "calendar"].contains(first),
           first != currentDashboard {
            return nil
        }
        dashboard = first
        view = parts.count > 1 ? parts[1] : nil
    }
}

/// A Bubble Card pop-up to present.
public struct PopupTarget: Identifiable, Equatable, Sendable {
    public let hash: String
    public var id: String { hash }
}

/// A user-triggered action waiting for confirmation (`confirmation:` option).
public struct PendingConfirmation: Identifiable {
    public let id = UUID()
    public let text: String
    let run: @MainActor () -> Void
}

/// Shared per-dashboard state for all cards: access to the client, the action pipeline
/// and the presentation of sheets. Injected into the environment by `DashboardViewHost`.
@MainActor
@Observable
public final class DashboardContext {
    public let client: HomeAssistantClient
    public let registry: CardRegistry
    public let dashboardPath: String

    /// Entity shown in the more-info sheet.
    public var moreInfoEntity: MoreInfoTarget?
    /// Graph card opened in the full-size detail view.
    public var graphDetail: GraphDetailTarget?
    /// Hash (`#kitchen`) of the Bubble Card pop-up currently presented as a sheet.
    public var presentedPopup: PopupTarget?
    public var pendingConfirmation: PendingConfirmation?
    /// Last failed action, shown as a transient error banner.
    public var actionError: String?
    /// Entities with a service call in flight (used for subtle progress indicators).
    public private(set) var busyEntities: Set<String> = []
    /// Toggles whose result is not yet confirmed by a `state_changed` event.
    /// Purely visual and short-lived; the entity store remains the source of truth.
    public private(set) var pendingToggles: [String: Bool] = [:]
    /// Incremented for every successful action (drives haptic feedback).
    public private(set) var actionCount = 0

    @ObservationIgnored public var navigate: (DashboardNavigationRequest) -> Void = { _ in }
    @ObservationIgnored public var openURL: (URL) -> Void = { _ in }
    /// Opens the Assist chat with the assistant of an `assist` action, listening if it says so.
    @ObservationIgnored public var openAssist: (_ pipeline: String?, _ startsListening: Bool) -> Void = { _, _ in }

    public struct MoreInfoTarget: Identifiable, Equatable {
        public let entityID: String
        public var id: String { entityID }
    }

    public struct GraphDetailTarget: Identifiable, Equatable {
        public struct Entity: Equatable {
            public let entityID: String
            public let name: JSONValue?
            public let color: String?
        }
        public let title: String?
        public let entities: [Entity]
        /// `statistics-graph`: long-term statistics for every range.
        public let statistics: Bool
        let range: HistoryRange
        public var id: String { entities.map(\.entityID).joined(separator: ",") + (statistics ? "|stat" : "") }
    }

    /// Opens the full-size graph detail for a graph card's entities.
    func showGraphDetail(title: String?, entities: [GraphEntity], statistics: Bool, hours: Double) {
        guard !entities.isEmpty else { return }
        if entities.count == 1, !statistics {
            moreInfoEntity = MoreInfoTarget(entityID: entities[0].entityID)
            return
        }
        graphDetail = GraphDetailTarget(title: title, entities: entities.map { .init(entityID: $0.entityID, name: $0.name, color: $0.color) },
                                        statistics: statistics, range: .closest(hours: hours))
    }

    /// Render `custom:` cards with the official frontend (web view) even where a native version
    /// exists (Mushroom, Bubble, …). Unknown custom cards always use the web view.
    public var prefersOriginalCustomCards = false

    /// Energy collections of this dashboard by key (shared period of the energy cards).
    @ObservationIgnored var energyCollections: [String: EnergyCollection] = [:]
    @ObservationIgnored var adminStatus: AdminStatus?

    /// Theme of the view currently shown (set by `LovelaceViewRenderer`).
    public internal(set) var palette: ThemePalette = .standard

    /// Entity colour in its state, with theme overrides (`--state-<domain>-…-color`).
    public func stateColor(_ state: HAEntityState?, entityID: String) -> Color {
        if !palette.isDefault, let state, !(state.domain == "light" && state.attributes["rgb_color"] != nil),
           let themed = palette.stateColor(domain: state.domain, state: state.state, active: HAColor.isActive(state)) {
            return themed
        }
        return HAColor.stateColor(state, entityID: entityID, palette: palette)
    }

    /// `color:` option value (named, hex, rgb) with theme overrides.
    public func namedColor(_ name: String) -> Color? {
        palette.named(name) ?? HAColor.named(name)
    }

    /// Grid options custom cards reported from their own `getGridOptions()`.
    public private(set) var reportedGridOptions: [StableID: GridOptions] = [:]

    func reportGridOptions(_ options: GridOptions?, for card: StableID) {
        if reportedGridOptions[card] != options { reportedGridOptions[card] = options }
    }

    /// Grid size of a card, including what a custom card reported about itself.
    public func size(of card: CardConfig) -> CardGridSize {
        CardSizing.size(of: card, reported: reportedGridOptions[card.id])
    }

    /// The view for a card: native via the registry, or the frontend runtime for custom cards.
    @ViewBuilder
    public func cardView(for card: CardConfig) -> some View {
        if card.isCustom, prefersOriginalCustomCards || !registry.isSupported(card.type) {
            CustomCardView(card: card)
        } else {
            registry.view(for: card)
        }
    }

    public init(client: HomeAssistantClient, dashboardPath: String, registry: CardRegistry = .standard) {
        self.client = client
        self.dashboardPath = dashboardPath
        self.registry = registry
    }

    public var entities: EntityStore { client.entities }

    // MARK: - Conditions

    public func conditionContext(width: Double, viewColumns: Int?, hostEntity: String? = nil) -> ConditionContext {
        let store = entities
        return ConditionContext(
            state: { store.state($0) },
            userID: client.currentUser?.id,
            screenWidth: width,
            viewColumns: viewColumns,
            hostEntity: hostEntity
        )
    }

    // MARK: - Actions

    /// Runs an action (after confirmation if configured).
    public func perform(_ action: CardAction, entity: String?) {
        guard !action.isNone else { return }
        if action.requiresConfirmation(for: client.currentUser?.id) {
            pendingConfirmation = PendingConfirmation(text: action.confirmation?.text ?? confirmationText(for: action, entity: entity)) { [weak self] in
                self?.execute(action, entity: entity)
            }
        } else {
            execute(action, entity: entity)
        }
    }

    /// The displayed on/off value for toggles: a pending (unconfirmed) target or the real state.
    /// Card / row name: string, list of name parts, or the friendly name.
    public func name(_ config: JSONValue?, entityID: String?) -> String {
        EntityNaming.displayName(config, entityID: entityID, state: entityID.flatMap { entities.state($0) }, registry: client.registry)
    }

    public func displayedIsOn(_ entityID: String) -> Bool {
        if let pending = pendingToggles[entityID] { return pending }
        return HAColor.isActive(entities.state(entityID))
    }

    private func execute(_ action: CardAction, entity: String?) {
        switch action.kind {
        case .none, .unsupported:
            return
        case .assist(let pipeline, let startsListening):
            openAssist(pipeline, startsListening)
        case .moreInfo(let target):
            if let id = target ?? entity { moreInfoEntity = MoreInfoTarget(entityID: id) }
        case .navigate(let path):
            // `#hash` (optionally after a path to this dashboard) opens a Bubble Card pop-up.
            if let hashIndex = path.firstIndex(of: "#") {
                let prefix = path[..<hashIndex].split(separator: "/").first.map(String.init)
                if prefix == nil || prefix == dashboardPath {
                    presentedPopup = PopupTarget(hash: String(path[hashIndex...]))
                    return
                }
            }
            if let request = DashboardNavigationRequest(path: path, currentDashboard: dashboardPath) { navigate(request) }
        case .url(let string):
            if let url = URL(string: string) { openURL(url) }
        case .toggle:
            guard let entity else { return }
            toggle(entity)
        case .performAction(let domain, let service, let data, let target):
            var call = HAServiceCall(domain: domain, service: service, data: data, target: target)
            // `entity: this` style shortcuts are resolved by the frontend to the card entity.
            if call.target.isEmpty, call.data["entity_id"] == nil, let entity, HAEntityID.domain(of: entity) == domain {
                call.target = ["entity_id": .string(entity)]
            }
            run(call, entity: entity)
        }
    }

    /// Runs a script; one with required fields opens its details, where they are filled in.
    public func runScript(_ entityID: String, data: [String: JSONValue] = [:]) {
        if data.isEmpty, client.needsInput(entityID) {
            moreInfoEntity = MoreInfoTarget(entityID: entityID)
        } else {
            run(HAServiceCall(domain: "script", service: "turn_on", entityID: entityID, data: data), entity: entityID)
        }
    }

    public func toggle(_ entityID: String) {
        if client.needsInput(entityID), entities.state(entityID)?.state != "on" {
            moreInfoEntity = MoreInfoTarget(entityID: entityID)
            return
        }
        let state = entities.state(entityID)
        let call = ToggleResolver.serviceCall(for: entityID, currentState: state?.state, services: client.services)
        let domain = HAEntityID.domain(of: entityID)
        if !["button", "input_button", "scene", "script"].contains(domain) {
            pendingToggles[entityID] = !HAColor.isActive(state)
            let previous = state
            // Expire the visual pending state if no confirmation arrives.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard let self, self.entities.state(entityID) == previous else { return }
                self.pendingToggles[entityID] = nil
            }
        }
        run(call, entity: entityID)
    }

    /// Call when an entity's state changed: confirms (clears) pending toggles.
    public func stateDidChange(_ entityID: String) {
        if pendingToggles[entityID] != nil { pendingToggles[entityID] = nil }
    }

    public func run(_ call: HAServiceCall, entity: String?) {
        if let entity { busyEntities.insert(entity) }
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.client.callService(call)
                self.actionCount += 1
            } catch {
                if let entity { self.pendingToggles[entity] = nil }
                self.actionError = "\(call.domain).\(call.service): \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
            }
            if let entity { self.busyEntities.remove(entity) }
        }
    }

    private func confirmationText(for action: CardAction, entity: String?) -> String {
        let name = entity.flatMap { entities.state($0)?.friendlyName } ?? entity ?? ""
        switch action.kind {
        case .toggle: return String(localized: "„\(name)“ umschalten?")
        case .performAction(let domain, let service, _, _): return String(localized: "Aktion \(domain).\(service) ausführen?")
        default: return String(localized: "Aktion ausführen?")
        }
    }
}
