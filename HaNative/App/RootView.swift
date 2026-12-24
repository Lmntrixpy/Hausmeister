import HACore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.phase {
        case .onboarding(let existing):
            OnboardingView(existingServer: existing)
                .id(existing?.id)
        case .signedIn(let session):
            MainView(session: session)
                .id(session.id)
                .onChange(of: session.client.needsReauthentication) { _, needsLogin in
                    if needsLogin { model.requireReauthentication() }
                }
        }
    }
}
