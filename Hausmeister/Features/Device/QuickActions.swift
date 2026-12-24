import HACore
import SwiftUI
import UIKit

/// Home Screen quick actions (long press on the app icon).
@MainActor
enum QuickActionManager {
    static let itemType = "hausmeister.quick-action"

    /// Publishes the actions for the signed-in server.
    static func apply(serverID: UUID, catalog: HAWidgetCatalog? = HAWidgetCatalogStore().load()) {
        guard let catalog else { return }
        let actions = HAQuickAction.resolve(chosen: HAQuickAction.load(serverID: serverID), catalog: catalog)
        UIApplication.shared.shortcutItems = actions.map { action in
            UIApplicationShortcutItem(
                type: itemType,
                localizedTitle: action.title(in: catalog),
                localizedSubtitle: action.kind == .run ? String(localized: "Ausführen") : nil,
                icon: UIApplicationShortcutIcon(systemImageName: action.symbol(in: catalog)),
                userInfo: ["kind": action.kind.rawValue as NSString, "target": action.target as NSString]
            )
        }
    }

    static func clear() {
        UIApplication.shared.shortcutItems = []
    }

    @discardableResult
    static func handle(_ item: UIApplicationShortcutItem) -> Bool {
        guard item.type == itemType,
              let kind = (item.userInfo?["kind"] as? String).flatMap(HAQuickAction.Kind.init(rawValue:)),
              let target = item.userInfo?["target"] as? String
        else { return false }
        switch kind {
        case .dashboard: DeepLinkRouter.shared.open(.dashboard(target, view: nil))
        case .run: DeepLinkRouter.shared.run(target)
        }
        return true
    }
}

/// Receives quick actions; SwiftUI has no scene API for them.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem { QuickActionManager.handle(item) }
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = QuickActionSceneDelegate.self
        return configuration
    }
}

final class QuickActionSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        completionHandler(QuickActionManager.handle(shortcutItem))
    }
}

struct QuickActionsSettingsView: View {
    let client: HomeAssistantClient
    @State private var chosen: [HAQuickAction]?
    @State private var catalog = HAWidgetCatalogStore().load() ?? .empty

    private var serverID: UUID { client.server.id }
    private var actions: [HAQuickAction] { HAQuickAction.resolve(chosen: chosen, catalog: catalog) }

    var body: some View {
        Form {
            Section {
                ForEach(actions) { action in
                    Label {
                        VStack(alignment: .leading) {
                            Text(action.title(in: catalog))
                            Text(action.kind == .run ? "Ausführen" : "Dashboard öffnen")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: action.symbol(in: catalog))
                    }
                }
                .onDelete { offsets in update { $0.remove(atOffsets: offsets) } }
                .onMove { from, to in update { $0.move(fromOffsets: from, toOffset: to) } }
                if actions.count < HAQuickAction.limit {
                    addMenu
                }
            } header: {
                Text("Auf dem App-Symbol")
            } footer: {
                Text("Halte das App-Symbol auf dem Home-Bildschirm gedrückt, um bis zu vier Dashboards, Skripte oder Szenen direkt zu öffnen oder auszuführen.")
            }
            if chosen != nil {
                Section {
                    Button("Standard wiederherstellen") { save(nil) }
                } footer: {
                    Text("Standard sind die ersten vier Dashboards der Seitenleiste.")
                }
            }
        }
        .navigationTitle("Schnellaktionen")
        .toolbar { EditButton() }
        .onAppear { chosen = HAQuickAction.load(serverID: serverID) }
    }

    private var addMenu: some View {
        Menu {
            Section("Dashboards") {
                ForEach(catalog.dashboards) { dashboard in
                    Button(dashboard.title) { add(HAQuickAction(kind: .dashboard, target: dashboard.id)) }
                }
            }
            Section("Skripte und Szenen") {
                ForEach(catalog.entities(domains: ["script", "scene", "automation"])) { entity in
                    Button {
                        add(HAQuickAction(kind: .run, target: entity.id))
                    } label: {
                        Label(entity.name, systemImage: EntityIcon.symbol(icon: entity.icon, state: nil, entityID: entity.id))
                    }
                }
            }
        } label: {
            Label("Hinzufügen", systemImage: "plus.circle.fill")
        }
    }

    private func add(_ action: HAQuickAction) {
        update { list in if !list.contains(action) { list.append(action) } }
    }

    /// Edits start from what is shown, so the defaults become an explicit list.
    private func update(_ change: (inout [HAQuickAction]) -> Void) {
        var list = actions
        change(&list)
        save(Array(list.prefix(HAQuickAction.limit)))
    }

    private func save(_ list: [HAQuickAction]?) {
        chosen = list
        HAQuickAction.save(list, serverID: serverID)
        QuickActionManager.apply(serverID: serverID, catalog: catalog)
    }
}
