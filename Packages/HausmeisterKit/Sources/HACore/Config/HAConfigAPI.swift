import Foundation

extension HomeAssistantClient {
    /// `automation/config` (admin only): the automation as stored.
    public func automationConfig(_ entityID: String) async throws -> JSONValue {
        try await send(["type": "automation/config", "entity_id": .string(entityID)])["config"] ?? .null
    }

    /// `script/config` (admin only).
    public func scriptConfig(_ entityID: String) async throws -> JSONValue {
        try await send(["type": "script/config", "entity_id": .string(entityID)])["config"] ?? .null
    }

    /// `GET /api/config/scene/config/<id>` (admin only); `id` is the scene entity's `id`
    /// attribute (UI-created scenes only).
    public func sceneConfig(id: String) async throws -> JSONValue {
        try await rest.request("api/config/scene/config/\(id)")
    }
}

/// Minimal YAML for showing a config read-only, close to what the frontend's YAML editor
/// shows. Keys keep their stored order where the JSON parser kept it, otherwise sorted.
public enum HAYAML {
    public static func string(_ value: JSONValue) -> String {
        var lines: [String] = []
        emit(value, indent: 0, into: &lines, inline: nil)
        return lines.joined(separator: "\n")
    }

    private static func emit(_ value: JSONValue, indent: Int, into lines: inout [String], inline prefix: String?) {
        let pad = String(repeating: "  ", count: indent)
        switch value {
        case .object(let object):
            if object.isEmpty { append("{}", prefix: prefix, pad: pad, into: &lines); return }
            var first = true
            for key in orderedKeys(object) {
                let child = object[key]!
                let head = (first && prefix != nil ? prefix! : pad) + scalarKey(key) + ":"
                first = false
                if isScalar(child) || isEmptyCollection(child) {
                    // Block scalar lines are indented one level deeper than their key.
                    let keyIndent = String(repeating: " ", count: head.prefix { $0 == " " || $0 == "-" }.count)
                    lines.append(head + " " + scalar(child).replacingOccurrences(of: blockIndentMarker, with: keyIndent + "  "))
                } else {
                    lines.append(head)
                    emit(child, indent: indent + 1, into: &lines, inline: nil)
                }
            }
        case .array(let items):
            if items.isEmpty { append("[]", prefix: prefix, pad: pad, into: &lines); return }
            for item in items {
                if isScalar(item) || isEmptyCollection(item) {
                    lines.append(pad + "- " + scalar(item).replacingOccurrences(of: blockIndentMarker, with: pad + "    "))
                } else if case .object = item {
                    emit(item, indent: indent + 1, into: &lines, inline: pad + "- ")
                } else {
                    lines.append(pad + "-")
                    emit(item, indent: indent + 1, into: &lines, inline: nil)
                }
            }
        default:
            append(scalar(value), prefix: prefix, pad: pad, into: &lines)
        }
    }

    private static func append(_ text: String, prefix: String?, pad: String, into lines: inout [String]) {
        lines.append((prefix ?? pad) + text.replacingOccurrences(of: blockIndentMarker, with: pad + "  "))
    }

    /// Placeholder for a block scalar line's indentation, set once the key's depth is known.
    static let blockIndentMarker = "\u{1}"

    /// Common automation keys first, in the editor's order; the rest alphabetically.
    static let preferredOrder = ["id", "alias", "description", "trigger", "triggers", "platform", "condition", "conditions",
                                 "action", "actions", "service", "target", "data", "entity_id", "mode", "sequence"]

    static func orderedKeys(_ object: [String: JSONValue]) -> [String] {
        object.keys.sorted { lhs, rhs in
            let l = preferredOrder.firstIndex(of: lhs) ?? Int.max, r = preferredOrder.firstIndex(of: rhs) ?? Int.max
            return l != r ? l < r : lhs < rhs
        }
    }

    private static func isScalar(_ value: JSONValue) -> Bool {
        switch value {
        case .object, .array: false
        default: true
        }
    }

    private static func isEmptyCollection(_ value: JSONValue) -> Bool {
        switch value {
        case .object(let o): o.isEmpty
        case .array(let a): a.isEmpty
        default: false
        }
    }

    static func scalarKey(_ key: String) -> String {
        needsQuotes(key) ? quoted(key) : key
    }

    static func scalar(_ value: JSONValue) -> String {
        switch value {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .object(let o) where o.isEmpty: return "{}"
        case .array(let a) where a.isEmpty: return "[]"
        case .string(let s):
            if s.contains("\n") { return "|-\n" + s.split(separator: "\n", omittingEmptySubsequences: false).map { blockIndentMarker + $0 }.joined(separator: "\n") }
            return needsQuotes(s) ? quoted(s) : s
        default: return value.stringCoerced ?? ""
        }
    }

    static func needsQuotes(_ s: String) -> Bool {
        if s.isEmpty { return true }
        if ["true", "false", "null", "yes", "no", "on", "off", "~"].contains(s.lowercased()) { return true }
        if Double(s) != nil { return true }
        if let first = s.first, "-?:,[]{}#&*!|>'\"%@`".contains(first) { return true }
        return s.contains(": ") || s.contains(" #") || s.hasSuffix(":") || s.hasPrefix(" ") || s.hasSuffix(" ")
    }

    static func quoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
