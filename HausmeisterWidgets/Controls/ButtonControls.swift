import AppIntents
import HACore
import SwiftUI
import WidgetKit

// Button controls: run a script / scene / automation / button, open the app, a dashboard
// or an entity's details (official app: Script, Scene, Automation, Button, Open page,
// Open entity, Open Home Assistant).

@available(iOS 18.0, *)
struct RunControlConfiguration: nonisolated ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Ausführen"
    @Parameter(title: "Ausführen") var target: RunnableAppEntity?
}

@available(iOS 18.0, *)
struct RunControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "control.run", intent: RunControlConfiguration.self) { configuration in
            ControlWidgetButton(action: RunEntityIntent(entityID: configuration.target?.id ?? "")) {
                Label(configuration.target?.name ?? String(localized: "Ausführen"),
                      systemImage: configuration.target.map { EntityIcon.symbol(icon: $0.icon, state: nil, entityID: $0.id) } ?? "play.circle")
            }
            .disabled(configuration.target == nil)
        }
        .displayName("Skript oder Szene")
        .description("Führt ein Skript, eine Szene oder eine Automation aus.")
        .promptsForUserConfiguration()
    }
}

@available(iOS 18.0, *)
struct OpenDashboardControlConfiguration: nonisolated ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Dashboard"
    @Parameter(title: "Dashboard") var dashboard: DashboardAppEntity?
}

@available(iOS 18.0, *)
struct OpenDashboardControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "control.dashboard", intent: OpenDashboardControlConfiguration.self) { configuration in
            ControlWidgetButton(action: OpenDashboardIntent(dashboardID: configuration.dashboard?.id ?? "lovelace")) {
                Label(configuration.dashboard?.title ?? String(localized: "Dashboard"),
                      systemImage: configuration.dashboard?.icon.flatMap(EntityIcon.mdi) ?? "rectangle.grid.2x2")
            }
        }
        .displayName("Dashboard öffnen")
        .description("Öffnet ein Dashboard in Hausmeister.")
        .promptsForUserConfiguration()
    }
}

@available(iOS 18.0, *)
struct OpenEntityControlConfiguration: nonisolated ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Entität"
    @Parameter(title: "Entität") var entity: HAEntityAppEntity?
}

@available(iOS 18.0, *)
struct OpenEntityControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "control.entity", intent: OpenEntityControlConfiguration.self) { configuration in
            ControlWidgetButton(action: OpenEntityIntent(entityID: configuration.entity?.id ?? "")) {
                Label(configuration.entity?.name ?? String(localized: "Entität"),
                      systemImage: configuration.entity.map { EntityIcon.symbol(icon: $0.icon, state: nil, entityID: $0.id) } ?? "info.circle")
            }
            .disabled(configuration.entity == nil)
        }
        .displayName("Entität anzeigen")
        .description("Öffnet die Details einer Entität in Hausmeister.")
        .promptsForUserConfiguration()
    }
}

@available(iOS 18.0, *)
struct OpenAppControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "control.open") {
            ControlWidgetButton(action: OpenAppIntent()) {
                Label("Hausmeister", systemImage: "house.fill")
            }
        }
        .displayName("Hausmeister öffnen")
        .description("Öffnet die App.")
    }
}
