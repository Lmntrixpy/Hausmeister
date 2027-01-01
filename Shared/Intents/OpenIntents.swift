import AppIntents
import Foundation
import HACore

/// Opens a dashboard in the app (official app: "Open Page").
struct OpenDashboardIntent: nonisolated AppIntent {
    static let title: LocalizedStringResource = "Dashboard öffnen"
    static let description = IntentDescription("Öffnet ein Dashboard in Hausmeister.")
    static let openAppWhenRun = true

    @Parameter(title: "Dashboard") var dashboard: DashboardAppEntity

    static var parameterSummary: some ParameterSummary { Summary("\(\.$dashboard) öffnen") }

    init() {}

    init(dashboardID: String) {
        dashboard = DashboardAppEntity(id: dashboardID, title: dashboardID, icon: nil)
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        DeepLinkRouter.shared.open(.dashboard(dashboard.target.id, view: nil), home: IntentBackend.home(of: dashboard.target))
        return .result()
    }
}

/// Opens an entity's details in the app.
struct OpenEntityIntent: nonisolated AppIntent {
    static let title: LocalizedStringResource = "Entität anzeigen"
    static let description = IntentDescription("Öffnet die Details einer Entität in Hausmeister.")
    static let openAppWhenRun = true

    @Parameter(title: "Entität") var entity: HAEntityAppEntity

    static var parameterSummary: some ParameterSummary { Summary("\(\.$entity) anzeigen") }

    init() {}

    init(entityID: String) {
        entity = HAEntityAppEntity(id: entityID, name: entityID, icon: nil, area: nil)
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        DeepLinkRouter.shared.open(.entity(entity.target.id), home: IntentBackend.home(of: entity.target))
        return .result()
    }
}

/// Just opens the app (control "Hausmeister öffnen").
nonisolated struct OpenAppIntent: AppIntent {
    static let title: LocalizedStringResource = "Hausmeister öffnen"
    static let openAppWhenRun = true
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult { .result() }
}
