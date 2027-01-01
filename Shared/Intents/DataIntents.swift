import AppIntents
import Foundation
import HACore
import HADashboard
import UniformTypeIdentifiers

/// Reads an entity's state ("Zustand abfragen"); returns the text and says it.
struct GetEntityStateIntent: nonisolated AppIntent {
    static let title: LocalizedStringResource = "Zustand abfragen"
    static let description = IntentDescription("Liest den aktuellen Zustand einer Entität, so wie die App ihn anzeigt.")

    @Parameter(title: "Entität") var entity: HAEntityAppEntity

    static var parameterSummary: some ParameterSummary { Summary("Zustand von \(\.$entity)") }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let state = try await IntentBackend.state(entity.target)
        let text = IntentBackend.displayState(state, catalog: IntentBackend.catalog(for: entity.target))
        return .result(value: text, dialog: "\(state.friendlyName): \(text)")
    }
}

/// `POST /api/template` (official app: "Render Template").
struct RenderTemplateIntent: nonisolated AppIntent {
    static let title: LocalizedStringResource = "Template rendern"
    static let description = IntentDescription("Wertet ein Home-Assistant-Template aus, z. B. {{ states('sensor.temperatur') }}.")

    @Parameter(title: "Template", inputOptions: .init(multiline: true)) var template: String
    @Parameter(title: "Zuhause", description: "Ohne Auswahl gilt das in der App geöffnete Zuhause.") var home: HomeAppEntity?

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let session = try await IntentBackend.session(home: home.flatMap { UUID(uuidString: $0.id) })
        let text = try await IntentBackend.mapErrors { try await session.rest.renderTemplate(template) }
        return .result(value: text)
    }
}

/// Any service call (official app: "Perform Action").
struct PerformActionIntent: nonisolated AppIntent {
    static let title: LocalizedStringResource = "Aktion ausführen"
    static let description = IntentDescription("Führt eine beliebige Home-Assistant-Aktion aus, z. B. light.turn_on mit JSON-Daten.")

    @Parameter(title: "Aktion", description: "domain.aktion, z. B. light.turn_on") var action: String
    @Parameter(title: "Entitäten") var entities: [HAEntityAppEntity]?
    @Parameter(title: "Daten (JSON)", inputOptions: .init(multiline: true)) var data: String?

    @Parameter(title: "Zuhause", description: "Ohne Auswahl gilt das in der App geöffnete Zuhause.") var home: HomeAppEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$action) ausführen") {
            \.$entities
            \.$data
            \.$home
        }
    }

    func perform() async throws -> some IntentResult {
        // Entities name their home; entities of several homes need one call each.
        let targets = (entities ?? []).map(\.target)
        let chosen = home.flatMap { UUID(uuidString: $0.id) }
        var calls: [(home: UUID?, call: HAServiceCall)] = []
        do {
            if targets.isEmpty {
                calls = [(chosen, try IntentActions.perform(action: action, json: data, entityIDs: []))]
            }
            for (home, group) in Dictionary(grouping: targets, by: IntentBackend.home(of:)) {
                // A removed home: never the one that happens to be open.
                guard let home else { throw IntentError.notSignedIn }
                calls.append((home, try IntentActions.perform(action: action, json: data, entityIDs: group.map(\.id))))
            }
        } catch let error as IntentError {
            throw error
        } catch IntentActions.ParseError.invalidJSON {
            throw IntentError.invalidJSON
        } catch {
            throw IntentError.invalidAction(action)
        }
        for (home, call) in calls {
            try await IntentBackend.call(call, session: IntentBackend.session(home: home))
        }
        return .result()
    }
}

/// `POST /api/events/<type>` (official app: "Fire Event").
struct FireEventIntent: nonisolated AppIntent {
    static let title: LocalizedStringResource = "Ereignis auslösen"
    static let description = IntentDescription("Löst ein Ereignis auf dem Event-Bus von Home Assistant aus, auf das Automationen reagieren können.")

    @Parameter(title: "Ereignistyp") var eventType: String
    @Parameter(title: "Daten (JSON)", inputOptions: .init(multiline: true)) var data: String?

    @Parameter(title: "Zuhause", description: "Ohne Auswahl gilt das in der App geöffnete Zuhause.") var home: HomeAppEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Ereignis \(\.$eventType) auslösen") {
            \.$data
            \.$home
        }
    }

    func perform() async throws -> some IntentResult {
        let trimmed = eventType.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.contains(" ") else { throw IntentError.invalidAction(eventType) }
        let payload: [String: JSONValue]
        do { payload = try IntentActions.object(from: data) } catch { throw IntentError.invalidJSON }
        let session = try await IntentBackend.session(home: home.flatMap { UUID(uuidString: $0.id) })
        try await IntentBackend.mapErrors { try await session.rest.fireEvent(trimmed, data: payload) }
        return .result()
    }
}

/// `GET /api/camera_proxy/<id>` (official app: "Get Camera Image").
struct GetCameraSnapshotIntent: nonisolated AppIntent {
    static let title: LocalizedStringResource = "Kamerabild abrufen"
    static let description = IntentDescription("Lädt das aktuelle Standbild einer Kamera.")

    @Parameter(title: "Kamera") var camera: CameraAppEntity

    static var parameterSummary: some ParameterSummary { Summary("Bild von \(\.$camera)") }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let session = try await IntentBackend.session(for: camera.target)
        let data = try await IntentBackend.mapErrors { try await session.rest.cameraImage(entityID: camera.target.id) }
        let file = IntentFile(data: data, filename: "\(HAEntityID.objectID(of: camera.target.id)).jpg", type: .jpeg)
        return .result(value: file)
    }
}
