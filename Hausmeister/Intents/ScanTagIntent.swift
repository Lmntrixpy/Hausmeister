import AppIntents
import HACore

/// Tags known to Home Assistant (`tag.*` entities).
nonisolated struct TagAppEntity: HACatalogAppEntity {
    static let domains: Set<String>? = ["tag"]
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "NFC-Tag"
    static let defaultQuery = TagQuery()

    let id: String
    let name: String
    let icon: String?
    let area: String?

    var displayRepresentation: DisplayRepresentation { Self.representation(name: name, id: id, icon: icon, area: area) }
}

nonisolated struct TagQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [TagAppEntity] { await TagAppEntity.resolve(identifiers) }
    func entities(matching string: String) async throws -> [TagAppEntity] { await TagAppEntity.matching(string) }
    func suggestedEntities() async throws -> [TagAppEntity] { await TagAppEntity.suggested() }
}

/// Reports a tag as scanned. Made for the "NFC" automation in Shortcuts, which reacts to any tag
/// without opening an app: iOS gives the links on Home Assistant's tags only to the official app.
struct ScanTagIntent: nonisolated AppIntent {
    static let title: LocalizedStringResource = "Tag als gescannt melden"
    static let description = IntentDescription("Löst in Home Assistant aus, was beim Scannen dieses Tags passieren soll. Für die Automation „NFC“ in der App Kurzbefehle.")

    @Parameter(title: "NFC-Tag") var tag: TagAppEntity

    static var parameterSummary: some ParameterSummary { Summary("\(\.$tag) als gescannt melden") }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard MobileAppPreferences.isEnabled else { throw TagError.notRegistered }
        guard let home = IntentBackend.home(of: tag.target) else { throw IntentError.homeNotFound(tag.name) }
        guard let id = try await IntentBackend.state(tag.target).attributes["tag_id"]?.stringValue else {
            throw IntentError.entityNotFound(tag.target.id)
        }
        guard await MobileAppService.shared.scanTag(id, home: home) else { throw TagError.notReported }
        return .result()
    }
}

nonisolated enum TagError: Error, CustomLocalizedStringResourceConvertible {
    case notRegistered, notReported

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notRegistered: "Dafür muss dieses Gerät in Home Assistant registriert sein (Einstellungen → Home-Assistant-App)."
        case .notReported: "Home Assistant hat den Tag nicht angenommen."
        }
    }
}
