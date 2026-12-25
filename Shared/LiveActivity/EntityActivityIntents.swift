import ActivityKit
import AppIntents
import Foundation
import HACore
import HADashboard

/// Updates the running entity activities. Only the app process may update them, which is
/// why the activity's buttons are `LiveActivityIntent`s: the system runs those in the app.
nonisolated enum EntityActivityUpdater {
    static func activities(for entityID: String) -> [Activity<EntityActivityAttributes>] {
        Activity<EntityActivityAttributes>.activities.filter {
            $0.attributes.entityID == entityID && $0.activityState == .active
        }
    }

    static func update(_ entityID: String, content: EntityActivityAttributes.ContentState) async {
        for activity in activities(for: entityID) where activity.content.state != content {
            await activity.update(ActivityContent(state: content, staleDate: nil))
        }
    }

    /// Ends the activities of one entity (`nil`: all), optionally showing a final state.
    static func end(_ entityID: String?, content: EntityActivityAttributes.ContentState? = nil) async {
        for activity in Activity<EntityActivityAttributes>.activities where entityID == nil || activity.attributes.entityID == entityID {
            await activity.end(content.map { ActivityContent(state: $0, staleDate: nil) }, dismissalPolicy: .immediate)
        }
    }

    /// (activity id, entity id) of the running activities.
    static func activeEntities() -> [(activityID: String, entityID: String)] {
        Activity<EntityActivityAttributes>.activities
            .filter { $0.activityState == .active }
            .map { ($0.id, $0.attributes.entityID) }
    }

    /// Starts an activity (app process only). Asks for an APNs push token when a push
    /// server is set up (`pushToken`), so the server can update it while the app is closed.
    /// Returns the activity's id.
    @discardableResult
    static func request(_ entityID: String, content: EntityActivityAttributes.ContentState, pushToken: Bool = usesPush) throws -> String {
        let attributes = EntityActivityAttributes(entityID: entityID, action: EntityActivityAttributes.action(for: entityID))
        let activity = try Activity.request(
            attributes: attributes,
            content: ActivityContent(state: content, staleDate: nil),
            pushType: pushToken ? .token : nil
        )
        return activity.id
    }

    /// Same key as `PushServerClient.urlKey` (app target): a push server is set up.
    static var usesPush: Bool {
        !(UserDefaults.standard.string(forKey: "pushServerURL")?.trimmingCharacters(in: .whitespaces).isEmpty ?? true)
    }

    /// Reads the entity over REST (the app may not be connected) and updates its activities.
    static func refresh(_ entityID: String) async throws {
        let state = try await IntentBackend.state(entityID)
        await update(entityID, content: EntityActivityAttributes.ContentState(state))
    }
}

/// The activity's switch / run button.
struct ActivityEntityActionIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Gerät schalten"
    static let isDiscoverable = false

    @Parameter(title: "Entität") var entityID: String

    init() {}

    init(entityID: String) {
        self.entityID = entityID
    }

    func perform() async throws -> some IntentResult {
        switch EntityActivityAttributes.action(for: entityID) {
        case .toggle:
            let state = try await IntentBackend.state(entityID)
            try await IntentBackend.call(IntentActions.toggle(entityID, currentState: state.state))
        case .run:
            try await IntentBackend.call(IntentActions.run(entityID))
        case .none:
            break
        }
        // `call` already waited for Home Assistant to apply the change.
        try await EntityActivityUpdater.refresh(entityID)
        return .result()
    }
}

/// The activity's refresh button (e.g. after the app was in the background for a while).
struct RefreshEntityActivityIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Live-Aktivität aktualisieren"
    static let isDiscoverable = false

    @Parameter(title: "Entität") var entityID: String

    init() {}

    init(entityID: String) {
        self.entityID = entityID
    }

    func perform() async throws -> some IntentResult {
        try await EntityActivityUpdater.refresh(entityID)
        return .result()
    }
}
