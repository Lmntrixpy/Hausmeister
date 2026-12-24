import Foundation
import Testing
@testable import HACore

@Suite("Version check")
struct VersionCheckTests {
    @Test func ordering() throws {
        let v = { (s: String) throws -> HAVersion in try #require(HAVersion(s)) }
        #expect(try v("2026.12.3") < v("2026.12.4"))
        #expect(try v("2026.9.1") < v("2026.10.0"))
        #expect(try v("2026.12.0b2") < v("2026.12.0"))
        #expect(try v("2026.12.0b1") < v("2026.12.0b2"))
        #expect(try v("2027.1.0.dev20261220") < v("2027.1.0b0"))
        #expect(try v("2026.12.3") == v("2026.12.3"))
        #expect(HAVersion("2026.12") == nil)
        #expect(HAVersion("abc") == nil)
    }

    @Test func comparison() {
        #expect(HAVersionCheck.compare(installed: "2026.12.3", latest: "2026.12.3") == .upToDate(installed: "2026.12.3"))
        #expect(HAVersionCheck.compare(installed: "2026.11.2", latest: "2026.12.3")
            == .updateAvailable(installed: "2026.11.2", latest: "2026.12.3", releaseNotes: HAVersionCheck.releaseNotes))
        #expect(HAVersionCheck.compare(installed: "2027.1.0b1", latest: "2026.12.3") == .ahead(installed: "2027.1.0b1", latestStable: "2026.12.3"))
    }

    @Test func manifest() {
        // Shape of https://version.home-assistant.io/stable.json
        let json: JSONValue = ["channel": "stable", "homeassistant": ["default": "2026.12.3", "raspberrypi": "2025.11.3"]]
        #expect(HAVersionCheck.parseManifest(json) == "2026.12.3")
    }

    @Test func updateEntityWins() {
        let state = HAEntityState(entityID: HAVersionCheck.coreUpdateEntity, state: "on", attributes: [
            "installed_version": "2026.12.1", "latest_version": "2026.12.3",
            "release_url": "https://www.home-assistant.io/blog/2026/12/03/release-202612/",
        ])
        #expect(HAVersionCheck.fromUpdateEntity(state) == .updateAvailable(
            installed: "2026.12.1", latest: "2026.12.3",
            releaseNotes: URL(string: "https://www.home-assistant.io/blog/2026/12/03/release-202612/")))
        let current = HAEntityState(entityID: HAVersionCheck.coreUpdateEntity, state: "off", attributes: ["installed_version": "2026.12.3", "latest_version": "2026.12.3"])
        #expect(HAVersionCheck.fromUpdateEntity(current) == .upToDate(installed: "2026.12.3"))
        #expect(HAVersionCheck.fromUpdateEntity(nil) == nil)
    }
}
