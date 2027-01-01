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

    private let services: JSONValue = ["script": [
        "turn_on": ["fields": ["variables": [:]]],
        "without_input": ["fields": [:]],
        "with_input": ["fields": [
            "target": ["name": "Lamp", "required": true, "selector": ["entity": ["multiple": true, "filter": [["domain": "light"], ["domain": ["switch"], "device_class": "outlet"]]]]],
            "more": ["name": "More", "collapsed": true, "fields": [
                "speed": ["default": 5, "selector": ["number": ["min": 1, "max": 10, "step": "any", "unit_of_measurement": "%"]]],
                "mode": ["selector": ["select": ["options": ["eco", ["value": "max", "label": "Full power"]]]]],
            ]],
            "extra": ["selector": ["object": [:]]],
        ]],
    ]]

    @Test func parsesScriptFields() throws {
        let scripts = HAScriptField.scripts(in: services)
        #expect(Set(scripts.keys) == ["with_input"])
        let fields = try #require(scripts["with_input"])
        #expect(fields.map(\.key) == ["target", "extra", "mode", "speed"])
        #expect(fields[0].name == "Lamp" && fields[0].isRequired)
        #expect(fields[1].selector == .raw)
        #expect(fields[2].selector == .select(options: [.init(value: "eco", label: "eco"), .init(value: "max", label: "Full power")], multiple: false, custom: false))
        #expect(fields[3].selector == .number(min: 1, max: 10, step: 1, unit: "%"))
        guard case .entity(let rule, multiple: true) = fields[0].selector else { Issue.record("no entity selector"); return }
        #expect(rule.domains == ["light", "switch"])
        #expect(rule.matches(HAEntityState(entityID: "light.a", state: "on"), platform: nil))
        #expect(!rule.matches(HAEntityState(entityID: "switch.a", state: "on"), platform: nil))
        #expect(rule.matches(HAEntityState(entityID: "switch.a", state: "on", attributes: ["device_class": "outlet"]), platform: nil))
    }

    @Test func scriptInputChecksAndConvertsValues() throws {
        var input = HAScriptInput(fields: try #require(HAScriptField.scripts(in: services)["with_input"]))
        #expect(input.variables == ["speed": 5])
        #expect(input.invalid.map(\.key) == ["target"])
        input.values["target"] = .array([])
        #expect(input.invalid.map(\.key) == ["target"])
        input.values["target"] = ["light.a"]
        input.values["speed"] = "2,5"
        input.values["extra"] = "{\"a\": 1}"
        #expect(input.invalid.isEmpty)
        #expect(input.variables == ["target": ["light.a"], "speed": 2.5, "extra": ["a": 1]])
        input.values["speed"] = "11"
        #expect(input.invalid.map(\.key) == ["speed"])
        input.values["speed"] = "fast"
        #expect(input.invalid.map(\.key) == ["speed"])

        let call = HARunnableKind.runScript("script.example", variables: ["a": 1])
        #expect(call.service == "turn_on" && call.data == ["variables": ["a": 1]])
        #expect(HARunnableKind.runScript("script.example", variables: [:]).data.isEmpty)
    }

    @Test func readsSpokenValues() throws {
        let fields = Dictionary(uniqueKeysWithValues: try #require(HAScriptField.scripts(in: services)["with_input"]).map { ($0.key, $0) })
        #expect(fields["speed"]?.value(from: " 3,5 ") == 3.5)
        #expect(fields["speed"]?.value(from: "12") == nil)
        #expect(fields["mode"]?.value(from: "full POWER") == "max")
        #expect(fields["mode"]?.value(from: "other") == nil)
        #expect(fields["target"]?.value(from: "light.a, light.b") == ["light.a", "light.b"])
        #expect(fields["target"]?.value(from: "lamp") == nil)
    }
}
