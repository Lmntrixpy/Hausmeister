import HACore
import HADashboard
import SwiftUI

/// What the menu bar can do in the focused window, published by its main view.
struct MainCommandActions {
    struct Dashboard: Identifiable {
        let id: String
        let title: String
    }

    let dashboards: [Dashboard]
    let selection: MainView.SidebarItem?
    let select: (MainView.SidebarItem) -> Void
    let reload: () -> Void
}

/// The view tabs of the dashboard shown in the focused window.
struct DashboardViewCommands {
    let titles: [String]
    let selectedIndex: Int?
    let select: (Int) -> Void
}

private struct MainCommandsKey: FocusedValueKey {
    typealias Value = MainCommandActions
}

private struct DashboardViewsKey: FocusedValueKey {
    typealias Value = DashboardViewCommands
}

extension FocusedValues {
    var mainCommands: MainCommandActions? {
        get { self[MainCommandsKey.self] }
        set { self[MainCommandsKey.self] = newValue }
    }

    var dashboardViews: DashboardViewCommands? {
        get { self[DashboardViewsKey.self] }
        set { self[DashboardViewsKey.self] = newValue }
    }
}

/// Window values: the dashboard a new window opens with.
struct DashboardWindow: Codable, Hashable {
    let urlPath: String
}

/// The iPad menu bar (and keyboard shortcuts with a hardware keyboard): File, Edit, View,
/// Window and Help get the app's commands, plus an "Ausführen" menu.
struct HausmeisterCommands: Commands {
    @FocusedValue(\.mainCommands) private var main
    @FocusedValue(\.dashboardViews) private var views
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL
    @AppStorage(AppearancePreference.storageKey) private var appearance: AppearancePreference = .system
    let kiosk: KioskController

    private static let digits: [KeyEquivalent] = ["1", "2", "3", "4", "5", "6", "7", "8", "9"]

    var body: some Commands {
        // Ablage
        CommandGroup(replacing: .newItem) {
            Button("Neues Fenster") { openWindow(id: HausmeisterApp.mainWindowID) }
                .keyboardShortcut("n")
        }
        CommandGroup(after: .newItem) {
            Divider()
            Button("Dashboard neu laden") { main?.reload() }
                .keyboardShortcut("r")
                .disabled(!isDashboard)
        }
        CommandGroup(replacing: .appSettings) {
            Button("Einstellungen …") { main?.select(.settings) }
                .keyboardShortcut(",")
                .disabled(main == nil)
        }

        // Bearbeiten
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Entitäten durchsuchen") { main?.select(.entities) }
                .keyboardShortcut("f")
                .disabled(main == nil)
        }

        // Darstellung
        SidebarCommands()
        CommandGroup(before: .sidebar) {
            Section {
                dashboardButtons(modifiers: .command) { main?.select(.dashboard($0.id)) }
            }
            Section {
                Button("Vorherige Ansicht") { stepView(-1) }
                    .keyboardShortcut("[")
                    .disabled(!canStepView(-1))
                Button("Nächste Ansicht") { stepView(1) }
                    .keyboardShortcut("]")
                    .disabled(!canStepView(1))
                if let views, views.titles.count > 1 {
                    Menu("Ansicht") {
                        ForEach(Array(views.titles.enumerated()), id: \.offset) { index, title in
                            Toggle(title, isOn: Binding(get: { views.selectedIndex == index }, set: { _ in views.select(index) }))
                        }
                    }
                }
            }
        }
        CommandGroup(after: .sidebar) {
            Picker("Erscheinungsbild", selection: $appearance) {
                ForEach(AppearancePreference.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            Toggle("Kiosk-Modus", isOn: Binding(get: { kiosk.settings.isEnabled }, set: { kiosk.settings.isEnabled = $0 }))
                .keyboardShortcut("k", modifiers: [.command, .shift])
        }

        // Fenster
        CommandGroup(before: .windowArrangement) {
            Menu("Dashboard in eigenem Fenster") {
                dashboardButtons(modifiers: [.command, .option]) { openWindow(value: DashboardWindow(urlPath: $0.id)) }
            }
            .disabled(main == nil)
            Divider()
        }

        // Ausführen
        CommandMenu("Ausführen") {
            ForEach(HARunnableKind.allCases) { kind in
                Button(kind.title) { main?.select(.runnables(kind)) }
                    .keyboardShortcut(Self.shortcut(kind), modifiers: [.command, .shift])
            }
            .disabled(main == nil)
            Divider()
            Button("Assist") { main?.select(.assist) }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(main == nil)
            Button("Benachrichtigungen") { main?.select(.notifications) }
                .keyboardShortcut("b", modifiers: [.command, .shift])
                .disabled(main == nil)
            Button("Favoriten") { main?.select(.favorites) }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(main == nil)
            Button("Entitäten") { main?.select(.entities) }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(main == nil)
            Button("Shell") { main?.select(.terminal) }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(main == nil)
        }

        // Hilfe
        CommandGroup(replacing: .help) {
            Button("Hausmeister-Hilfe") { openURL(AppLinks.repository.appending(path: "blob/main/README.md")) }
            Button("Problem melden …") { openURL(AppLinks.issues) }
            Divider()
            Button("Datenschutzerklärung") { openURL(AppLinks.privacyPolicy) }
            Button("Quellcode auf GitHub") { openURL(AppLinks.repository) }
        }
    }

    private var isDashboard: Bool {
        if case .dashboard? = main?.selection { return true }
        return false
    }

    /// The sidebar's first nine dashboards, with ⌘1 … ⌘9 (or the given modifiers).
    @ViewBuilder
    private func dashboardButtons(modifiers: EventModifiers, action: @escaping (MainCommandActions.Dashboard) -> Void) -> some View {
        ForEach(Array((main?.dashboards ?? []).enumerated()), id: \.element.id) { index, dashboard in
            if index < Self.digits.count {
                Button(dashboard.title) { action(dashboard) }
                    .keyboardShortcut(Self.digits[index], modifiers: modifiers)
            } else {
                Button(dashboard.title) { action(dashboard) }
            }
        }
    }

    private func canStepView(_ step: Int) -> Bool {
        guard let views, let index = views.selectedIndex else { return false }
        return views.titles.indices.contains(index + step)
    }

    private func stepView(_ step: Int) {
        guard let views, let index = views.selectedIndex, views.titles.indices.contains(index + step) else { return }
        views.select(index + step)
    }

    static func shortcut(_ kind: HARunnableKind) -> KeyEquivalent {
        switch kind {
        case .automation: "a"
        case .scene: "s"
        case .script: "x"
        }
    }
}
