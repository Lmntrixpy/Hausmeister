import Foundation
import Testing
@testable import HACore

@Suite("Mobile App integration")
struct MobileAppTests {
    let device = HAMobileAppDevice(
        deviceID: "6B1F2C3D-0000-4000-8000-000000000001", appID: "com.example.Hausmeister", appName: "Hausmeister",
        appVersion: "1.5 (1)", deviceName: "Test iPhone", manufacturer: "Apple", model: "iPhone17,1",
        osName: "iOS", osVersion: "27.2", appData: ["push_websocket_channel": true]
    )

    @Test func registersWithAccessToken() async throws {
        let transport = MockHTTPTransport { _ in
            (201, ["webhook_id": "abc123", "cloudhook_url": "https://hooks.example.com/abc", "remote_ui_url": nil, "secret": nil])
        }
        let rest = HARESTClient(transport: transport, baseURL: { URL(string: "http://10.0.0.2:8123")! }, accessToken: { _ in "token" })
        let registration = try await rest.registerMobileApp(device)
        #expect(registration.webhookID == "abc123")
        #expect(registration.cloudhookURL == URL(string: "https://hooks.example.com/abc"))
        #expect(registration.registeredDevice == device.fingerprint)
        let request = try #require(transport.requests.first)
        #expect(request.url?.path == "/api/mobile_app/registrations")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
        #expect(request.jsonBody?["device_id"] == "6B1F2C3D-0000-4000-8000-000000000001")
        #expect(request.jsonBody?["supports_encryption"] == false)
        #expect(request.jsonBody?["app_data"]?["push_websocket_channel"] == true)
    }

    @Test func fingerprintChangesWithAppData() {
        var changed = device
        changed.appData["push_token"] = "t"
        #expect(changed.fingerprint != device.fingerprint)
    }

    func webhook(_ transport: MockHTTPTransport, cloudhook: URL? = nil, base: URL? = URL(string: "http://10.0.0.2:8123")) -> HAMobileAppWebhook {
        HAMobileAppWebhook(registration: HAMobileAppRegistration(webhookID: "abc123", cloudhookURL: cloudhook, remoteUIURL: nil),
                           transport: transport, baseURL: {
                               guard let base else { throw HAError.notConnected }
                               return base
                           })
    }

    @Test func webhookSendsTypedPayloadWithoutToken() async throws {
        let transport = MockHTTPTransport { _ in (200, [:]) }
        try await webhook(transport).updateLocation(HAMobileAppLocation(latitude: 52.5, longitude: 13.4, accuracy: 12.4, altitude: 40, verticalAccuracy: -1, speed: -1, course: 90, battery: 80))
        let request = try #require(transport.requests.first)
        #expect(request.url?.path == "/api/webhook/abc123")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.jsonBody == ["type": "update_location", "data": [
            "gps": [52.5, 13.4], "gps_accuracy": 12, "course": 90, "battery": 80,
        ]])
    }

    @Test func webhookFallsBackToCloudhook() async throws {
        let transport = MockHTTPTransport { request in
            request.url?.host == "hooks.example.com" ? (200, ["ok": true]) : (503, .null)
        }
        let result = try await webhook(transport, cloudhook: URL(string: "https://hooks.example.com/abc")).send("get_config")
        #expect(result["ok"] == true)
        #expect(transport.requests.count == 2)
    }

    @Test func goneMeansRegistrationRemoved() async {
        let transport = MockHTTPTransport { _ in (410, .null) }
        await #expect(throws: HAMobileAppError.registrationRemoved) {
            try await webhook(transport).send("get_config")
        }
    }

    @Test func reportsUnregisteredSensors() async throws {
        let transport = MockHTTPTransport { _ in
            (200, ["battery_level": ["success": true], "storage": ["success": false, "error": ["code": "not_registered", "message": "x"]]])
        }
        let sensors = [
            HAMobileAppSensor(uniqueID: "battery_level", name: "Battery Level", state: 80, icon: "mdi:battery-80", deviceClass: "battery", unit: "%"),
            HAMobileAppSensor(uniqueID: "storage", name: "Storage", state: 42, unit: "%"),
        ]
        #expect(try await webhook(transport).updateSensors(sensors) == ["storage"])
        let body = try #require(transport.requests.first?.jsonBody)
        #expect(body["data"]?.arrayValue?.first == ["unique_id": "battery_level", "type": "sensor", "state": 80, "icon": "mdi:battery-80", "attributes": [:]])
    }

    @Test func sensorRegistrationIncludesMetadata() {
        let sensor = HAMobileAppSensor(uniqueID: "battery_level", name: "Battery Level", state: 80, deviceClass: "battery", unit: "%", stateClass: "measurement", entityCategory: "diagnostic")
        #expect(sensor.registrationData["device_class"] == "battery")
        #expect(sensor.registrationData["state_class"] == "measurement")
        #expect(sensor.registrationData["entity_category"] == "diagnostic")
        #expect(sensor.registrationData["type"] == "sensor")
    }
}

