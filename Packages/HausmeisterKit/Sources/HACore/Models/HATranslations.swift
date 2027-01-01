import Foundation

/// Backend translations (`frontend/get_translations`, category `entity_component`), used to
/// show entity states the way the HA frontend does ("on" → "Ein", window "on" → "Geöffnet").
public struct HATranslations: Sendable, Equatable {
    public let language: String
    private let resources: [String: String]

    public init(language: String, resources: [String: String]) {
        self.language = language
        self.resources = resources
    }

    public init(language: String, json: JSONValue) {
        self.language = language
        resources = (json["resources"]?.objectValue ?? [:]).compactMapValues(\.stringValue)
    }

    public static let empty = HATranslations(language: "en", resources: [:])

    public subscript(key: String) -> String? { resources[key] }

    /// The loaded resources whose key contains `fragment` (e.g. state texts for the widget catalogue).
    public func resources(containing fragment: String) -> [String: String] {
        resources.filter { $0.key.contains(fragment) }
    }

    /// Name of an integration (`component.<domain>.title`), as the frontend's `domainToName`.
    /// Any loaded translation by key.
    public func string(_ key: String) -> String? { resources[key] }

    public func domainName(_ domain: String) -> String { resources["component.\(domain).title"] ?? domain }

    /// Name of an entity type, e.g. `light` → "Licht"; readable even without a translation.
    public func entityTypeName(_ domain: String) -> String {
        resources["component.\(domain).entity_component._.name"] ?? resources["component.\(domain).title"]
            ?? domain.replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// Human-readable state, including unit and locale-aware number formatting.
    /// - Parameter precision: the entity's display precision from the entity registry (`dp`),
    ///   applied to numeric states like the frontend does.
    public func displayState(_ state: HAEntityState, precision: Int? = nil, locale: Locale = .current) -> String {
        switch state.state {
        case HAEntityState.unavailable: return String(localized: "Nicht verfügbar")
        case HAEntityState.unknown: return String(localized: "Unbekannt")
        default: break
        }
        if state.deviceClass == "timestamp" || state.domain == "tag", let date = HADate.parse(state.state) {
            return date.formatted(.relative(presentation: .named))
        }
        if let number = Double(state.state), state.attributes["unit_of_measurement"] != nil || ["sensor", "number", "input_number"].contains(state.domain) {
            let formatted = precision.map { number.formatted(.number.precision(.fractionLength(max(0, min($0, 10)))).locale(locale)) }
                ?? Self.format(number, original: state.state, locale: locale)
            if let unit = state.unitOfMeasurement, !unit.isEmpty {
                return unit == "%" ? "\(formatted) %" : "\(formatted) \(unit)"
            }
            return formatted
        }
        return translatedState(state.state, domain: state.domain, deviceClass: state.deviceClass) ?? state.state
    }

    public func translatedState(_ value: String, domain: String, deviceClass: String?) -> String? {
        if let deviceClass, let text = resources["component.\(domain).entity_component.\(deviceClass).state.\(value)"] {
            return text
        }
        return resources["component.\(domain).entity_component._.state.\(value)"]
    }

    /// Localised attribute value, e.g. climate `fan_mode` `auto` → "Automatisch".
    public func attributeValue(_ attribute: String, value: String, domain: String) -> String? {
        resources["component.\(domain).entity_component._.state_attributes.\(attribute).state.\(value)"]
    }

    /// Localised attribute name, e.g. `brightness` → "Helligkeit".
    public func attributeName(_ attribute: String, domain: String) -> String? {
        resources["component.\(domain).entity_component._.state_attributes.\(attribute).name"]
    }


    /// Keeps the precision HA sent (e.g. "21.50" → "21,50") but uses the locale's separators.
    static func format(_ number: Double, original: String, locale: Locale) -> String {
        let decimals = original.split(separator: ".").dropFirst().first.map { $0.filter(\.isNumber).count } ?? 0
        return number.formatted(.number.precision(.fractionLength(min(decimals, 6))).locale(locale))
    }
}
