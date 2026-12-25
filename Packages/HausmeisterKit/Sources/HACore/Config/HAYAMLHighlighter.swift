import Foundation

/// Splits YAML (as `HAYAML` writes it) into coloured spans per line, for an editor-like
/// read-only view. It understands the subset the emitter produces: indentation, list
/// dashes, `key:` pairs, plain and quoted scalars, `|-` block scalars and comments.
/// Jinja templates (`{{ }}`, `{% %}`) inside strings get their own colour.
public enum HAYAMLHighlighter {
    public enum Kind: Sendable, Equatable {
        case plain, key, string, number, keyword, template, punctuation, comment
    }

    public struct Span: Sendable, Equatable {
        public let kind: Kind
        public let text: String

        public init(_ kind: Kind, _ text: String) {
            self.kind = kind
            self.text = text
        }
    }

    public static func lines(_ yaml: String) -> [[Span]] {
        var result: [[Span]] = []
        /// Indentation of the key that opened a block scalar; deeper lines belong to it.
        var blockIndent: Int?
        for line in yaml.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            let indent = line.prefix { $0 == " " }.count
            if let open = blockIndent {
                if line.trimmingCharacters(in: .whitespaces).isEmpty || indent > open {
                    result.append(line.isEmpty ? [] : [Span(.plain, String(line.prefix(indent)))] + stringSpans(String(line.dropFirst(indent))))
                    continue
                }
                blockIndent = nil
            }
            let (spans, opensBlock) = highlight(line, indent: indent)
            if opensBlock { blockIndent = indent }
            result.append(spans)
        }
        return result
    }

    static func highlight(_ line: String, indent: Int) -> (spans: [Span], opensBlock: Bool) {
        var spans: [Span] = []
        var rest = Substring(line)
        if indent > 0 { spans.append(Span(.plain, String(rest.prefix(indent)))); rest = rest.dropFirst(indent) }
        if rest.hasPrefix("#") { return (spans + [Span(.comment, String(rest))], false) }
        while rest.hasPrefix("- ") || rest == "-" {
            spans.append(Span(.punctuation, String(rest.prefix(2))))
            rest = rest.dropFirst(min(2, rest.count))
        }
        if let (key, afterKey) = splitKey(rest) {
            spans.append(Span(.key, String(key)))
            spans.append(Span(.punctuation, ":"))
            var value = afterKey.dropFirst()
            if value.hasPrefix(" ") {
                spans.append(Span(.plain, " "))
                value = value.dropFirst()
            }
            if ["|", "|-", "|+", ">", ">-", ">+"].contains(value) {
                spans.append(Span(.punctuation, String(value)))
                return (spans, true)
            }
            spans += scalarSpans(String(value))
            return (spans, false)
        }
        spans += scalarSpans(String(rest))
        return (spans, false)
    }

    /// `key:` at the start, plain or double-quoted; returns the key and the rest from ":".
    static func splitKey(_ text: Substring) -> (Substring, Substring)? {
        if text.hasPrefix("\"") {
            var escaped = false
            var index = text.index(after: text.startIndex)
            while index < text.endIndex {
                let char = text[index]
                if escaped { escaped = false } else if char == "\\" { escaped = true } else if char == "\"" { break }
                index = text.index(after: index)
            }
            guard index < text.endIndex else { return nil }
            let afterQuote = text.index(after: index)
            guard afterQuote < text.endIndex, text[afterQuote] == ":" else { return nil }
            let rest = text[afterQuote...]
            guard rest.count == 1 || rest.dropFirst().hasPrefix(" ") else { return nil }
            return (text[..<afterQuote], rest)
        }
        guard let colon = text.range(of: ": ")?.lowerBound ?? (text.hasSuffix(":") ? text.index(before: text.endIndex) : nil) else { return nil }
        let key = text[..<colon]
        guard !key.isEmpty, !key.contains("{"), !key.hasPrefix("'") else { return nil }
        return (key, text[colon...])
    }

    static func scalarSpans(_ value: String) -> [Span] {
        if value.isEmpty { return [] }
        if value == "[]" || value == "{}" { return [Span(.punctuation, value)] }
        if ["true", "false", "null", "~"].contains(value) { return [Span(.keyword, value)] }
        if Double(value) != nil { return [Span(.number, value)] }
        return stringSpans(value)
    }

    /// A string with its templates split out.
    static func stringSpans(_ text: String) -> [Span] {
        var spans: [Span] = []
        var rest = Substring(text)
        while let open = rest.range(of: "{{") ?? rest.range(of: "{%") {
            let closer = rest[open.lowerBound...].hasPrefix("{{") ? "}}" : "%}"
            if open.lowerBound > rest.startIndex { spans.append(Span(.string, String(rest[..<open.lowerBound]))) }
            guard let close = rest.range(of: closer, range: open.upperBound..<rest.endIndex) else {
                spans.append(Span(.template, String(rest[open.lowerBound...])))
                return spans
            }
            spans.append(Span(.template, String(rest[open.lowerBound..<close.upperBound])))
            rest = rest[close.upperBound...]
        }
        if !rest.isEmpty { spans.append(Span(.string, String(rest))) }
        return spans
    }
}
