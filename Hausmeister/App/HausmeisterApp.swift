import CoreSpotlight
import SwiftUI

@main
struct HausmeisterApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @State private var kiosk = KioskController.shared
    @State private var appLock = AppLockController()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppearancePreference.storageKey) private var appearance: AppearancePreference = .system

    static let mainWindowID = "main"

    var body: some Scene {
        WindowGroup(id: Self.mainWindowID) {
            window(initialDashboard: nil)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { model.sceneBecameActive() }
            if phase == .background {
                CloudSync.shared.sync()
                BackgroundRefresh.schedule()
            }
            appLock.scenePhaseChanged(phase)
        }
        .commands { HausmeisterCommands(kiosk: kiosk) }

        // iPad: a dashboard in its own window (menu "Fenster", ⌥⌘1 … ⌥⌘9).
        WindowGroup(for: DashboardWindow.self) { $target in
            window(initialDashboard: target?.urlPath)
        }
    }

    private func window(initialDashboard: String?) -> some View {
        RootView(initialDashboard: initialDashboard)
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
}
