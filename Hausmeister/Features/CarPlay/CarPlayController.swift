import CarPlay
import HACore
import HADashboard
import Observation
import os
import UIKit

/// CarPlay's own scene. It exists next to the iPhone's window, or alone when the app is only
/// open in the car.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var controller: CarPlayController?

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController) {
        controller = CarPlayController(interfaceController)
        controller?.start()
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        controller?.stop()
        controller = nil
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        AppModel.current?.session?.client.resume()
    }
}

/// Scenes, garage doors and locks of the open home as CarPlay lists. What they contain and what
/// a tap does is in `HACarPlay`; the states are the app's live ones.
@MainActor
final class CarPlayController {
    /// What the screens are made of. States are compared too, so equal content is not sent again.
    private struct Content: Equatable {
        struct Row: Equatable {
            let id: String
            let title: String
            let detail: String
            let symbol: String
        }

        var tabs: [Tab] = []
        var emptyTitle = ""
        var emptyText = ""
    }

    private struct Tab: Equatable {
        let id: String
        let title: String
        let symbol: String
        var rows: [Content.Row]
    }

    private static let homesTab = "homes"

    private let interface: CPInterfaceController
    private let tabBar = CPTabBarTemplate(templates: [])
    private var lists: [String: CPListTemplate] = [:]
    private var items: [String: CPListItem] = [:]
    private var shown: Content?
    private var isRunning = false
    /// CarPlay raises an exception for every failure nobody takes, e.g. an alert over another one.
    private static let ignore: @Sendable (Bool, Error?) -> Void = { _, error in
        if let error { HALog.entities.error("CarPlay: \(error.localizedDescription, privacy: .public)") }
    }

    init(_ interface: CPInterfaceController) { self.interface = interface }

    func start() {
        isRunning = true
        NotificationCenter.default.addObserver(self, selector: #selector(choiceChanged), name: .carPlayChoiceDidChange, object: nil)
        AppModel.current?.session?.client.resume()
        refresh()
        interface.setRootTemplate(tabBar, animated: false, completion: Self.ignore)
    }

    func stop() {
        isRunning = false
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func choiceChanged() { refresh() }

    // MARK: Content

    /// Shows the current content and waits for the next change of anything it was made from.
    private func refresh() {
        guard isRunning else { return }
        let content = withObservationTracking { self.content() } onChange: { [weak self] in
            Task { @MainActor in
                // States often change several at a time, and the car's display is slow.
                try? await Task.sleep(for: .milliseconds(500))
                self?.refresh()
            }
        }
        show(content)
    }

    private func content() -> Content {
        guard let app = AppModel.current, let session = app.session else {
            return Content(emptyTitle: String(localized: "Nicht angemeldet"), emptyText: String(localized: "Öffne Hausmeister auf dem iPhone und melde dich an."))
        }
        let client = session.client
        let catalog = Self.catalog(client)
        let entities = HACarPlay.entities(chosen: HACarPlay.load(serverID: session.serverID), in: catalog)
        let isConnected = client.connectionState.isConnected
        var tabs = HACarPlay.Kind.allCases.compactMap { kind -> Tab? in
            let rows = entities.filter { HACarPlay.kind(of: $0) == kind }.prefix(CPListTemplate.maximumItemCount).map { entity in
                // Scenes and buttons have no state worth showing, only the time of the last run.
                let state = kind == .run ? nil : client.entities.state(entity.id)
                let text = kind == .run ? nil : state.flatMap { isConnected ? client.displayState($0) : nil } ?? "—"
                return Content.Row(id: entity.id, title: entity.name, detail: [text, entity.area].compactMap { $0 }.joined(separator: " · "),
                                   symbol: HACarPlay.symbol(of: entity, state: state))
            }
            return rows.isEmpty ? nil : Tab(id: kind.rawValue, title: kind.title, symbol: kind.symbol, rows: Array(rows))
        }
        if app.homes.count > 1, !app.isDemo {
            tabs.append(Tab(id: Self.homesTab, title: String(localized: "Zuhause"), symbol: "house", rows: app.homes.map { home in
                Content.Row(id: home.id.uuidString, title: home.name,
                            detail: home.id == session.serverID ? String(localized: "Geöffnet") : "",
                            symbol: home.id == session.serverID ? "checkmark.circle.fill" : "house")
            }))
        }
        return Content(tabs: tabs, emptyTitle: String(localized: "Nichts ausgewählt"),
                       emptyText: String(localized: "Wähle in Hausmeister auf dem iPhone unter Einstellungen → CarPlay aus, was hier erscheint."))
    }

    /// The catalogue the app last wrote; before the first one, the live data.
    private static func catalog(_ client: HomeAssistantClient) -> HAWidgetCatalog {
        if let stored = HAWidgetCatalogStore(serverID: client.server.id).load() { return stored }
        let store = client.entities
        return .make(states: store.entityIDs.compactMap(store.state), registry: client.registry, translations: client.translations, dashboards: [])
    }

    private func show(_ content: Content) {
        guard content != shown else { return }
        let old = shown
        shown = content
        guard !content.tabs.isEmpty else {
            let list = CPListTemplate(title: "Hausmeister", sections: [])
            list.tabTitle = "Hausmeister"
            list.tabImage = UIImage(systemName: "house")
            list.emptyViewTitleVariants = [content.emptyTitle]
            list.emptyViewSubtitleVariants = [content.emptyText]
            lists = [:]
            items = [:]
            tabBar.updateTemplates([list])
            return
        }
        for tab in content.tabs {
            let before = old?.tabs.first { $0.id == tab.id }
            if before == tab, lists[tab.id] != nil { continue }
            let list = lists[tab.id] ?? CPListTemplate(title: tab.title, sections: [])
            list.tabTitle = tab.title
            list.tabImage = UIImage(systemName: tab.symbol)
            lists[tab.id] = list
            if let before, before.rows.map(\.id) == tab.rows.map(\.id) {
                // Only texts changed: the list keeps its position.
                for (row, oldRow) in zip(tab.rows, before.rows) where row != oldRow { update(item(row, in: tab), with: row) }
            } else {
                for row in tab.rows { items[key(row, tab)] = nil }
                list.updateSections([CPListSection(items: tab.rows.map { item($0, in: tab) })])
            }
        }
        let ids = content.tabs.prefix(CPTabBarTemplate.maximumTabCount).map(\.id)
        if old == nil || old?.tabs.prefix(CPTabBarTemplate.maximumTabCount).map(\.id) != ids {
            lists = lists.filter { id, _ in content.tabs.contains { $0.id == id } }
            tabBar.updateTemplates(ids.compactMap { lists[$0] })
        }
    }

    private func key(_ row: Content.Row, _ tab: Tab) -> String { "\(tab.id)/\(row.id)" }

    private func item(_ row: Content.Row, in tab: Tab) -> CPListItem {
        if let item = items[key(row, tab)] { return item }
        let item = CPListItem(text: row.title, detailText: row.detail, image: image(row.symbol))
        let isHome = tab.id == Self.homesTab
        item.handler = { [weak self] _, completion in
            nonisolated(unsafe) let completion = completion
            Task { @MainActor in
                if isHome { self?.openHome(row.id) } else { await self?.select(row.id) }
                completion()
            }
        }
        items[key(row, tab)] = item
        return item
    }

    private func update(_ item: CPListItem, with row: Content.Row) {
        item.setText(row.title)
        item.setDetailText(row.detail)
        item.setImage(image(row.symbol))
    }

    private func image(_ symbol: String) -> UIImage? {
        UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: CPListItem.maximumImageSize.height * 0.6))
    }

