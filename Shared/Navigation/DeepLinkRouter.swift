import Foundation
import HACore
import Observation

/// Hands deep links (widget taps, "open" intents and controls) to the app's UI.
/// In the widget extension nobody observes it; intents that need the app declare
/// `openAppWhenRun`, so their `perform` runs in the app process.
@MainActor
@Observable
final class DeepLinkRouter {
    static let shared = DeepLinkRouter()

    /// The link the UI has not handled yet.
    var pending: HADeepLink?

    func open(_ link: HADeepLink) { pending = link }

    func handle(_ url: URL) {
        if let link = HADeepLink(url: url) { pending = link }
    }
}
