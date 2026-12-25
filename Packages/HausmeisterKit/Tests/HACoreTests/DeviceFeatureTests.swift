import Foundation
import Testing
@testable import HACore

@Suite("Kiosk mode, app lock, quick actions, Spotlight")
struct DeviceFeatureTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func calendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func at(hour: Int) -> Date {
        calendar().date(from: DateComponents(year: 2026, month: 12, day: 24, hour: hour, minute: 30))!
    }

    @Test func kioskIdleTimers() {
        var settings = KioskSettings()
        #expect(settings.idleState(lastInteraction: start, now: start.addingTimeInterval(3600)) == .init(returnHome: false, dim: false))
        settings.isEnabled = true
        settings.returnHomeAfterMinutes = 2
        settings.dimAfterMinutes = 5
        #expect(settings.idleState(lastInteraction: start, now: start.addingTimeInterval(60)) == .init(returnHome: false, dim: false))
        #expect(settings.idleState(lastInteraction: start, now: start.addingTimeInterval(120)) == .init(returnHome: true, dim: false))
        #expect(settings.idleState(lastInteraction: start, now: start.addingTimeInterval(300)) == .init(returnHome: true, dim: true))
        settings.returnHomeAfterMinutes = 0
        #expect(!settings.idleState(lastInteraction: start, now: start.addingTimeInterval(9000)).returnHome)
    }

    @Test func kioskDimsOnlyAtNightWhenAsked() {
        var settings = KioskSettings()
        settings.isEnabled = true
        settings.dimAfterMinutes = 1
        settings.dimOnlyAtNight = true
        let day = at(hour: 14), night = at(hour: 23), early = at(hour: 5)
        #expect(!settings.idleState(lastInteraction: day.addingTimeInterval(-600), now: day, calendar: calendar()).dim)
        #expect(settings.idleState(lastInteraction: night.addingTimeInterval(-600), now: night, calendar: calendar()).dim)
        #expect(settings.idleState(lastInteraction: early.addingTimeInterval(-600), now: early, calendar: calendar()).dim)
    }

    @Test func settingsRoundTripThroughDefaults() throws {
        let name = "test.kiosk.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(KioskSettings.load(from: defaults) == KioskSettings())
        var kiosk = KioskSettings()
        kiosk.isEnabled = true
        kiosk.dimLevel = 0.6
        kiosk.save(to: defaults)
        #expect(KioskSettings.load(from: defaults) == kiosk)
        var lock = AppLockSettings()
        lock.isEnabled = true
        lock.graceMinutes = 5
        lock.save(to: defaults)
        #expect(AppLockSettings.load(from: defaults) == lock)
    }

    @Test func kioskSettingsFromBeforeTheDashboardChoiceStillLoad() throws {
        let saved = #"{"isEnabled":true,"keepScreenOn":true,"returnHomeAfterMinutes":2,"dimAfterMinutes":0,"dimLevel":0.8,"dimOnlyAtNight":false,"requireAuthenticationToExit":true}"#
        let settings = try JSONDecoder().decode(KioskSettings.self, from: Data(saved.utf8))
        #expect(settings.isEnabled)
        #expect(settings.dashboard == nil)
        var chosen = settings
        chosen.dashboard = "dashboard-wall"
        let decoded = try JSONDecoder().decode(KioskSettings.self, from: JSONEncoder().encode(chosen))
        #expect(decoded.dashboard == "dashboard-wall")
    }

    @Test func appLockGracePeriod() {
        var lock = AppLockSettings()
        #expect(!lock.requiresUnlock(backgroundedAt: nil, now: start))
        lock.isEnabled = true
        #expect(lock.requiresUnlock(backgroundedAt: nil, now: start))
        #expect(lock.requiresUnlock(backgroundedAt: start, now: start.addingTimeInterval(1)))
        lock.graceMinutes = 5
        #expect(!lock.requiresUnlock(backgroundedAt: start, now: start.addingTimeInterval(240)))
        #expect(lock.requiresUnlock(backgroundedAt: start, now: start.addingTimeInterval(300)))
    }

    private var catalog: HAWidgetCatalog {
        HAWidgetCatalog(
            entities: [
                .init(id: "script.good_night", name: "Good night", icon: nil, area: "Bedroom", deviceClass: nil, precision: nil),
                .init(id: "light.desk", name: "Desk", icon: "mdi:desk-lamp", area: nil, deviceClass: nil, precision: nil),
                .init(id: "update.core", name: "Core update", icon: nil, area: nil, deviceClass: nil, precision: nil),
            ],
            dashboards: (1...6).map { .init(id: "dash-\($0)", title: "Dashboard \($0)", icon: $0 == 1 ? "mdi:home" : nil) },
            language: "en", translations: [:])
    }

    @Test func quickActionsDefaultToDashboardsAndDropMissingTargets() {
        let defaults = HAQuickAction.resolve(chosen: nil, catalog: catalog)
        #expect(defaults.map(\.target) == ["dash-1", "dash-2", "dash-3", "dash-4"])
        let chosen = [HAQuickAction(kind: .run, target: "script.good_night"), HAQuickAction(kind: .run, target: "script.gone"),
                      HAQuickAction(kind: .dashboard, target: "dash-9"), HAQuickAction(kind: .dashboard, target: "dash-2")]
        let resolved = HAQuickAction.resolve(chosen: chosen, catalog: catalog)
        #expect(resolved.map(\.id) == ["run:script.good_night", "dashboard:dash-2"])
        #expect(resolved[0].title(in: catalog) == "Good night")
        #expect(defaults[0].symbol(in: catalog) == "house.fill")
        #expect(HAQuickAction.resolve(chosen: [], catalog: catalog).isEmpty)
    }

    @Test func spotlightIndexesUsefulEntitiesAndDashboards() {
        let entries = HASpotlightEntry.entries(from: catalog)
        #expect(entries.filter { $0.domain == .dashboards }.count == 6)
        let entityIDs = entries.filter { $0.domain == .entities }.map(\.identifier)
        #expect(entityIDs == ["hausmeister://entity/script.good_night", "hausmeister://entity/light.desk"])
        let script = entries.first { $0.title == "Good night" }
        #expect(script?.subtitle == "Bedroom · script.good_night")
        #expect(script.map { HADeepLink(url: URL(string: $0.identifier)!) } == .entity("script.good_night"))
    }
}