    // MARK: Actions

    private func openHome(_ id: String) {
        UUID(uuidString: id).map { AppModel.current?.open(home: $0) }
    }

    /// Decides with the state at the moment of the tap, not with the one drawn.
    private func select(_ entityID: String) async {
        guard let client = AppModel.current?.session?.client else { return }
        let name = Self.catalog(client).entity(entityID)?.name ?? entityID
        guard client.connectionState.isConnected else {
            client.resume()
            return alert(String(localized: "Keine Verbindung zu Home Assistant"))
        }
        guard !client.needsInput(entityID) else { return alert(String(localized: "„\(name)“ braucht Eingaben. Starte es auf dem iPhone.")) }
        guard let action = HACarPlay.action(for: entityID, state: client.entities.state(entityID)) else {
            return alert(String(localized: "„\(name)“ ist nicht verfügbar"))
        }
        guard let confirmation = action.confirmation else { return await run(action.call, name: name, client: client) }
        let (title, button) = switch confirmation {
        case .open: (String(localized: "„\(name)“ öffnen?"), String(localized: "Öffnen"))
        case .unlock: (String(localized: "„\(name)“ aufschließen?"), String(localized: "Aufschließen"))
        }
        present(CPAlertTemplate(titleVariants: [title], actions: [
            CPAlertAction(title: String(localized: "Abbrechen"), style: .cancel) { [weak self] _ in self?.dismissAlert() },
            CPAlertAction(title: button, style: .default) { [weak self] _ in
                self?.dismissAlert()
                Task { await self?.run(action.call, name: name, client: client) }
            },
        ]))
    }

    private func run(_ call: HAServiceCall, name: String, client: HomeAssistantClient) async {
        do {
            try await client.callService(call)
        } catch {
            alert(String(localized: "„\(name)“ fehlgeschlagen"))
        }
    }

    private func alert(_ text: String) {
        present(CPAlertTemplate(titleVariants: [text], actions: [
            CPAlertAction(title: "OK", style: .default) { [weak self] _ in self?.dismissAlert() },
        ]))
    }

    /// CarPlay shows one alert at a time.
    private func present(_ template: CPAlertTemplate) {
        guard interface.presentedTemplate != nil else { return interface.presentTemplate(template, animated: true, completion: Self.ignore) }
        interface.dismissTemplate(animated: false) { [weak self] _, _ in
            self?.interface.presentTemplate(template, animated: true, completion: Self.ignore)
        }
    }

    private func dismissAlert() { interface.dismissTemplate(animated: true, completion: Self.ignore) }
}

extension Notification.Name {
    /// The entries for CarPlay were changed in the settings.
    static let carPlayChoiceDidChange = Notification.Name("Hausmeister.carPlayChoiceDidChange")
}
