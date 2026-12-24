import CoreSpotlight
import HACore
import os
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Entities and dashboards in the system search. The index lives on the device; a result
/// opens the entity's details or the dashboard (`hausmeister://` link as identifier).
enum SpotlightIndexer {
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: HASpotlightEntry.storageKey) as? Bool ?? true
    }

    static func update(_ catalog: HAWidgetCatalog) {
        guard isEnabled else { return }
        let entries = HASpotlightEntry.entries(from: catalog)
        Task.detached(priority: .utility) {
            var thumbnails: [String: Data] = [:]
            let items = entries.map { entry -> CSSearchableItem in
                let attributes = CSSearchableItemAttributeSet(contentType: .content)
                attributes.title = entry.title
                attributes.contentDescription = entry.subtitle
                attributes.keywords = entry.keywords
                if thumbnails[entry.symbol] == nil { thumbnails[entry.symbol] = thumbnail(entry.symbol) }
                attributes.thumbnailData = thumbnails[entry.symbol]
                return CSSearchableItem(uniqueIdentifier: entry.identifier, domainIdentifier: entry.domain.rawValue, attributeSet: attributes)
            }
            let index = CSSearchableIndex.default()
            do {
                try await index.deleteAllSearchableItems()
                try await index.indexSearchableItems(items)
            } catch {
                HALog.entities.error("Spotlight indexing failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    static func clear() {
        CSSearchableIndex.default().deleteAllSearchableItems { _ in }
    }

    nonisolated private static func thumbnail(_ symbol: String) -> Data? {
        let configuration = UIImage.SymbolConfiguration(pointSize: 44, weight: .semibold)
        let image = UIImage(systemName: symbol, withConfiguration: configuration)?
            .withTintColor(UIColor(red: 0, green: 0.604, blue: 0.78, alpha: 1), renderingMode: .alwaysOriginal)
        return image?.pngData()
    }

    /// The deep link of a tapped search result.
    static func link(from activity: NSUserActivity) -> URL? {
        (activity.userInfo?[CSSearchableItemActivityIdentifier] as? String).flatMap(URL.init(string:))
    }
}

struct SpotlightSettingsView: View {
    @AppStorage(HASpotlightEntry.storageKey) private var enabled = true

    var body: some View {
        Form {
            Section {
                Toggle("In Spotlight anzeigen", isOn: $enabled)
            } footer: {
                Text("Geräte, Sensoren, Skripte, Szenen und Dashboards lassen sich über die Suche auf dem Home-Bildschirm finden. Ein Treffer öffnet die Details oder das Dashboard. Der Suchindex bleibt auf diesem Gerät.")
            }
        }
        .navigationTitle("Spotlight")
        .onChange(of: enabled) { _, on in
            if on, let catalog = HAWidgetCatalogStore().load() { SpotlightIndexer.update(catalog) } else if !on { SpotlightIndexer.clear() }
        }
    }
}
