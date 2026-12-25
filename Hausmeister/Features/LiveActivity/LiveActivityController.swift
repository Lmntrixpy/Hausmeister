import ActivityKit
import HACore
import Observation
import SwiftUI

/// Starts and ends entity Live Activities and keeps them current from the live connection:
/// every `state_changed` the app receives for a followed entity updates its activity.
/// While the app is suspended the activity keeps its last value (and timers keep counting
/// down); its refresh button fetches the current state.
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
    @ObservationIgnored private var stateTasks: [String: Task<Void, Never>] = [:]

    init(client: HomeAssistantClient) {
        self.client = client
        reload()
    }

    var areEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    func isRunning(_ entityID: String) -> Bool { runningIDs.contains(entityID) }

    func start(_ entityID: String) throws {
        guard areEnabled else { throw StartError.disabled }
        guard !isRunning(entityID) else { return }
        let attributes = EntityActivityAttributes(entityID: entityID, action: EntityActivityAttributes.action(for: entityID))
        do {
            let activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: content(for: entityID), staleDate: nil),
                pushType: nil
            )
            track(activity)
        } catch {
            throw StartError.failed(error.localizedDescription)
        }
    }

    func stop(_ entityID: String) {
        runningIDs.remove(entityID)
        let content = content(for: entityID)
        Task { await EntityActivityUpdater.end(entityID, content: content) }
    }

    /// Picks up activities started earlier (previous launch, Shortcuts) and brings them up
    /// to date; called at start and whenever the app becomes active.
    func reload() {
        let active = Activity<EntityActivityAttributes>.activities.filter { $0.activityState == .active }
        runningIDs = Set(active.map(\.attributes.entityID))
        for activity in active {
            track(activity)
            push(activity.attributes.entityID)
        }
    }

    /// Signed out: no activity may keep showing the old server's entities.
    static func endAll() {
        Task { await EntityActivityUpdater.end(nil) }
    }

    // MARK: - Updates

    private func track(_ activity: Activity<EntityActivityAttributes>) {
        let entityID = activity.attributes.entityID
        runningIDs.insert(entityID)
        observe(entityID)
        guard stateTasks[activity.id] == nil else { return }
        let activityID = activity.id
        // Ended or dismissed on the Lock Screen: stop following the entity.
        stateTasks[activityID] = Task { [weak self] in
            for await state in activity.activityStateUpdates where state != .active {
                self?.activityEnded(activityID, entityID: entityID)
                return
            }
        }
    }

    private func activityEnded(_ activityID: String, entityID: String) {
        stateTasks[activityID] = nil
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
            _ = client.translations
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
        let state = client.entities.state(entityID)
        return EntityActivityAttributes.ContentState(
            entityID: entityID,
            state: state,
            displayState: state.map(client.displayState)
        )
    }
}
