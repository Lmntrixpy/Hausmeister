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
        let state = try await IntentBackend.state(entity.id)
        let text = IntentBackend.displayState(state)
        return .result(value: text, dialog: "\(state.friendlyName): \(text)")
    }
}

/// `POST /api/template` (official app: "Render Template").
struct RenderTemplateIntent: nonisolated AppIntent {
    static let title: LocalizedStringResource = "Template rendern"
    static let description = IntentDescription("Wertet ein Home-Assistant-Template aus, z. B. {{ states('sensor.temperatur') }}.")

    @Parameter(title: "Template", inputOptions: .init(multiline: true)) var template: String

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let session = try await IntentBackend.session()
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

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$action) ausführen") {
            \.$entities
            \.$data
        }
    }

    func perform() async throws -> some IntentResult {
        let call: HAServiceCall
        do {
            call = try IntentActions.perform(action: action, json: data, entityIDs: (entities ?? []).map(\.id))
        } catch IntentActions.ParseError.invalidJSON {
            throw IntentError.invalidJSON
        } catch {
            throw IntentError.invalidAction(action)
        }
        try await IntentBackend.call(call)
        return .result()
    }
}

/// `POST /api/events/<type>` (official app: "Fire Event").
struct FireEventIntent: nonisolated AppIntent {
    static let title: LocalizedStringResource = "Ereignis auslösen"
    static let description = IntentDescription("Löst ein Ereignis auf dem Event-Bus von Home Assistant aus, auf das Automationen reagieren können.")

    @Parameter(title: "Ereignistyp") var eventType: String
    @Parameter(title: "Daten (JSON)", inputOptions: .init(multiline: true)) var data: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Ereignis \(\.$eventType) auslösen") { \.$data }
    }

    func perform() async throws -> some IntentResult {
        let trimmed = eventType.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.contains(" ") else { throw IntentError.invalidAction(eventType) }
        let payload: [String: JSONValue]
        do { payload = try IntentActions.object(from: data) } catch { throw IntentError.invalidJSON }
        let session = try await IntentBackend.session()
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
        let session = try await IntentBackend.session()
        let data = try await IntentBackend.mapErrors { try await session.rest.cameraImage(entityID: camera.id) }
        let file = IntentFile(data: data, filename: "\(HAEntityID.objectID(of: camera.id)).jpg", type: .jpeg)
        return .result(value: file)
    }
}
