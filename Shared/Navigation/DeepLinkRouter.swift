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

    enum Request: Equatable {
        case open(HADeepLink)
        /// A script / scene / automation to run, from a Home Screen quick action.
        /// Deliberately not reachable through the URL scheme.
        case run(String)
    }

    struct Pending: Equatable {
        let request: Request
        /// The home it is meant for; the app switches there first. nil: the open one.
        let home: UUID?
    }

    /// What the UI has not handled yet.
    private(set) var pending: Pending?

    func open(_ link: HADeepLink, home: UUID? = nil) { pending = Pending(request: .open(link), home: home) }

    func run(_ entityID: String, home: UUID?) { pending = Pending(request: .run(entityID), home: home) }

    func handle(_ url: URL) {
        if let link = HADeepLink(url: url) { open(link, home: HADeepLink.home(of: url)) }
    }

    /// The pending request if it is meant for this home; it then counts as handled.
    func take(for home: UUID) -> Request? {
        guard let pending, pending.home == nil || pending.home == home else { return nil }
        self.pending = nil
        return pending.request
    }

    /// The home was removed: the request must not reach another one.
    func discard() { pending = nil }
}
