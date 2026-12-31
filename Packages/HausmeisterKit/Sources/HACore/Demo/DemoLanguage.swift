import Foundation

/// Language of the demo home. Its names are server data, not app strings, so they live with
/// the demo instead of the string catalogue: `‹English|Deutsch|Français›` inside JSON text.
enum DemoLanguage: Int, Sendable {
    case en, de, fr

    static var current: DemoLanguage { DemoLanguage(code: Bundle.main.preferredLocalizations.first ?? "en") }

    init(code: String) {
        switch code.prefix(2) {
        case "de": self = .de
        case "fr": self = .fr
        default: self = .en
        }
    }

    var code: String {
        switch self {
        case .en: "en"
        case .de: "de"
        case .fr: "fr"
        }
    }

    /// Replaces every `‹en|de|fr›` with the text of this language.
    func resolve(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "‹"), let close = rest[open...].firstIndex(of: "›") {
            result += rest[..<open]
            let options = rest[rest.index(after: open)..<close].split(separator: "|", omittingEmptySubsequences: false)
            result += options.indices.contains(rawValue) ? options[rawValue] : (options.first ?? "")
            rest = rest[rest.index(after: close)...]
        }
        return result + rest
    }

    /// Localised JSON. The demo's texts are constants, so invalid JSON is a programming error
    /// (covered by `DemoServerTests`).
    func json(_ text: String) -> JSONValue {
        do {
            return try JSONValue.parse(resolve(text))
        } catch {
            assertionFailure("Invalid demo JSON: \(error)")
            return .null
        }
    }
}
