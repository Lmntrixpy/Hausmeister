import SwiftUI

@main
struct HausmeisterApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppearancePreference.storageKey) private var appearance: AppearancePreference = .system

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                // Applies to the whole window including sheets; nil follows the system.
                .preferredColorScheme(appearance.colorScheme)
                .onOpenURL { DeepLinkRouter.shared.handle($0) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.sceneBecameActive() }
        }
    }
}
