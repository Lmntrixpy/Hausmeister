import Foundation
import Testing
@testable import HACore

@Suite("Readable automation and script configs")
struct ConfigDescriberTests {
    let describer = HAConfigDescriber(names: HAConfigNames(
        entity: { ["binary_sensor.door": "Tür", "light.hall": "Flurlicht", "sun.sun": "Sonne", "scene.night": "Nacht"][$0] ?? $0 },
        device: { $0 == "dev1" ? "Taster" : $0 },
        area: { $0 == "hall" ? "Flur" : $0 }
    ))

    @Test func automationWithNewKeys() throws {
        let config = try JSONValue.parse(Data("""
        {"alias": "Licht", "description": "Flur bei Bewegung", "mode": "restart",
         "triggers": [{"trigger": "state", "entity_id": "binary_sensor.door", "to": "on", "for": {"minutes": 2}},
                      {"trigger": "sun", "event": "sunset", "offset": "-00:30:00"},
                      {"trigger": "time", "at": "07:30:00", "weekday": ["mon", "fri"]}],
         "conditions": [{"condition": "or", "conditions": [{"condition": "state", "entity_id": "sun.sun", "state": "below_horizon"},
                                                          "{{ is_state('x', 'y') }}"]}],
         "actions": [{"action": "light.turn_on", "target": {"entity_id": "light.hall", "area_id": "hall"}, "data": {"brightness_pct": 50}},
                     {"delay": "00:05:00"},
                     {"if": [{"condition": "trigger", "id": "night"}], "then": [{"scene": "scene.night"}], "else": [{"stop": "Fertig"}]},
                     {"action": "notify.mobile", "enabled": false}]}
        """.utf8))
        let result = describer.automation(config)
        #expect(result.description == "Flur bei Bewegung")
        #expect(result.mode == "restart")
        #expect(result.triggers.count == 3)
        #expect(result.triggers[0].title.contains("Tür") && result.triggers[0].title.contains("„on“"))
        #expect(result.triggers[0].detail?.contains("2") == true)
        #expect(result.triggers[1].symbol == "sunset")
        #expect(result.triggers[2].detail != nil)
        #expect(result.conditions[0].groups.first?.steps.count == 2)
        #expect(result.actions[0].title == "light.turn_on")
        #expect(result.actions[0].detail?.contains("Flurlicht") == true && result.actions[0].detail?.contains("Flur") == true)
        #expect(result.actions[0].detail?.contains("brightness_pct: 50") == true)
        #expect(result.actions[1].symbol == "hourglass")
        #expect(result.actions[2].groups.map(\.steps.count) == [1, 1, 1])
        #expect(result.actions[2].groups[1].steps[0].title.contains("Nacht"))
        #expect(result.actions[3].disabled)
    }

    @Test func legacyKeysAndSingleItems() throws {
        let config = try JSONValue.parse(Data("""
        {"trigger": {"platform": "homeassistant", "event": "start"},
         "condition": {"condition": "numeric_state", "entity_id": "sensor.t", "above": 20, "below": 25},
         "action": {"service": "light.turn_off", "entity_id": "light.hall"}}
        """.utf8))
        let result = describer.automation(config)
        #expect(result.triggers.count == 1 && result.triggers[0].symbol == "house")
        #expect(result.conditions[0].title.contains("20") && result.conditions[0].title.contains("25"))
        #expect(result.actions[0].title == "light.turn_off")
        #expect(result.actions[0].detail == "Flurlicht")
    }

    @Test func scriptSequenceWithChooseAndRepeat() throws {
        let config = try JSONValue.parse(Data("""
        {"sequence": [{"choose": [{"conditions": [{"condition": "template", "value_template": "{{ true }}"}],
                                   "sequence": [{"event": "done"}]}],
                       "default": [{"wait_template": "{{ false }}", "timeout": 30}]},
                      {"repeat": {"count": 3, "sequence": [{"device_id": "dev1", "domain": "light", "type": "turn_on"}]}}],
         "mode": "queued"}
        """.utf8))
        let result = describer.script(config)
        #expect(result.mode == "queued")
        #expect(result.actions.count == 2)
        #expect(result.actions[0].groups.map(\.steps.count) == [2, 1])
        #expect(result.actions[1].title.contains("3"))
        #expect(result.actions[1].groups.last?.steps.first?.title.contains("Taster") == true)
    }

