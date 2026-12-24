import Foundation
import Testing
@testable import HACore

@Suite("Automations, scenes and scripts")
struct RunnableTests {
    @Test func runCallsMatchTheFrontend() {
        let automation = HARunnableKind.automation.runCall("automation.example")
        #expect(automation.domain == "automation" && automation.service == "trigger")
        #expect(automation.data["skip_condition"] == true)
        #expect(automation.target["entity_id"] == "automation.example")
        #expect(HARunnableKind.scene.runCall("scene.example").service == "turn_on")
        #expect(HARunnableKind.script.runCall("script.example").service == "turn_on")
        #expect(HARunnableKind.script.stopCall("script.example")?.service == "turn_off")
        #expect(HARunnableKind.automation.stopCall("automation.example") == nil)
    }

    @Test func scriptRunRules() {
        func script(_ state: String, mode: String, current: Int = 0, max: Int? = nil) -> HAEntityState {
            var attributes: [String: JSONValue] = ["mode": .string(mode), "current": .number(Double(current))]
            if let max { attributes["max"] = .number(Double(max)) }
            return HAEntityState(entityID: "script.example", state: state, attributes: attributes)
        }
        #expect(script("off", mode: "single").scriptCanRun)
        #expect(!script("on", mode: "single", current: 1).scriptCanRun)
        #expect(script("on", mode: "restart", current: 1).scriptCanRun)
        #expect(script("on", mode: "queued", current: 1, max: 3).scriptCanRun)
        #expect(!script("on", mode: "parallel", current: 3, max: 3).scriptCanRun)
        #expect(!HAEntityState(entityID: "script.example", state: "unavailable").scriptCanRun)
    }

    @Test func filtersHiddenAndSortsByName() {
        let states = [
            HAEntityState(entityID: "scene.b", state: "2026-01-01T10:00:00+00:00", attributes: ["friendly_name": "Zubettgehen"]),
            HAEntityState(entityID: "scene.a", state: "unknown", attributes: ["friendly_name": "Abend"]),
            HAEntityState(entityID: "light.a", state: "on"),
        ]
        let sorted = HARunnableKind.scene.entities(in: states, registry: .empty)
        #expect(sorted.map(\.entityID) == ["scene.a", "scene.b"])
        #expect(sorted[1].lastRun != nil)
        #expect(sorted[0].lastRun == nil)
    }

    @Test func detectsScriptsWithRequiredFields() {
        let services: JSONValue = ["script": [
            "turn_on": ["fields": [:]],
            "with_input": ["fields": ["target": ["required": true, "selector": ["entity": [:]]]]],
            "optional_input": ["fields": ["speed": ["selector": ["number": [:]]]]],
        ]]
        #expect(HomeAssistantClient.scriptsWithRequiredFields(services) == ["with_input"])
    }
}
