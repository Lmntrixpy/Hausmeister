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
        let target = entity.target
        if !EntityActivityUpdater.activities(for: target).isEmpty {
            try await EntityActivityUpdater.refresh(target)
            return .result()
        }
        let state = try await IntentBackend.state(target)
        let activityID = try EntityActivityUpdater.request(target, content: EntityActivityAttributes.ContentState(state))
        // The app may be suspended right after the Shortcut: register the token now.
        if EntityActivityUpdater.usesPush(home: IntentBackend.home(of: target)) { await PushServerClient.registerFirstToken(activityID: activityID) }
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
        if let entity { await EntityActivityUpdater.end(entity.target) } else { await EntityActivityUpdater.endAll() }
        return .result()
    }
}