@Suite("Notifications")
struct NotificationTests {
    @Test func readsBasicFields() {
        let notification = HANotification(json: [
            "message": "Waschmaschine fertig", "title": "Haushalt",
            "data": ["subtitle": "Keller", "url": "/lovelace/keller", "group": "laundry", "tag": "wm",
                     "push": ["sound": "default", "badge": 3, "interruption-level": "time-sensitive"]],
        ])
        #expect(notification.title == "Haushalt")
        #expect(notification.subtitle == "Keller")
        #expect(notification.message == "Waschmaschine fertig")
        #expect(notification.sound == "default")
        #expect(notification.badge == 3)
        #expect(notification.interruptionLevel == "time-sensitive")
        #expect(notification.threadID == "laundry")
        #expect(notification.tag == "wm")
        #expect(notification.command == nil)
        #expect(HANotification.destination(notification.url) == .deepLink(.dashboard("lovelace", view: "keller")))
    }

    @Test func criticalSound() {
        let notification = HANotification(json: ["message": "Rauch!", "data": ["push": ["sound": ["name": "default", "critical": 1, "volume": 1.0]]]])
        #expect(notification.isCritical)
        #expect(notification.interruptionLevel == "critical")
    }

    @Test func commands() {
        #expect(HANotification(json: ["message": "clear_notification", "data": ["tag": "wm"]]).command == .clearNotification)
        #expect(HANotification(json: ["message": "request_location_update"]).command == .requestLocationUpdate)
        #expect(HANotification(json: ["message": "hallo"]).isCommand == false)
    }

    @Test func actionsAndStableCategory() {
        let json: JSONValue = ["message": "Tür offen", "data": ["actions": [
            ["action": "CLOSE", "title": "Schließen", "destructive": true],
            ["action": "REPLY", "title": "Antworten", "behavior": "textInput", "textInputButtonTitle": "Senden"],
            ["action": "URI", "title": "Kamera", "uri": "entityId:camera.door"],
            ["title": "no id"],
        ], "action_data": ["door": "front"]]]
        let notification = HANotification(json: json)
        #expect(notification.actions.map(\.identifier) == ["CLOSE", "REPLY", "URI"])
        #expect(notification.actions[0].destructive)
        #expect(notification.actions[1].behavior == .textInput)
        #expect(notification.actions[2].foreground)
        #expect(notification.categoryIdentifier == HANotification(json: json).categoryIdentifier)
        #expect(notification.categoryIdentifier?.hasPrefix("HAUSMEISTER_ACTIONS_") == true)
        #expect(HANotification(json: ["message": "x"]).categoryIdentifier == nil)
        #expect(notification.actions[1].eventData(replyText: "ok", actionData: notification.actionData, tag: nil)
            == ["action": "REPLY", "reply_text": "ok", "action_data": ["door": "front"]])
        #expect(HANotification.destination("entityId:camera.door") == .deepLink(.entity("camera.door")))
    }

    @Test func attachments() {
        #expect(HANotification(json: ["message": "x", "data": ["image": "/media/local/a.jpg"]]).attachment?.kind == .image)
        #expect(HANotification(json: ["message": "x", "data": ["video": "https://example.com/v.mp4"]]).attachment?.kind == .video)
        let camera = HANotification(json: ["message": "x", "data": ["entity_id": "camera.door"]]).attachment
        #expect(camera?.url == "/api/camera_proxy/camera.door")
        let explicit = HANotification(json: ["message": "x", "data": ["attachment": ["url": "/a", "content-type": "mp4", "hide-thumbnail": true]]]).attachment
        #expect(explicit?.kind == .video)
        #expect(explicit?.hideThumbnail == true)
    }

    @Test func destinations() {
        #expect(HANotification.destination("https://example.com") == .web(URL(string: "https://example.com")!))
        #expect(HANotification.destination("noAction") == nil)
        #expect(HANotification.destination("hausmeister://open") == .deepLink(.open))
        #expect(HANotification.destination("ftp://x") == nil)
    }
}
