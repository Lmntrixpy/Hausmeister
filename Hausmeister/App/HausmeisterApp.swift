import CoreSpotlight
import SwiftUI

@main
struct HausmeisterApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @State private var kiosk = KioskController()
    @State private var appLock = AppLockController()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppearancePreference.storageKey) private var appearance: AppearancePreference = .system

    var body: some Scene {
        WindowGroup {
            RootView()
                .appLockCover()
                .environment(model)
                .environment(kiosk)
                .environment(appLock)
                // Applies to the whole window including sheets; nil follows the system.
                .preferredColorScheme(appearance.colorScheme)
                .onOpenURL { DeepLinkRouter.shared.handle($0) }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    if let url = SpotlightIndexer.link(from: activity) { DeepLinkRouter.shared.handle(url) }
                }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { model.sceneBecameActive() }
            appLock.scenePhaseChanged(phase)
        }
    }
}
