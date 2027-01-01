import HACore
import SwiftUI

/// Settings → Apple Watch: connection state and the favourites the watch shows first.
struct WatchSettingsView: View {
    private var sync: WatchSync { WatchSync.shared }
    @State private var catalog = HAWidgetCatalogStore.active?.load() ?? .empty

    var body: some View {
        Form {
            Section {
                LabeledContent("Status") {
                    Text(statusText)
                }
            } footer: {
                if sync.isPaired, !sync.isWatchAppInstalled, !sync.watchAppAsked {
                    Text("Installiere Hausmeister in der Watch-App des iPhone unter „Verfügbare Apps“. Danach öffne Hausmeister einmal auf der Watch.")
                } else {
                    Text("Die Watch bekommt Server und Anmeldung von diesem iPhone und fragt Home Assistant danach selbst ab, auch wenn das iPhone nicht in der Nähe ist.")
                }
            }
            Section {
                FavoriteEntityRows(ids: sync.favorites, catalog: catalog, update: update)
            } header: {
                Text("Favoriten")
            } footer: {
                Text("Erscheinen auf der Watch zuerst. Tippen schaltet oder führt aus, Wischen öffnet die Details.")
                if HAServerStore().homes().count > 1 { Text("Jedes Zuhause hat eigene Favoriten.") }
            }
        }
        .navigationTitle("Apple Watch")
        .toolbar { EditButton() }
        .onAppear { sync.activate() }
    }

    private var statusText: LocalizedStringKey {
        if !sync.isPaired { return "Keine Apple Watch gekoppelt" }
        // iOS reports a fresh install late; a watch that already asked us is clearly there.
        if !sync.isWatchAppInstalled, !sync.watchAppAsked { return "App nicht auf der Watch installiert" }
        return "Verbunden"
    }

    private func update(_ change: (inout [String]) -> Void) {
        var list = sync.favorites
        change(&list)
        sync.setFavorites(list)
    }
}
