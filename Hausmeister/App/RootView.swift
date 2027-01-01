import HACore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(WelcomeView.seenKey) private var welcomeSeen = false
    /// Set in a window opened for one dashboard.
    var initialDashboard: String?

    var body: some View {
        switch model.phase {
        case .onboarding(.none) where !welcomeSeen:
            // First launch only: never again after "Weiter", and not on re-authentication.
            WelcomeView(onDemo: {
                welcomeSeen = true
                model.startDemo()
            }, onContinue: { withAnimation(.smooth) { welcomeSeen = true } })
                .appAccent(client: nil)
                .transition(.opacity)
        case .onboarding(let existing):
            OnboardingView(existingServer: existing)
                .id(existing?.id)
                .appAccent(client: nil)
        case .signedIn(let session):
            MainView(session: session, initialDashboard: initialDashboard)
                .id(ObjectIdentifier(session))
                .appAccent(client: session.client)
                .onChange(of: session.client.needsReauthentication) { _, needsLogin in
                    if needsLogin { model.requireReauthentication() }
                }
        }
    }
}
