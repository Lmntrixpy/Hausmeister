import ActivityKit
import AppIntents
import HACore

/// Shortcuts action: show an entity as a Live Activity (e.g. "when the washing machine
/// starts"). Starting an activity is only allowed in the app process, hence app target only.
struct StartEntityActivityIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Live-Aktivität starten"
    static let description = IntentDescription("Zeigt den Zustand einer Entität auf dem Sperrbildschirm und in der Dynamic Island.")

    @Parameter(title: "Entität") var entity: HAEntityAppEntity

    static var parameterSummary: some ParameterSummary { Summary("Live-Aktivität für \(\.$entity) starten") }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            throw LiveActivityController.StartError.disabled
        }
        let entityID = entity.id
        if !EntityActivityUpdater.activities(for: entityID).isEmpty {
            try await EntityActivityUpdater.refresh(entityID)
            return .result()
        }
        let catalog = IntentBackend.catalog
        let state = try await IntentBackend.state(entityID)
        let content = EntityActivityAttributes.ContentState(
            entityID: entityID,
            state: state,
            displayState: IntentBackend.displayState(state, catalog: catalog),
            icon: catalog.entity(entityID)?.icon
        )
        let attributes = EntityActivityAttributes(entityID: entityID, action: EntityActivityAttributes.action(for: entityID))
        _ = try Activity.request(attributes: attributes, content: ActivityContent(state: content, staleDate: nil), pushType: nil)
        return .result()
    }
}

/// Shortcuts action: end the Live Activity of one entity, or all of them.
struct EndEntityActivityIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Live-Aktivität beenden"
    static let description = IntentDescription("Beendet die Live-Aktivität einer Entität. Ohne Entität werden alle beendet.")

    @Parameter(title: "Entität") var entity: HAEntityAppEntity?

    static var parameterSummary: some ParameterSummary { Summary("Live-Aktivität für \(\.$entity) beenden") }

    @MainActor
    func perform() async throws -> some IntentResult {
        await EntityActivityUpdater.end(entity?.id)
        return .result()
    }
}
