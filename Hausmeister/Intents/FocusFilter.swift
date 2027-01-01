import AppIntents
import HACore

/// The filter in iOS Settings → Focus → a focus → Focus filters. iOS runs it when the focus
/// starts, and with empty values when it ends.
struct HausmeisterFocusFilter: nonisolated SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Dashboard und Fokus-Sensor"
    static let description = IntentDescription("Öffnet Hausmeister während dieses Fokus mit einem anderen Dashboard und meldet den Fokus an Home Assistant.")

    @Parameter(title: "Name des Fokus", description: "Steht im Sensor „Fokus-Name“. iOS verrät Apps den Namen nicht.") var name: String?
    @Parameter(title: "Start-Dashboard") var dashboard: DashboardAppEntity?

    nonisolated var focus: HAFocus? { HAFocus(name: name, dashboard: dashboard?.id) }

    nonisolated var displayRepresentation: DisplayRepresentation {
        let parts = [focus?.name, dashboard?.title].compactMap { $0 }
        guard !parts.isEmpty else { return "Nichts ausgewählt" }
        return DisplayRepresentation(title: "\(parts.joined(separator: " · "))")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await FocusController.shared.apply(focus)
        return .result()
    }
}
