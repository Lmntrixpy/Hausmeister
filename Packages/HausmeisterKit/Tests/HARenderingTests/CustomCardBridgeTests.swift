import Foundation
import HACore
import HADashboard
import Testing
@testable import HARendering

@Suite("Custom card bridge")
struct CustomCardBridgeTests {
    @Test func parsesRuntimeMessages() {
        #expect(CustomCardMessage(["type": "rendered"]) == .rendered)
        #expect(CustomCardMessage(["type": "size", "height": 132.5]) == .size(height: 132.5))
        #expect(CustomCardMessage(["type": "size", "height": -1]) == nil)
        #expect(CustomCardMessage(["type": "more-info", "entity_id": "light.a"]) == .moreInfo(entityID: "light.a"))
        #expect(CustomCardMessage(["type": "more-info", "entity_id": ""]) == nil)
        #expect(CustomCardMessage(["type": "navigate", "path": "/lovelace/1"]) == .navigate(path: "/lovelace/1"))
        // Only paths on the server – never a full URL smuggled in as path.
        #expect(CustomCardMessage(["type": "navigate", "path": "https://evil.example"]) == nil)
        #expect(CustomCardMessage(["type": "something-new"]) == nil)
        #expect(CustomCardMessage(["type": "action", "config": ["entity": "light.a"], "action": "hold"]) == .action(config: ["entity": "light.a"], action: "hold"))
    }

    @Test func reportedGridOptions() {
        let modern = CustomCardMessage(["type": "grid-options", "grid_options": ["columns": 6, "rows": 2, "min_rows": 1]])
        #expect(modern == .gridOptions(GridOptions(columns: .count(6), rows: .count(2), minRows: 1)))
        // Legacy getLayoutOptions() uses 4-column units.
        let legacy = CustomCardMessage(["type": "grid-options", "layout_options": ["grid_columns": 2]])
        #expect(legacy == .gridOptions(GridOptions(columns: .count(6))))
        #expect(CustomCardMessage(["type": "grid-options"]) == .gridOptions(nil))
    }

    @Test func reportedOptionsFeedSizing() {
        let card = DashboardParser().parse(["views": [["sections": [["cards": [["type": "custom:foo-card", "grid_options": ["rows": 3]]]]]]]]).views[0].sections[0].cards[0]
        #expect(CardSizing.size(of: card) == CardGridSize(columns: .count(12), rows: .count(3)))
        // Card reports 6 columns; the config's rows still win.
        let reported = GridOptions(columns: .count(6), rows: .count(1))
        #expect(CardSizing.size(of: card, reported: reported) == CardGridSize(columns: .count(6), rows: .count(3)))
    }

    @Test func actionsFollowFrontendDefaults() {
        // No hold_action → more-info on the card's entity (handle-action.ts).
        let config: JSONValue = ["entity": "light.a", "tap_action": ["action": "toggle"]]
        let hold = CustomCardMessage.resolveAction(config: config, action: "hold")
        #expect(hold.action.kind == .moreInfo(entity: nil))
        #expect(hold.entity == "light.a")
        #expect(CustomCardMessage.resolveAction(config: config, action: "tap").action.kind == .toggle)
        let camera = CustomCardMessage.resolveAction(config: ["camera_image": "camera.x"], action: "tap")
        #expect(camera.entity == "camera.x")
        let navigate = CustomCardMessage.resolveAction(config: ["tap_action": ["action": "navigate", "navigation_path": "/x"]], action: "tap")
        #expect(navigate.action.kind == .navigate(path: "/x"))
    }

    @Test func payloadIsJSON() throws {
        let payload = CustomCardPayload(config: ["type": "custom:x", "name": "A \"quoted\" </script>"], fillsCell: true, layout: "grid")
        let decoded = try JSONDecoder().decode(JSONValue.self, from: Data(payload.json.utf8))
        #expect(decoded["config"]?["name"]?.stringValue == "A \"quoted\" </script>")
        #expect(decoded["fill"]?.boolValue == true)
        #expect(decoded["layout"]?.stringValue == "grid")
    }

    @Test func originCheck() throws {
        let base = try #require(URL(string: "http://192.168.1.10:8123"))
        #expect(ExternalAuthProtocol.isSameOrigin(URL(string: "http://192.168.1.10:8123/lovelace"), as: base))
        #expect(!ExternalAuthProtocol.isSameOrigin(URL(string: "http://192.168.1.10:8124/"), as: base))
        #expect(!ExternalAuthProtocol.isSameOrigin(URL(string: "https://192.168.1.10:8123/"), as: base))
        #expect(ExternalAuthProtocol.isSameOrigin(scheme: "http", host: "192.168.1.10", port: 8123, as: base))
        let https = try #require(URL(string: "https://ha.example.org"))
        #expect(ExternalAuthProtocol.isSameOrigin(scheme: "https", host: "HA.example.org", port: 0, as: https))
        #expect(!ExternalAuthProtocol.isSameOrigin(scheme: "https", host: "evil.org", port: 443, as: https))
    }

    @Test func foundationObjectsBridgeToJSON() {
        let body: [String: Any] = ["type": "size", "height": NSNumber(value: 40), "flag": NSNumber(value: true), "list": [1, "a", NSNull()]]
        let json = JSONValue(any: body)
        #expect(json["height"] == .number(40))
        #expect(json["flag"] == .bool(true))
        #expect(json["list"] == .array([.number(1), .string("a"), .null]))
    }
}
