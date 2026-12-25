import SwiftUI

/// Section in an entity's details: show the entity as a Live Activity on the Lock Screen
/// and in the Dynamic Island.
struct LiveActivitySection: View {
    let controller: LiveActivityController
    let entityID: String
    @State private var error: String?
    @AppStorage(PushServerClient.urlKey) private var pushServerURL = ""

    var body: some View {
        Section {
            if controller.isRunning(entityID) {
                Button("Live-Aktivität beenden", systemImage: "stop.circle") {
                    controller.stop(entityID)
                }
            } else {
                Button("Als Live-Aktivität anzeigen", systemImage: "platter.filled.top.iphone") {
                    do {
                        try controller.start(entityID)
                        error = nil
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
            }
        } footer: {
            if let error {
                Text(error).foregroundStyle(.red)
            } else if pushServerURL.isEmpty {
                Text("Zeigt den Zustand auf dem Sperrbildschirm und in der Dynamic Island. Er wird aktualisiert, solange Hausmeister verbunden ist.")
            } else {
                Text("Zeigt den Zustand auf dem Sperrbildschirm und in der Dynamic Island. Der Push-Server hält ihn aktuell, auch wenn Hausmeister geschlossen ist.")
            }
        }
    }
}
