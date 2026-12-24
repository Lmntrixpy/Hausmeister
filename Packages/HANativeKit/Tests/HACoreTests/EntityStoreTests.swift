import Foundation
import Testing
@testable import HACore

@MainActor
@Suite("Entity store")
struct EntityStoreTests {
    func state(_ id: String, _ value: String) -> HAEntityState {
        HAEntityState(entityID: id, state: value, attributes: ["friendly_name": .string(id)])
    }

    @Test func appliesSnapshotAndEvents() {
        let store = EntityStore()
        store.replaceAll(with: [state("light.b", "off"), state("light.a", "on")])
        #expect(store.entityIDs == ["light.a", "light.b"])
        #expect(store.state("light.a")?.state == "on")

        store.apply(HAStateChange(entityID: "light.a", newState: state("light.a", "off")))
        #expect(store.state("light.a")?.state == "off")

        store.apply(HAStateChange(entityID: "light.0", newState: state("light.0", "on")))
        #expect(store.entityIDs == ["light.0", "light.a", "light.b"])

        store.apply(HAStateChange(entityID: "light.b", newState: nil))
        #expect(store.entityIDs == ["light.0", "light.a"])
        #expect(store.state("light.b") == nil)
    }

    @Test func entryIdentityIsStableAcrossUpdates() {
        let store = EntityStore()
        let early = store.entry("sensor.t") // observed before the snapshot exists
        store.replaceAll(with: [state("sensor.t", "20")])
        #expect(store.entry("sensor.t") === early)
        #expect(early.state?.state == "20")
    }

    @Test func onlyChangedEntityNotifiesObservers() async {
        let store = EntityStore()
        store.replaceAll(with: [state("light.a", "on"), state("light.b", "on")])
        let a = store.entry("light.a")
        let b = store.entry("light.b")
        nonisolated(unsafe) var aChanged = false
        nonisolated(unsafe) var bChanged = false
        withObservationTracking { _ = a.state } onChange: { aChanged = true }
        withObservationTracking { _ = b.state } onChange: { bChanged = true }
        store.apply(HAStateChange(entityID: "light.a", newState: state("light.a", "off")))
        // An identical snapshot must not notify anything.
        store.replaceAll(with: [state("light.a", "off"), state("light.b", "on")])
        #expect(aChanged)
        #expect(!bChanged)
    }

    @Test func snapshotRemovesVanishedEntities() {
        let store = EntityStore()
        store.replaceAll(with: [state("light.a", "on"), state("light.b", "on")])
        store.replaceAll(with: [state("light.a", "on")])
        #expect(store.entityIDs == ["light.a"])
        #expect(store.state("light.b") == nil)
    }

    @Test func parsesStateChangedEvent() throws {
        let event = try #require(HAEvent(json: ["event_type": "state_changed", "data": [
            "entity_id": "sensor.t",
            "old_state": ["entity_id": "sensor.t", "state": "20"],
            "new_state": ["entity_id": "sensor.t", "state": 21.5, "attributes": ["unit_of_measurement": "°C"], "last_changed": "2024-05-01T10:00:00.123456+00:00"],
        ]]))
        let change = try #require(HAStateChange(event: event))
        #expect(change.newState?.state == "21.5")
        #expect(change.newState?.unitOfMeasurement == "°C")
        #expect(change.newState?.lastChanged != nil)
        #expect(change.newState?.domain == "sensor")
    }
}
