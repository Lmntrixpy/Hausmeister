import Foundation
import HACore
import Testing
@testable import HADashboard

@Suite("CarPlay")
struct CarPlayTests {
    private func entity(_ id: String, _ deviceClass: String? = nil) -> HAWidgetCatalog.Entity {
        .init(id: id, name: id, icon: nil, area: nil, deviceClass: deviceClass, precision: nil)
    }

    private var catalog: HAWidgetCatalog {
        HAWidgetCatalog(entities: [
            entity("script.leave"), entity("scene.relax"), entity("cover.blind", "blind"), entity("cover.garage", "garage"),
            entity("lock.door"), entity("light.desk"), entity("button.gate"),
        ], dashboards: [], language: "en", translations: [:])
    }

    @Test func defaults() {
        #expect(HACarPlay.entities(chosen: nil, in: catalog).map(\.id) == ["scene.relax", "cover.garage", "lock.door"])
    }

    @Test func chosenKeepTheirOrderAndMustExist() {
        let chosen = ["lock.door", "script.leave", "light.desk", "scene.gone"]
        #expect(HACarPlay.entities(chosen: chosen, in: catalog).map(\.id) == ["lock.door", "script.leave"])
        #expect(HACarPlay.entities(chosen: [], in: catalog).isEmpty)
    }

    private func action(_ id: String, _ state: String, features: Int = 15) -> HACarPlay.Action? {
        HACarPlay.action(for: id, state: HAEntityState(entityID: id, state: state, attributes: ["supported_features": .number(Double(features))]))
    }

    @Test func openingAsksFirst() {
        #expect(action("cover.garage", "closed")?.call.service == "open_cover")
        #expect(action("cover.garage", "closed")?.confirmation == .open)
        #expect(action("cover.garage", "open")?.call.service == "close_cover")
        #expect(action("cover.garage", "open")?.confirmation == nil)
        #expect(action("lock.door", "locked")?.confirmation == .unlock)
        #expect(action("lock.door", "unlocked")?.call.service == "lock")
    }

    @Test func movingDoors() {
        #expect(action("cover.garage", "opening")?.call.service == "stop_cover")
        #expect(action("cover.garage", "opening", features: 3)?.call.service == "close_cover")
        #expect(action("cover.garage", "closing", features: 3)?.confirmation == .open)
    }

    @Test func unknownStatesDoNothing() {
        #expect(action("cover.garage", "unavailable") == nil)
        #expect(action("lock.door", "unknown") == nil)
        #expect(HACarPlay.action(for: "lock.door", state: nil) == nil)
        #expect(HACarPlay.action(for: "scene.relax", state: nil)?.call.service == "turn_on")
    }

    /// The CarPlay entitlements are a copy (Apple must approve CarPlay), so they must stay equal.
    @Test func entitlementsMatch() throws {
        let config = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../Config").standardized
        func read(_ name: String) throws -> NSMutableDictionary {
            try #require(NSMutableDictionary(contentsOf: config.appending(path: name)))
        }
        let carPlay = try read("Hausmeister-CarPlay.entitlements")
        #expect(carPlay["com.apple.developer.carplay-driving-task"] as? Bool == true)
        carPlay.removeObject(forKey: "com.apple.developer.carplay-driving-task")
        #expect(try carPlay == read("Hausmeister.entitlements"))
    }
}
