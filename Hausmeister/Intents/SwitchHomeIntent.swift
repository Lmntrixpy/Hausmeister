import AppIntents
import HACore

/// Opens another signed-in home, as the switcher in the sidebar does. Stays in the background,
/// so that automations (arriving, a focus) can use it; the app shows the home when it is next
/// opened. Only in the app target: the widget extension has no `AppModel`.
struct SwitchHomeIntent: nonisolated AppIntent {
    static let title: LocalizedStringResource = "Zuhause wechseln"
    static let description = IntentDescription("Wechselt das in Hausmeister geöffnete Zuhause. Die App wird dabei nicht geöffnet.")

    @Parameter(title: "Zuhause") var home: HomeAppEntity

    static var parameterSummary: some ParameterSummary { Summary("Zu \(\.$home) wechseln") }

    @MainActor
    func perform() async throws -> some IntentResult {
        // Removed since the shortcut was made: never another home instead.
        guard let id = UUID(uuidString: home.id), let server = (IntentBackend.homes + HAServerStore().homes()).first(where: { $0.id == id }) else {
            throw IntentError.homeNotFound(home.name)
        }
        if let app = AppModel.current {
            app.open(home: id)
        } else if !server.isDemo {
            // Not started yet: it reads the choice then.
            HAServerStore().activate(id)
            HAServerStore().setDemoActive(false)
        }
        return .result()
    }
}
