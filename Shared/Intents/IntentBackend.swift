import AppIntents
import Foundation
import HACore
import HADashboard
import WidgetKit

/// What App Intents, widgets and controls share: the stored homes, the catalogues the app
/// wrote, and service calls over REST. Runs in the app as well as in the widget extension.
///
/// Configured entities name their home (`HAScopedID`), so a widget keeps showing it whichever
/// home is open in the app. During the demo everything refers to the demo.
nonisolated enum IntentBackend {
    /// The session for a home; nil is the one open in the app.
    static func session(home: UUID? = nil) async throws -> HAExtensionSession {
        do {
            guard let home else { return try await HAExtensionSession.current() }
            return try await HAExtensionSession.home(home)
        } catch {
            throw IntentError.notSignedIn
        }
    }

    static func session(for target: HAScopedID) async throws -> HAExtensionSession {
        do { return try await HAExtensionSession.home(target.serverID) } catch { throw IntentError.notSignedIn }
    }

    /// The home a configured entity or dashboard belongs to.
    static func home(of target: HAScopedID) -> UUID? { HAServerStore().server(for: target.serverID)?.id }

    static func catalog(home: UUID?) -> HAWidgetCatalog {
        home.flatMap { HAWidgetCatalogStore(serverID: $0).load() } ?? .empty
    }

    static func catalog(for target: HAScopedID) -> HAWidgetCatalog { catalog(home: home(of: target)) }

    /// The homes to choose from: all of them, or only the demo while it runs.
    static var homes: [HAServerConfiguration] {
        let store = HAServerStore()
        return store.isDemoActive ? [.demo] : store.homes()
    }

    /// A catalogue entity with the home it belongs to.
    struct HomeEntity {
        let entity: HAWidgetCatalog.Entity
        let home: HAServerConfiguration
        /// Area, plus the home's name when there are several.
        let detail: String?

        var id: HAScopedID { HAScopedID(entity.id, serverID: home.id) }
    }

    /// Entities of all homes in some domains; falls back to the server when the app has not
    /// written a catalogue yet (first launch after an update).
    static func entities(domains: Set<String>?) async -> [HomeEntity] {
        let homes = homes
        var result: [HomeEntity] = []
        for home in homes {
            var catalog = catalog(home: home.id)
            if catalog.entities.isEmpty {
                guard let session = try? await session(home: home.id), let states = try? await session.rest.states() else { continue }
                catalog = HAWidgetCatalog.make(states: states, registry: .empty, translations: .empty, dashboards: [])
            }
            result += catalog.entities(domains: domains).map {
                HomeEntity(entity: $0, home: home, detail: detail($0.area, home: home, among: homes))
            }
        }
        return result
    }

    static func detail(_ text: String?, home: HAServerConfiguration, among homes: [HAServerConfiguration]) -> String? {
        guard homes.count > 1 else { return text }
        return [text, home.name].compactMap { $0 }.joined(separator: " · ")
    }

    static func state(_ target: HAScopedID) async throws -> HAEntityState {
        let session = try await session(for: target)
        guard let state = try await mapErrors({ try await session.rest.state(entityID: target.id) }) else {
            throw IntentError.entityNotFound(target.id)
        }
        return state
    }

    /// Calls a service in the target's home and refreshes widgets and controls once Home
    /// Assistant applied it.
    static func call(_ call: HAServiceCall, for target: HAScopedID) async throws {
        try await self.call(call, session: session(for: target))
    }

    static func call(_ call: HAServiceCall, session: HAExtensionSession) async throws {
        _ = try await mapErrors { try await session.rest.callService(call) }
        await refreshAfterAction()
    }

    /// State text as the app shows it (translations and precision from the catalogue).
    static func displayState(_ state: HAEntityState, catalog: HAWidgetCatalog) -> String {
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
    case homeNotFound(String)
    case unreachable(String)
    case server(status: Int, message: String)
    case invalidAction(String)
    case invalidJSON
    case invalidField(String)
    case noAnswer
    /// What Assist said about a sentence it couldn't handle.
    case assist(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notSignedIn: "Melde dich zuerst in Hausmeister bei deinem Home Assistant an."
        case .entityNotFound(let id): "Die Entität „\(id)“ gibt es in Home Assistant nicht."
        case .homeNotFound(let name): "In Hausmeister ist kein Zuhause „\(name)“ angemeldet."
        case .unreachable(let message): "Home Assistant ist nicht erreichbar: \(message)"
        case .server(let status, let message): "Home Assistant hat die Aktion abgelehnt (\(status)): \(message)"
        case .invalidAction(let action): "„\(action)“ ist keine gültige Aktion. Erwartet wird „domain.aktion“, z. B. light.turn_on."
        case .invalidField(let name): "Für „\(name)“ wird ein gültiger Wert gebraucht."
        case .noAnswer: "Keine Antwort erhalten."
        case .assist(let message): "Assist: \(message)"
        case .invalidJSON: "Die Daten müssen ein JSON-Objekt sein, z. B. {\"brightness_pct\": 50}."
        }
    }
}
