import ActivityKit
import AppIntents
import Foundation
import HACore
import HADashboard

/// Updates the running entity activities. Only the app process may update them, which is
/// why the activity's buttons are `LiveActivityIntent`s: the system runs those in the app.
nonisolated enum EntityActivityUpdater {
    static func activities(for target: HAScopedID) -> [Activity<EntityActivityAttributes>] {
        Activity<EntityActivityAttributes>.activities.filter {
            matches($0.attributes.target, target) && $0.activityState == .active
        }
    }

    /// Activities (and Shortcuts) from before there were several homes name none: first home.
    static func matches(_ a: HAScopedID, _ b: HAScopedID) -> Bool {
        a.id == b.id && (a.serverID == b.serverID || IntentBackend.home(of: a) == IntentBackend.home(of: b))
    }

    static func update(_ target: HAScopedID, content: EntityActivityAttributes.ContentState) async {
        for activity in activities(for: target) where activity.content.state != content {
            await activity.update(ActivityContent(state: content, staleDate: nil))
        }
    }

    /// Ends the activities of one entity, optionally showing a final state.
    static func end(_ target: HAScopedID, content: EntityActivityAttributes.ContentState? = nil) async {
        for activity in Activity<EntityActivityAttributes>.activities where matches(activity.attributes.target, target) {
            await activity.end(content.map { ActivityContent(state: $0, staleDate: nil) }, dismissalPolicy: .immediate)
        }
    }

    /// Ends all activities, or those of one home.
    static func endAll(home: UUID? = nil) async {
        for activity in Activity<EntityActivityAttributes>.activities where home == nil || activity.attributes.serverID == home {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    /// (activity id, entity id) of a home's running activities.
    static func activeEntities(home: UUID) -> [(activityID: String, entityID: String)] {
        Activity<EntityActivityAttributes>.activities
            .filter { $0.activityState == .active && IntentBackend.home(of: $0.attributes.target) == home }
            .map { ($0.id, $0.attributes.entityID) }
    }

    /// Starts an activity (app process only). Asks for an APNs push token when the home has a
    /// push server, so that can update it while the app is closed. Returns the activity's id.
    @discardableResult
    static func request(_ target: HAScopedID, content: EntityActivityAttributes.ContentState) throws -> String {
        let home = IntentBackend.home(of: target)
        let attributes = EntityActivityAttributes(entityID: target.id, action: EntityActivityAttributes.action(for: target.id), serverID: home)
        let activity = try Activity.request(
            attributes: attributes,
            content: ActivityContent(state: content, staleDate: nil),
            pushType: usesPush(home: home) ? .token : nil
        )
        return activity.id
    }

    /// The home has a push server. Each Home Assistant needs its own: the server follows the
    /// states of one instance and only accepts that instance's access tokens.
    static func pushServerKey(_ home: UUID) -> String { "pushServerURL.\(home.uuidString)" }

    static func usesPush(home: UUID?) -> Bool {
        guard let home else { return false }
        return !(UserDefaults.standard.string(forKey: pushServerKey(home))?.trimmingCharacters(in: .whitespaces).isEmpty ?? true)
    }

    /// Reads the entity over REST (the app may not be connected) and updates its activities.
    static func refresh(_ target: HAScopedID) async throws {
        let state = try await IntentBackend.state(target)
        await update(target, content: EntityActivityAttributes.ContentState(state))
    }
}

/// The activity's switch / run button.
struct ActivityEntityActionIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Gerät schalten"
    static let isDiscoverable = false

    /// `HAScopedID`: entity and home.
    @Parameter(title: "Entität") var entityID: String

    init() {}

    init(entityID: String) {
        self.entityID = entityID
    }

    func perform() async throws -> some IntentResult {
        let target = HAScopedID(entityID)
        switch EntityActivityAttributes.action(for: target.id) {
        case .toggle:
            let state = try await IntentBackend.state(target)
            try await IntentBackend.call(IntentActions.toggle(target.id, currentState: state.state), for: target)
        case .run:
            try await IntentBackend.call(IntentActions.run(target.id), for: target)
        case .none:
            break
        }
        // `call` already waited for Home Assistant to apply the change.
        try await EntityActivityUpdater.refresh(HAScopedID(entityID))
        return .result()
    }
}

/// The activity's refresh button (e.g. after the app was in the background for a while).
struct RefreshEntityActivityIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Live-Aktivität aktualisieren"
    static let isDiscoverable = false

    /// `HAScopedID`: entity and home.
    @Parameter(title: "Entität") var entityID: String

    init() {}

    init(entityID: String) {
        self.entityID = entityID
    }

    func perform() async throws -> some IntentResult {
        try await EntityActivityUpdater.refresh(HAScopedID(entityID))
        return .result()
    }
}
