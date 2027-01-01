import AppIntents

/// Siri phrases and the app's tile in the Shortcuts app. Phrases are translated in
/// AppShortcuts.xcstrings; entity parameters use the catalogue's names.
struct HausmeisterShortcuts: AppShortcutsProvider {
    static let shortcutTileColor: ShortcutTileColor = .teal

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RunEntityIntent(),
            phrases: [
                "\(\.$target) mit \(.applicationName) ausführen",
                "Führe \(\.$target) mit \(.applicationName) aus",
            ],
            shortTitle: "Ausführen",
            systemImageName: "play.circle"
        )
        AppShortcut(
            intent: SwitchEntityIntent(),
            phrases: [
                "Schalte \(\.$entity) mit \(.applicationName)",
                "\(\.$entity) mit \(.applicationName) schalten",
            ],
            shortTitle: "Gerät schalten",
            systemImageName: "power"
        )
        AppShortcut(
            intent: GetEntityStateIntent(),
            phrases: [
                "Zustand von \(\.$entity) in \(.applicationName)",
                "Wie ist \(\.$entity) in \(.applicationName)",
            ],
            shortTitle: "Zustand abfragen",
            systemImageName: "info.circle"
        )
        AppShortcut(
            intent: OpenDashboardIntent(),
            phrases: [
                "Öffne \(\.$dashboard) in \(.applicationName)",
                "\(.applicationName) \(\.$dashboard) zeigen",
            ],
            shortTitle: "Dashboard öffnen",
            systemImageName: "rectangle.grid.2x2"
        )
        AppShortcut(
            intent: SwitchHomeIntent(),
            phrases: [
                "Wechsle in \(.applicationName) zu \(\.$home)",
                "\(.applicationName) zu \(\.$home) wechseln",
            ],
            shortTitle: "Zuhause wechseln",
            systemImageName: "house"
        )
        AppShortcut(
            intent: AskAssistIntent(),
            phrases: [
                "Frag Assist in \(.applicationName)",
                "Assist mit \(.applicationName) fragen",
            ],
            shortTitle: "Assist fragen",
            systemImageName: "bubble.left.and.text.bubble.right"
        )
        AppShortcut(
            intent: SetBrightnessIntent(),
            phrases: ["Helligkeit mit \(.applicationName) einstellen"],
            shortTitle: "Helligkeit einstellen",
            systemImageName: "sun.max"
        )
        AppShortcut(
            intent: SetTemperatureIntent(),
            phrases: ["Temperatur mit \(.applicationName) einstellen"],
            shortTitle: "Temperatur einstellen",
            systemImageName: "thermometer.medium"
        )
    }
}
