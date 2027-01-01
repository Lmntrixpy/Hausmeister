import Foundation
import Testing
@testable import HACore

@Suite("Kiosk commands and waking")
struct KioskCommandTests {
    private func command(_ message: String, _ data: [String: JSONValue] = [:]) -> HAKioskCommand? {
        HANotification(json: ["message": .string(message), "data": .object(data)]).kioskCommand
    }

    @Test func screensaverAndReload() {
        #expect(command("kiosk_show_screensaver") == .showScreensaver)
        #expect(command(" KIOSK_Hide_Screensaver ") == .hideScreensaver)
        #expect(command("kiosk_set_screensaver_mode", ["mode": "Blank"]) == .setScreensaverMode(.blank))
        #expect(command("kiosk_reload") == .reload)
        #expect(command("kiosk_default") == .home)
    }

    @Test func levelsArePercentagesOrFractions() {
        #expect(command("kiosk_set_brightness", ["level": 50]) == .setBrightness(0.5))
        #expect(command("kiosk_set_brightness", ["level": "30"]) == .setBrightness(0.3))
        #expect(command("kiosk_set_brightness", ["level": 0.5]) == .setBrightness(0.5))
        #expect(command("kiosk_set_brightness", ["level": 250]) == .setBrightness(1))
        #expect(command("kiosk_set_screensaver_brightness", ["level": 0]) == .setScreensaverBrightness(0))
    }

    @Test func opensDashboardsViewsAndEntities() {
        #expect(command("command_webview", ["command": "/lovelace/1"]) == .open(.dashboard("lovelace", view: "1")))
        #expect(command("command_webview", ["command": "entityId:camera.door"]) == .open(.entity("camera.door")))
        #expect(command("command_webview") == .home)
        #expect(command("command_webview", ["command": "https://example.com"]) == nil)
    }

    /// Incomplete or unknown commands must not show up as a notification either.
    @Test func incompleteCommandsAreStillCommands() {
        for message in ["kiosk_set_brightness", "kiosk_set_screensaver_mode", "kiosk_something_new"] {
            let notification = HANotification(json: ["message": .string(message)])
            #expect(notification.kioskCommand == nil)
            #expect(notification.isCommand)
        }
        #expect(!HANotification(json: ["message": "Kiosk ist offline"]).isCommand)
    }

    @Test func motionKeepsAwakeButStillReturnsHome() {
        var settings = KioskSettings()
        settings.isEnabled = true
        settings.returnHomeAfterMinutes = 2
        settings.dimAfterMinutes = 5
        let touch = Date(timeIntervalSince1970: 1_800_000_000)
        let now = touch.addingTimeInterval(600)
        #expect(settings.idleState(lastInteraction: touch, lastMotion: now.addingTimeInterval(-10), now: now) == .init(returnHome: true, dim: false))
        #expect(settings.idleState(lastInteraction: touch, lastMotion: now.addingTimeInterval(-300), now: now).dim)
    }

    @Test func presence() {
        #expect(KioskSettings.isPresent(entityID: "binary_sensor.hall", state: "on"))
        #expect(!KioskSettings.isPresent(entityID: "binary_sensor.hall", state: "unavailable"))
        #expect(KioskSettings.isPresent(entityID: "person.anna", state: "home"))
        #expect(!KioskSettings.isPresent(entityID: "person.anna", state: "not_home"))
        #expect(KioskSettings.isPresent(entityID: "zone.home", state: "2"))
        #expect(!KioskSettings.isPresent(entityID: "zone.home", state: "0"))
        #expect(!KioskSettings.isPresent(entityID: "binary_sensor.hall", state: nil))
    }

    @Test func oldSettingsKeepTheirValues() throws {
        let saved = #"{"isEnabled":true,"dimAfterMinutes":10,"screensaverMode":"from the future"}"#
        let settings = try JSONDecoder().decode(KioskSettings.self, from: Data(saved.utf8))
        #expect(settings.isEnabled)
        #expect(settings.dimAfterMinutes == 10)
        #expect(settings.screensaverMode == .clock)
        #expect(settings.acceptsRemoteCommands)
        #expect(!settings.wakesOnCameraMotion)
    }
}

@Suite("Motion detector")
struct MotionDetectorTests {
    private let size = MotionDetector.columns * MotionDetector.rows
    private func grid(_ value: Double, changed: Int = 0, to other: Double = 0) -> [Double] {
        (0..<size).map { $0 < changed ? other : value }
    }

    @Test func ignoresNoiseAndLight() {
        var detector = MotionDetector(sensitivity: .high)
        // Noise, then somebody switches on a lamp: everything gets brighter.
        for value in [80.0, 84, 160] {
            let moved = detector.detect(grid(value))
            #expect(!moved)
        }
    }

    @Test func findsMotionByShareOfThePicture() {
        let person = size * 8 / 100
        for (sensitivity, expected) in [(MotionDetector.Sensitivity.low, false), (.medium, true), (.high, true)] {
            var detector = MotionDetector(sensitivity: sensitivity)
            _ = detector.detect(grid(80))
            let moved = detector.detect(grid(80, changed: person, to: 140))
            #expect(moved == expected)
        }
    }

    @Test func averagesThePicture() {
        let width = 64, height = 48, row = 70
        var pixels = [UInt8](repeating: 10, count: row * height)
        // The first grid cell is 2×2 pixels.
        for y in 0..<2 { for x in 0..<2 { pixels[y * row + x] = 200 } }
        let cells = pixels.withUnsafeBytes { MotionDetector.cells(luma: $0, width: width, height: height, bytesPerRow: row) }
        #expect(cells.count == size)
        #expect(cells[0] == 200)
        #expect(cells[1] == 10)
        #expect(pixels.withUnsafeBytes { MotionDetector.cells(luma: $0, width: 10, height: 10, bytesPerRow: 10) }.isEmpty)
    }
}
