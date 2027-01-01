import HACore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(WelcomeView.seenKey) private var welcomeSeen = false
    /// Set in a window opened for one dashboard.
    var initialDashboard: String?

    private let router = DeepLinkRouter.shared

    var body: some View {
        content
            // A link into another home (widget, notification, quick action): open that first;
            // its main view then takes the request.
            .onChange(of: router.pending, initial: true) { _, pending in
                guard let home = pending?.home, home != model.openHomeID else { return }
                if model.homes.contains(where: { $0.id == home }) { model.open(home: home) } else { router.discard() }
            }
    }

    @ViewBuilder
    private var content: some View {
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
                .onChange(of: session.client.config?.locationName, initial: true) { _, name in
                    if let name { model.rename(home: session.serverID, to: name) }
                }
        }
    }
}
