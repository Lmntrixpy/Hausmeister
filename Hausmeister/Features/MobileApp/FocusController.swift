import AppIntents
import Foundation
import HACore
import Observation

/// The focus that is on, as the focus filter reports it: chooses the start dashboard (and its
/// home) and feeds the sensors.
@MainActor
@Observable
final class FocusController {
    static let shared = FocusController()

    private(set) var state = HAFocusState.load()

    private init() {}

    /// Start dashboard of the current focus in a home.
    func dashboard(in home: UUID) -> String? { state.focus?.dashboard(in: home) }

    /// The filter ran, or iOS was asked. Does nothing when it is the same focus as before.
    func apply(_ focus: HAFocus?) async {
        guard focus != state.focus else { return }
        let app = AppModel.current
        // The demo has one home and is left by hand only.
        let isDemo = HAServerStore().isDemoActive
        var changed = state
        let target = changed.apply(focus, openHome: app?.openHomeID ?? HAServerStore().loadHome()?.id)
        state = changed
        state.save()
        if let target, !isDemo, HAServerStore().home(target) != nil {
            if let app { app.open(home: target, byFocus: true) } else { HAServerStore().activate(target) }
        }
        await MobileAppService.shared.updateFocus(state.sensors)
    }

    /// Someone opened another home by hand.
    func homeChosen() {
        guard state.previousHome != nil else { return }
        state.homeChosen()
        state.save()
    }

    /// Catches up on a change iOS did not report, e.g. because the app was being updated.
    func refresh() async {
        do {
            await apply(try await HausmeisterFocusFilter.current.focus)
        } catch SetFocusFilterIntentError.notFound {
            await apply(nil)
        } catch {
            // No answer: what the filter said last still counts.
        }
    }
}
