import AppIntents
import Foundation
import HACore
import HADashboard
import WidgetKit

/// What App Intents, widgets and controls share: the stored server, the catalogue the app
/// wrote, and service calls over REST. Runs in the app as well as in the widget extension.
nonisolated enum IntentBackend {
    static func session() async throws -> HAExtensionSession {
        do {
            return try await HAExtensionSession.current()
        } catch {
            throw IntentError.notSignedIn
        }
    }

    static var catalog: HAWidgetCatalog { HAWidgetCatalogStore().load() ?? .empty }

    /// Catalogue entities of some domains; falls back to the server when the app has not
    /// written a catalogue yet (first launch after an update).
    static func entities(domains: Set<String>?) async -> [HAWidgetCatalog.Entity] {
        let catalog = catalog
        if !catalog.entities.isEmpty { return catalog.entities(domains: domains) }
        guard let session = try? await session(), let states = try? await session.rest.states() else { return [] }
        let fallback = HAWidgetCatalog.make(states: states, registry: .empty, translations: .empty, dashboards: [])
        return fallback.entities(domains: domains)
    }

    static func state(_ entityID: String) async throws -> HAEntityState {
        let session = try await session()
        guard let state = try await mapErrors({ try await session.rest.state(entityID: entityID) }) else {
            throw IntentError.entityNotFound(entityID)
        }
        return state
    }

    /// Calls a service and refreshes widgets and controls once Home Assistant applied it.
    static func call(_ call: HAServiceCall) async throws {
        let session = try await session()
        _ = try await mapErrors { try await session.rest.callService(call) }
        await refreshAfterAction()
    }

    /// State text as the app shows it (translations and precision from the catalogue).
    static func displayState(_ state: HAEntityState, catalog: HAWidgetCatalog = catalog) -> String {
        catalog.stateTranslations.displayState(state, precision: catalog.entity(state.entityID)?.precision)
    }

    /// Gives the server a moment to report the new state (like the official app's
    /// `ControlRefreshDelay`), then reloads widgets and controls.
    static func refreshAfterAction() async {
        try? await Task.sleep(for: .milliseconds(600))
        WidgetCenter.shared.reloadAllTimelines()
        if #available(iOS 18.0, *) { ControlCenter.shared.reloadAllControls() }
    }

    static func mapErrors<T>(_ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch let error as IntentError {
            throw error
        } catch HAError.notAuthenticated, HAError.reauthenticationRequired {
            throw IntentError.notSignedIn
        } catch HAError.http(let status, let body) {
            throw IntentError.server(status: status, message: body)
        } catch {
            throw IntentError.unreachable(error.localizedDescription)
        }
    }
}

nonisolated enum IntentError: Error, CustomLocalizedStringResourceConvertible {
    case notSignedIn
    case entityNotFound(String)
    case unreachable(String)
    case server(status: Int, message: String)
    case invalidAction(String)
    case invalidJSON

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notSignedIn: "Melde dich zuerst in Hausmeister bei deinem Home Assistant an."
        case .entityNotFound(let id): "Die Entität „\(id)“ gibt es in Home Assistant nicht."
        case .unreachable(let message): "Home Assistant ist nicht erreichbar: \(message)"
        case .server(let status, let message): "Home Assistant hat die Aktion abgelehnt (\(status)): \(message)"
        case .invalidAction(let action): "„\(action)“ ist keine gültige Aktion. Erwartet wird „domain.aktion“, z. B. light.turn_on."
        case .invalidJSON: "Die Daten müssen ein JSON-Objekt sein, z. B. {\"brightness_pct\": 50}."
        }
    }
}