    @Test func unknownTypesStillShowSomething() throws {
        let trigger = describer.trigger(try JSONValue.parse(Data(#"{"trigger": "geo_location", "source": "x"}"#.utf8)), id: "t")
        #expect(trigger.title.contains("geo_location"))
        let action = describer.action(try JSONValue.parse(Data(#"{"something": 1}"#.utf8)), id: "a")
        #expect(!action.title.isEmpty)
    }

    @Test func deviceStepsInWords() throws {
        let trigger = describer.trigger(try JSONValue.parse(Data(#"{"trigger": "device", "device_id": "dev1", "entity_id": "light.hall", "type": "turned_on"}"#.utf8)), id: "t")
        #expect(trigger.title == "Taster · Flurlicht: wird eingeschaltet")
        let threshold = describer.trigger(try JSONValue.parse(Data(#"{"trigger": "device", "device_id": "dev1", "type": "temperature", "above": 30}"#.utf8)), id: "t")
        #expect(threshold.title == "Taster: Temperatur über 30")
        let gone = describer.action(try JSONValue.parse(Data(#"{"device_id": "deleted", "domain": "light", "type": "turn_off"}"#.utf8)), id: "a")
        #expect(gone.title == "Unbekanntes Gerät: ausschalten")
        let target = describer.action(try JSONValue.parse(Data(#"{"action": "switch.turn_on", "target": {"device_id": "deleted"}}"#.utf8)), id: "a")
        #expect(target.detail == "Unbekanntes Gerät")
    }

    @Test func statesAndWeekdaysAsShown() throws {
        let words = HAConfigDescriber(names: HAConfigNames(state: { _, value in value == "home" ? "Zuhause" : value }))
        let condition = words.condition(try JSONValue.parse(Data(#"{"condition": "state", "entity_id": "person.a", "state": "home"}"#.utf8)), id: "c")
        #expect(condition.title.contains("„Zuhause“"))
        #expect(words.weekdays(try JSONValue.parse(Data(#"["fri", "mon"]"#.utf8)))?.hasSuffix(Calendar.current.shortWeekdaySymbols[5]) == true)
        #expect(words.weekdays(try JSONValue.parse(Data(#"["mon","tue","wed","thu","fri","sat","sun"]"#.utf8))) == "täglich")
        let onlyDays = words.condition(try JSONValue.parse(Data(#"{"condition": "time", "weekday": ["mon"]}"#.utf8)), id: "c")
        #expect(onlyDays.title.hasPrefix("An diesen Tagen"))
        #expect(words.compact("{{ a\n   b }}") == "{{ a b }}")
    }

    @Test func durations() throws {
        #expect(describer.duration(.string("00:05:00")) != nil)
        #expect(describer.duration(.number(0)) == nil)
        #expect(describer.duration(nil) == nil)
        #expect(describer.duration(try JSONValue.parse(Data(#"{"hours": 1, "minutes": 30}"#.utf8))) != nil)
    }

    @Test func yaml() throws {
        let config = try JSONValue.parse(Data("""
        {"alias": "Test: Licht", "mode": "single", "triggers": [{"trigger": "state", "entity_id": ["a.b", "c.d"], "to": "on"}],
         "actions": [], "description": ""}
        """.utf8))
        let yaml = HAYAML.string(config)
        #expect(yaml.hasPrefix("alias: \"Test: Licht\""))
        #expect(yaml.contains("triggers:\n  - trigger: state\n    entity_id:\n      - a.b\n      - c.d\n    to: \"on\""))
        #expect(yaml.contains("actions: []"))
        #expect(yaml.contains("description: \"\""))
    }
}
