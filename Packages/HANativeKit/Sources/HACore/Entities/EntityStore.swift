import Foundation
import Observation

/// The in-memory mirror of Home Assistant's entity states.
///
/// Every entity lives in its own observable `EntityStore.Entry`. SwiftUI views read
/// `store.entry(id).state`, which registers observation on *that entry only*; a
/// `state_changed` event therefore re-renders only the views showing that entity,
/// never the whole dashboard. The set of known entity ids is observable separately
/// (`entityIDs`) and only changes when entities are added or removed.
///
/// The store is never a source of truth: it is filled from `get_states` and updated
/// exclusively from server events.
@MainActor
@Observable
public final class EntityStore {
    @MainActor
    @Observable
    public final class Entry: Identifiable {
        public let id: String
        public fileprivate(set) var state: HAEntityState?

        init(id: String, state: HAEntityState?) {
            self.id = id
            self.state = state
        }
    }

    @ObservationIgnored private var entries: [String: Entry] = [:]

    /// Sorted ids of all entities that currently exist.
    public private(set) var entityIDs: [String] = []
    /// True after the first full snapshot was applied.
    public private(set) var hasSnapshot = false

    public init() {}

    /// Returns the (possibly not yet populated) entry for an entity. Entries are created on
    /// demand so that views can start observing an id before the snapshot arrives.
    public func entry(_ entityID: String) -> Entry {
        if let entry = entries[entityID] { return entry }
        let entry = Entry(id: entityID, state: nil)
        entries[entityID] = entry
        return entry
    }

    public func state(_ entityID: String) -> HAEntityState? {
        entry(entityID).state
    }

    public var count: Int { entityIDs.count }

    /// Applies a full snapshot (`get_states`), e.g. after (re)connecting. Only entries whose
    /// state actually differs are touched, so a reconnect does not cause a full re-render.
    public func replaceAll(with states: [HAEntityState]) {
        var seen = Set<String>()
        seen.reserveCapacity(states.count)
        for state in states {
            seen.insert(state.entityID)
            assign(state, to: entry(state.entityID))
        }
        for (id, entry) in entries where !seen.contains(id) && entry.state != nil {
            entry.state = nil
        }
        let ids = seen.sorted()
        if ids != entityIDs { entityIDs = ids }
        hasSnapshot = true
        HALog.entities.info("Snapshot applied: \(states.count) entities")
    }

    public func apply(_ change: HAStateChange) {
        let entry = entry(change.entityID)
        let existed = entry.state != nil
        if let newState = change.newState {
            assign(newState, to: entry)
            if !existed { insertID(change.entityID) }
        } else if existed {
            entry.state = nil
            if let index = entityIDs.firstIndex(of: change.entityID) { entityIDs.remove(at: index) }
        }
    }

    public func apply(_ states: [HAEntityState]) {
        for state in states { apply(HAStateChange(entityID: state.entityID, newState: state)) }
    }

    public func entityIDs(inDomain domain: String) -> [String] {
        entityIDs.filter { HAEntityID.domain(of: $0) == domain }
    }

    public func reset() {
        for entry in entries.values where entry.state != nil { entry.state = nil }
        entityIDs = []
        hasSnapshot = false
    }

    private func assign(_ state: HAEntityState, to entry: Entry) {
        // Observation fires on every assignment; skip no-op updates explicitly.
        if entry.state != state { entry.state = state }
    }

    private func insertID(_ id: String) {
        var low = 0
        var high = entityIDs.count
        while low < high {
            let mid = (low + high) / 2
            if entityIDs[mid] < id { low = mid + 1 } else { high = mid }
        }
        if low >= entityIDs.count || entityIDs[low] != id { entityIDs.insert(id, at: low) }
    }
}
