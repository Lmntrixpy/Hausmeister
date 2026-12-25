import ActivityKit
import HACore
import Observation
import SwiftUI

/// Starts and ends entity Live Activities and keeps them current from the live connection:
/// every `state_changed` the app receives for a followed entity updates its activity.
/// With a push server configured (`PushServerClient`), each activity also gets an APNs
/// push token that is registered there, so the server keeps it current while the app is
/// suspended or closed. Without one, the activity keeps its last value (timers keep
/// counting down) until the app runs again or its refresh button is used.
@MainActor
@Observable
final class LiveActivityController {
    enum StartError: LocalizedError {
        case disabled
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .disabled: String(localized: "Live-Aktivitäten sind für Hausmeister in den Einstellungen deaktiviert.")
            case .failed(let message): message
            }
        }
    }

    /// Entities with a running activity.
    private(set) var runningIDs: Set<String> = []
    @ObservationIgnored private let client: HomeAssistantClient
    @ObservationIgnored private var observed: Set<String> = []
    /// Per activity: follows its lifecycle (and push tokens).
    @ObservationIgnored private var trackingTasks: [String: Task<Void, Never>] = [:]

    init(client: HomeAssistantClient) {
        self.client = client
        reload()
    }

    var areEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    func isRunning(_ entityID: String) -> Bool { runningIDs.contains(entityID) }

    func start(_ entityID: String) throws {
        guard areEnabled else { throw StartError.disabled }
        guard !isRunning(entityID) else { return }
        let content = content(for: entityID)
        do {
            try EntityActivityUpdater.request(entityID, content: content)
        } catch {
            throw StartError.failed(error.localizedDescription)
        }
        reload()
    }

    func stop(_ entityID: String) {
        runningIDs.remove(entityID)
        let content = content(for: entityID)
        Task { await EntityActivityUpdater.end(entityID, content: content) }
    }

    /// Picks up activities started earlier (previous launch, Shortcuts) and brings them up
    /// to date; called at start, after starting one, and whenever the app becomes active.
    func reload() {
        let active = EntityActivityUpdater.activeEntities()
        runningIDs = Set(active.map(\.entityID))
        for (activityID, entityID) in active {
            track(activityID: activityID, entityID: entityID)
            push(entityID)
        }
    }

    /// Signed out: no activity may keep showing the old server's entities.
    static func endAll() {
        Task { await EntityActivityUpdater.end(nil) }
    }

    // MARK: - Updates

    private func track(activityID: String, entityID: String) {
        runningIDs.insert(entityID)
        observe(entityID)
        guard trackingTasks[activityID] == nil else { return }
        trackingTasks[activityID] = Task { [weak self] in
            await EntityActivityTracking.follow(activityID: activityID)
            self?.activityEnded(activityID, entityID: entityID)
        }
    }

    private func activityEnded(_ activityID: String, entityID: String) {
        trackingTasks[activityID] = nil
        if EntityActivityUpdater.activities(for: entityID).isEmpty { runningIDs.remove(entityID) }
    }

    /// Follows the entity's state in the store; re-registers after every change.
    private func observe(_ entityID: String) {
        guard !observed.contains(entityID) else { return }
        observed.insert(entityID)
        register(entityID)
    }

    private func register(_ entityID: String) {
        withObservationTracking {
            _ = client.entities.state(entityID)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.isRunning(entityID) else {
                    self.observed.remove(entityID)
                    return
                }
                self.push(entityID)
                self.register(entityID)
            }
        }
    }

    private func push(_ entityID: String) {
        // Without a snapshot the store knows nothing yet; keep the last value.
        guard client.entities.hasSnapshot else { return }
        let content = content(for: entityID)
        Task { await EntityActivityUpdater.update(entityID, content: content) }
    }

    private func content(for entityID: String) -> EntityActivityAttributes.ContentState {
        EntityActivityAttributes.ContentState(client.entities.state(entityID))
    }
}

/// Lifecycle of one activity, off the main actor (`Activity` is not `Sendable`, so it is
/// looked up by id here rather than passed around).
nonisolated enum EntityActivityTracking {
    /// Registers push tokens (when a push server is set up) until the activity ends, then
    /// unregisters it. Returns when the activity is no longer active.
    static func follow(activityID: String) async {
        guard let activity = Activity<EntityActivityAttributes>.activities.first(where: { $0.id == activityID }) else { return }
        let push = PushServerClient.isConfigured
        let tokens: Task<Void, Never>? = push ? Task { await PushServerClient.followPushTokens(activityID: activityID) } : nil
        if activity.activityState == .active {
            for await state in activity.activityStateUpdates where state != .active { break }
        }
        tokens?.cancel()
        if push { try? await PushServerClient.unregister(activityID: activityID) }
    }
}
