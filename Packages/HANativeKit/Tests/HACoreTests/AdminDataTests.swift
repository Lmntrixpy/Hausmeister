import Foundation
import Testing
@testable import HACore

@Suite("Admin cards data")
struct AdminDataTests {
    private func flow(_ id: String, source: String, name: String? = nil) -> JSONValue {
        var context: [String: JSONValue] = ["source": .string(source)]
        if let name { context["title_placeholders"] = ["name": .string(name)] }
        return ["flow_id": .string(id), "handler": "example", "context": .object(context)]
    }

    @Test func appliesFlowSubscriptionMessages() {
        var flows = HADiscoveredFlow.apply([
            ["type": nil, "flow": flow("a", source: "zeroconf", name: "Drucker")],
            ["type": nil, "flow": flow("b", source: "user")],
        ], to: nil)
        #expect(flows.map(\.flowID) == ["a"])
        #expect(flows.first?.name == "Drucker")
        flows = HADiscoveredFlow.apply([["type": "added", "flow": flow("c", source: "bluetooth")]], to: flows)
        #expect(flows.map(\.flowID) == ["a", "c"])
        flows = HADiscoveredFlow.apply([["type": "removed", "flow_id": "a"]], to: flows)
        #expect(flows.map(\.flowID) == ["c"])
        #expect(HADiscoveredFlow.apply([], to: flows).isEmpty)
    }

    @Test func sortsAndTitlesRepairs() throws {
        let issues = [
            HARepairsIssue(json: ["domain": "demo", "issue_id": "old_config", "severity": "warning", "translation_key": "old_config",
                                  "translation_placeholders": ["name": "Beispiel"]])!,
            HARepairsIssue(json: ["domain": "demo", "issue_id": "ignored", "ignored": true])!,
            HARepairsIssue(json: ["domain": "demo", "issue_id": "broken_thing", "severity": "critical"])!,
        ]
        let visible = HARepairsIssue.visible(issues)
        #expect(visible.map(\.issueID) == ["broken_thing", "old_config"])
        let texts = ["component.demo.issues.old_config.title": "Veraltete Konfiguration für {name}"]
        #expect(visible[1].title(texts) == "Veraltete Konfiguration für Beispiel")
        #expect(visible[0].title(texts) == "Broken Thing")
    }
}
