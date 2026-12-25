import Foundation
import Testing
@testable import HACore

@Suite("YAML syntax colouring")
struct YAMLHighlighterTests {
    typealias Span = HAYAMLHighlighter.Span

    @Test func keyValueKinds() {
        let lines = HAYAMLHighlighter.lines("""
        alias: Licht
        enabled: true
        count: 3
        name: "on"
        list: []
        """)
        #expect(lines[0] == [Span(.key, "alias"), Span(.punctuation, ":"), Span(.plain, " "), Span(.string, "Licht")])
        #expect(lines[1].last == Span(.keyword, "true"))
        #expect(lines[2].last == Span(.number, "3"))
        #expect(lines[3].last == Span(.string, "\"on\""))
        #expect(lines[4].last == Span(.punctuation, "[]"))
    }

    @Test func listItemsAndNestedKeys() {
        let lines = HAYAMLHighlighter.lines("triggers:\n  - trigger: state\n    to: off")
        #expect(lines[0] == [Span(.key, "triggers"), Span(.punctuation, ":")])
        #expect(lines[1] == [Span(.plain, "  "), Span(.punctuation, "- "), Span(.key, "trigger"), Span(.punctuation, ":"),
                             Span(.plain, " "), Span(.string, "state")])
        #expect(lines[2].first == Span(.plain, "    "))
    }

    @Test func templatesInsideStrings() {
        let spans = HAYAMLHighlighter.stringSpans("Hallo {{ user }}!")
        #expect(spans == [Span(.string, "Hallo "), Span(.template, "{{ user }}"), Span(.string, "!")])
        #expect(HAYAMLHighlighter.stringSpans("{% if x %}") == [Span(.template, "{% if x %}")])
        #expect(HAYAMLHighlighter.stringSpans("{{ open") == [Span(.template, "{{ open")])
    }

    @Test func blockScalarLinesAreStrings() {
        let lines = HAYAMLHighlighter.lines("message: |-\n  Zeile: eins\n  {{ wert }}\nnext: 1")
        #expect(lines[0].last == Span(.punctuation, "|-"))
        #expect(lines[1] == [Span(.plain, "  "), Span(.string, "Zeile: eins")])
        #expect(lines[2].last == Span(.template, "{{ wert }}"))
        #expect(lines[3].first == Span(.key, "next"))
    }

    @Test func quotedKeysAndComments() {
        let lines = HAYAMLHighlighter.lines("\"a: b\": 1\n# Hinweis")
        #expect(lines[0].first == Span(.key, "\"a: b\""))
        #expect(lines[1] == [Span(.comment, "# Hinweis")])
    }

    @Test func emitterIndentsBlockScalarsUnderTheirKey() throws {
        let json = try JSONValue.parse(Data(#"{"actions": [{"data": {"message": "eins\nzwei"}}]}"#.utf8))
        let yaml = HAYAML.string(json)
        #expect(yaml.contains("message: |-\n        eins\n        zwei"))
        let highlighted = HAYAMLHighlighter.lines(yaml)
        #expect(highlighted.last?.last == Span(.string, "zwei"))
    }
}
