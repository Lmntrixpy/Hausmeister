import ActivityKit
import Foundation
import HACore
import os

/// Talks to the optional Hausmeister push server (`PushServer/`), which updates Live
/// Activities over APNs while the app is closed. The app registers each activity's push
/// token there; the server authenticates the request with the user's Home Assistant
/// access token (it asks Home Assistant whether the token is valid), so no extra secret
/// is needed. Each home has its own push server (or none), because a server follows one
/// Home Assistant.
nonisolated enum PushServerClient {
    static func urlKey(_ home: UUID) -> String { EntityActivityUpdater.pushServerKey(home) }

    /// Configured server, e.g. `http://homeassistant.local:8787`. Empty: no push server.
    static func baseURL(_ home: UUID) -> URL? {
        guard let text = UserDefaults.standard.string(forKey: urlKey(home))?.trimmingCharacters(in: .whitespaces),
              !text.isEmpty, let url = URL(string: text), url.scheme == "http" || url.scheme == "https" else { return nil }
        return url
    }

    static func isConfigured(_ home: UUID) -> Bool { baseURL(home) != nil }

    /// APNs environment of this build: debug builds use the sandbox.
    static var environment: String {
        #if DEBUG
        "development"
        #else
        "production"
        #endif
    }

    struct Health: Decodable {
        let status: String
        let homeAssistant: String
        let activities: Int

        enum CodingKeys: String, CodingKey {
            case status, activities
            case homeAssistant = "home_assistant"
        }
    }

    enum ServerError: LocalizedError {
        case notConfigured
        case http(Int)

        var errorDescription: String? {
            switch self {
            case .notConfigured: String(localized: "Kein Push-Server eingerichtet.")
            case .http(let status): String(localized: "Der Push-Server antwortet mit Status \(status).")
            }
        }
    }

    static func health(baseURL: URL) async throws -> Health {
        let (data, response) = try await URLSessionHTTPTransport().send(URLRequest(url: baseURL.appending(path: "v1/health")))
        try check(response)
        return try JSONDecoder().decode(Health.self, from: data)
    }

    static func register(home: UUID, activityID: String, entityID: String, token: Data) async throws {
        let body: [String: String] = [
            "activity_id": activityID,
            "entity_id": entityID,
            "push_token": token.map { String(format: "%02x", $0) }.joined(),
            "environment": environment,
        ]
        _ = try await send(home, "POST", path: "v1/live-activities", body: try JSONEncoder().encode(body))
    }

    struct NotificationDevice: Decodable {
        let notifyToken: String
        let pushURL: String

        enum CodingKeys: String, CodingKey {
            case notifyToken = "notify_token"
            case pushURL = "push_url"
        }
    }

    /// Registers the APNs device token for `notify.mobile_app_*`; the answer goes into the
    /// Mobile App registration (`push_url`, `push_token`).
    static func registerDevice(home: UUID, deviceID: String, token: Data) async throws -> NotificationDevice {
        let body: [String: String] = [
            "device_id": deviceID,
            "push_token": token.map { String(format: "%02x", $0) }.joined(),
            "environment": environment,
        ]
        let data = try await send(home, "POST", path: "v1/devices", body: try JSONEncoder().encode(body))
        return try JSONDecoder().decode(NotificationDevice.self, from: data)
    }

    static func unregister(home: UUID, activityID: String) async throws {
        _ = try await send(home, "DELETE", path: "v1/live-activities/\(activityID)", body: nil)
    }

    static func activity(_ activityID: String) -> Activity<EntityActivityAttributes>? {
        Activity<EntityActivityAttributes>.activities.first { $0.id == activityID }
    }

    /// Registers the activity's push token now and whenever the system rotates it.
    /// Returns when the activity ends (or the task is cancelled).
    static func followPushTokens(activityID: String) async {
        guard let activity = activity(activityID), let home = IntentBackend.home(of: activity.attributes.target) else { return }
        let entityID = activity.attributes.entityID
        for await token in activity.pushTokenUpdates {
            do {
                try await register(home: home, activityID: activityID, entityID: entityID, token: token)
            } catch {
                HALog.entities.error("Push registration failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Waits (briefly) for the first push token and registers it; for activities started
    /// by a Shortcut, where the app may be suspended right afterwards.
    static func registerFirstToken(activityID: String, timeout: Duration = .seconds(5)) async {
        let token: Data? = await withTaskGroup(of: Data?.self) { group in
            group.addTask {
                guard let activity = activity(activityID) else { return nil }
                for await token in activity.pushTokenUpdates { return token }
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard let token, let target = activity(activityID)?.attributes.target, let home = IntentBackend.home(of: target) else { return }
        let entityID = target.id
        try? await register(home: home, activityID: activityID, entityID: entityID, token: token)
    }

    private static func send(_ home: UUID, _ method: String, path: String, body: Data?) async throws -> Data {
        guard let baseURL = baseURL(home) else { throw ServerError.notConfigured }
        let session = try await HAExtensionSession.home(home)
        let accessToken = try await session.auth.accessToken(forceRefresh: false)
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = 15
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, response) = try await URLSessionHTTPTransport().send(request)
        try check(response)
        return data
    }

    private static func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else { throw ServerError.http(http.statusCode) }
    }
}
