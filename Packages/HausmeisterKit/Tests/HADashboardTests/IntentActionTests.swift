import Foundation
import HACore
import Testing
@testable import HADashboard

@Suite("Service calls for widgets, controls and Shortcuts")
struct IntentActionTests {
    @Test func turnUsesDomainSpecificServices() {
        #expect(IntentActions.turn("light.a", on: true) == HAServiceCall(domain: "light", service: "turn_on", entityID: "light.a"))
        #expect(IntentActions.turn("cover.garage", on: false).service == "close_cover")
        #expect(IntentActions.turn("valve.water", on: true).service == "open_valve")
        #expect(IntentActions.turn("lock.door", on: true).service == "unlock")
        #expect(IntentActions.turn("lock.door", on: false).service == "lock")
        #expect(IntentActions.turn("vacuum.robo", on: true).service == "start")
        let group = IntentActions.turn("group.all", on: false)
        #expect(group.domain == "homeassistant" && group.service == "turn_off")
    }

    @Test func toggleFollowsCurrentState() {
        #expect(IntentActions.toggle("switch.a", currentState: "off").service == "turn_on")
        #expect(IntentActions.toggle("switch.a", currentState: "on").service == "turn_off")
        #expect(IntentActions.toggle("cover.a", currentState: "closed").service == "open_cover")
        #expect(IntentActions.toggle("lock.a", currentState: "locked").service == "unlock")
        #expect(IntentActions.toggle("vacuum.a", currentState: "cleaning").service == "return_to_base")
    }

    @Test func runMatchesTheRunnableKind() {
        #expect(IntentActions.run("script.good_night").service == "turn_on")
        #expect(IntentActions.run("scene.movie").domain == "scene")
        let automation = IntentActions.run("automation.lights")
        #expect(automation.service == "trigger" && automation.data["skip_condition"] == true)
        #expect(IntentActions.run("button.restart").service == "press")
        #expect(IntentActions.run("input_button.bell").domain == "input_button")
    }

    @Test func brightnessTemperatureCoverLock() {
        #expect(IntentActions.brightness("light.a", percent: 40).data["brightness_pct"] == 40)
        #expect(IntentActions.brightness("light.a", percent: 150).data["brightness_pct"] == 100)
        #expect(IntentActions.brightness("light.a", percent: 0).service == "turn_off")
        #expect(IntentActions.temperature("climate.living", value: 21.5).data["temperature"] == 21.5)
        #expect(IntentActions.temperature("water_heater.boiler", value: 55).domain == "water_heater")
        #expect(IntentActions.cover("cover.a", .stop).service == "stop_cover")
        #expect(IntentActions.cover("valve.a", .open).service == "open_valve")
        #expect(IntentActions.lock("lock.a", .open).service == "open")
    }

    @Test func performParsesActionAndJSON() throws {
        let call = try IntentActions.perform(action: " light.turn_on ", json: #"{"brightness_pct": 30}"#, entityIDs: ["light.a", "light.b"])
        #expect(call.domain == "light" && call.service == "turn_on")
        #expect(call.data == ["brightness_pct": 30])
        #expect(call.target == ["entity_id": ["light.a", "light.b"]])
        #expect(try IntentActions.perform(action: "notify.notify", json: "", entityIDs: []).data.isEmpty)
        #expect(throws: IntentActions.ParseError.invalidAction("light")) { try IntentActions.perform(action: "light", json: nil, entityIDs: []) }
        #expect(throws: IntentActions.ParseError.invalidJSON) { try IntentActions.perform(action: "a.b", json: "[1]", entityIDs: []) }
        #expect(throws: IntentActions.ParseError.invalidJSON) { try IntentActions.perform(action: "a.b", json: "{nope", entityIDs: []) }
    }

    @Test func isOnForControls() {
        func state(_ id: String, _ value: String) -> HAEntityState {
            HAEntityState(json: ["entity_id": .string(id), "state": .string(value), "attributes": [:]])!
        }
        #expect(IntentActions.isOn(state("light.a", "on")))
        #expect(!IntentActions.isOn(state("light.a", "unavailable")))
        #expect(IntentActions.isOn(state("cover.a", "opening")))
        #expect(!IntentActions.isOn(state("cover.a", "closing")))
        #expect(!IntentActions.isOn(state("lock.a", "locked")))
        #expect(!IntentActions.isOn(nil))
    }
}
