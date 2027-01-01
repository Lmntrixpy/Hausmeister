import Foundation

// MARK: - System log

/// An entry of the system log (`system_log/list`): a warning or error, counted when it repeats.
public struct HASystemLogEntry: Sendable, Equatable, Identifiable {
    public enum Level: String, Sendable, CaseIterable { case critical, error, warning }

    /// Logger, e.g. `homeassistant.components.mqtt`.
    public let logger: String
    /// Different texts logged at the same place, newest last.
    public let messages: [String]
    public let level: Level
    public let source: String
    public let exception: String
    public let count: Int
    public let last: Date
    public let first: Date

    public var id: String { "\(logger)|\(source)|\(first.timeIntervalSince1970)|\(messages.first ?? "")" }

    public init?(json: JSONValue) {
        guard let logger = json["name"]?.stringValue, let timestamp = json["timestamp"]?.doubleValue else { return nil }
        self.logger = logger
        messages = (json["message"]?.arrayValue ?? [json["message"] ?? .null]).compactMap(\.stringValue)
        level = json["level"]?.stringValue.flatMap { Level(rawValue: $0.lowercased()) } ?? .error
        let place = json["source"]?.arrayValue ?? []
        source = place.compactMap(\.stringCoerced).joined(separator: ":")
        exception = json["exception"]?.stringValue ?? ""
        count = json["count"]?.intValue ?? 1
        last = Date(timeIntervalSince1970: timestamp)
        first = Date(timeIntervalSince1970: json["first_occurred"]?.doubleValue ?? timestamp)
    }

    /// The integration behind it, from the logger or the source file (`getLoggedErrorIntegration`).
    public var integration: String? {
        for prefix in ["homeassistant.components.", "custom_components."] where logger.hasPrefix(prefix) {
            return logger.dropFirst(prefix.count).split(separator: ".").first.map(String.init)
        }
        for prefix in ["custom_components/", "homeassistant/components/", "components/"] where source.hasPrefix(prefix) {
            return source.dropFirst(prefix.count).split(separator: "/").first.map(String.init)
        }
        return nil
    }

    public var isCustomIntegration: Bool { logger.hasPrefix("custom_components.") || source.hasPrefix("custom_components/") }

    public func matches(_ text: String) -> Bool {
        let needle = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return needle.isEmpty || ([logger, source, exception] + messages).contains { $0.localizedStandardContains(needle) }
    }

    /// Everything about the entry as text, for sharing.
    public var text: String {
        var lines = ["Logger: \(logger)", "Source: \(source)", "First occurred: \(HADate.format(first)) (\(count)x)", "Last logged: \(HADate.format(last))", ""]
        lines += messages
        if !exception.isEmpty { lines += ["", exception] }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Backups

public struct HABackup: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let date: Date?
    /// Size at the location where it is largest (encryption and metadata differ).
    public let size: Double
    public let isAutomatic: Bool
    public let isEncrypted: Bool
    /// Locations it is stored at.
    public let agents: [String]
    public let failedAgents: [String]
    public let version: String?

    public init?(json: JSONValue) {
        guard let id = json["backup_id"]?.stringValue else { return nil }
        self.id = id
        name = json["name"]?.stringValue ?? id
        date = json["date"]?.stringValue.flatMap(HADate.parse)
        let agents = json["agents"]?.objectValue ?? [:]
        size = agents.values.compactMap { $0["size"]?.doubleValue }.max() ?? 0
        isEncrypted = agents.values.contains { $0["protected"]?.boolValue == true }
        self.agents = agents.keys.sorted()
        isAutomatic = json["with_automatic_settings"]?.boolValue == true
        failedAgents = (json["failed_agent_ids"]?.arrayValue ?? []).compactMap(\.stringValue)
        version = json["homeassistant_version"]?.stringValue
    }
}

/// `backup/info` with what the app needs of `backup/config/info`.
public struct HABackupInfo: Sendable, Equatable {
    /// Newest first.
    public let backups: [HABackup]
    public let lastAttempt: Date?
    public let lastCompleted: Date?
    public let next: Date?
    /// Errors of locations that couldn't be read, by agent id.
    public let agentErrors: [String: String]
    /// Content, locations and password for backups are set up in Home Assistant.
    public let hasAutomaticSettings: Bool

    public init(info: JSONValue, config: JSONValue) {
        func date(_ key: String) -> Date? { info[key]?.stringValue.flatMap(HADate.parse) }
        backups = (info["backups"]?.arrayValue ?? []).compactMap(HABackup.init(json:))
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        lastAttempt = date("last_attempted_automatic_backup")
        lastCompleted = date("last_completed_automatic_backup")
        next = date("next_automatic_backup")
        agentErrors = (info["agent_errors"]?.objectValue ?? [:]).compactMapValues(\.stringValue)
        hasAutomaticSettings = config["config"]?["automatic_backups_configured"]?.boolValue ?? false
    }

    /// The last automatic backup was tried but not completed.
    public var lastFailed: Bool {
        guard let lastAttempt else { return false }
        return lastAttempt > (lastCompleted ?? .distantPast)
    }
}

/// The state of the backup manager (`backup/subscribe_events`).
public struct HABackupProgress: Sendable, Equatable {
    public enum Manager: String, Sendable {
        case idle, blocked
        case create = "create_backup", receive = "receive_backup", restore = "restore_backup"
    }

    public enum Outcome: Sendable, Equatable { case completed, failed(reason: String?) }

    public var manager: Manager = .idle
    public var stage: String?
    /// Share already uploaded, per location.
    public var uploads: [String: Double] = [:]
    /// How the last backup created while watching ended.
    public var outcome: Outcome?

    public init() {}

    public var isRunning: Bool { manager != .idle && manager != .blocked }

    public mutating func apply(_ event: JSONValue) {
        guard let manager = event["manager_state"]?.stringValue.flatMap(Manager.init(rawValue:)) else { return }
        if let agent = event["agent_id"]?.stringValue {
            let total = event["total_bytes"]?.doubleValue ?? 0
            if total > 0 { uploads[agent] = min(1, max(0, (event["uploaded_bytes"]?.doubleValue ?? 0) / total)) }
            return
        }
        switch event["state"]?.stringValue {
        case "completed"?:
            if manager == .create { outcome = .completed }
            (self.manager, stage, uploads) = (.idle, nil, [:])
        case "failed"?:
            if manager == .create { outcome = .failed(reason: event["reason"]?.stringValue) }
            (self.manager, stage, uploads) = (.idle, nil, [:])
        default:
            if manager != self.manager { uploads = [:] }
            if manager != .idle, manager != .blocked, manager != self.manager { outcome = nil }
            self.manager = manager
            stage = event["stage"]?.stringValue
        }
    }
}

// MARK: - Updates

/// An `update.*` entity (`data/update.ts` in the frontend).
public struct HAUpdate: Sendable, Equatable, Identifiable {
    public enum Progress: Sendable, Equatable {
        /// The integration reports progress, but hasn't yet.
        case preparing
        case installing
        case percent(Double)
    }

    public let entityID: String
    public let name: String
    public let title: String?
    public let installedVersion: String?
    public let latestVersion: String?
    public let skippedVersion: String?
    public let isAvailable: Bool
    public let progress: Progress?
    public let summary: String?
    public let releaseURL: URL?
    public let canInstall: Bool
    public let canBackup: Bool
    public let hasReleaseNotes: Bool

    public var id: String { entityID }
    public var displayTitle: String { title ?? name }
    public var isSkipped: Bool { latestVersion != nil && latestVersion == skippedVersion }
    /// Installing it restarts Home Assistant.
    public var isCore: Bool { title == Self.systemTitles[0] }
    /// Installing it restarts the whole machine.
    public var isOperatingSystem: Bool { title == Self.systemTitles[1] }

    private static let systemTitles = ["Home Assistant Core", "Home Assistant Operating System", "Home Assistant Supervisor"]

    public init?(_ state: HAEntityState) {
        guard state.domain == "update" else { return nil }
        func text(_ key: String) -> String? { state.attributes[key]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } }
        let features = state.attributes["supported_features"]?.intValue ?? 0
        entityID = state.entityID
        name = state.friendlyName
        title = text("title")
        installedVersion = text("installed_version")
        latestVersion = text("latest_version")
        skippedVersion = text("skipped_version")
        isAvailable = state.state == "on"
        summary = text("release_summary")
        releaseURL = text("release_url").flatMap(URL.init(string:))
        canInstall = features & 1 != 0
        canBackup = features & 8 != 0
        hasReleaseNotes = features & 16 != 0
        if state.attributes["in_progress"]?.boolValue == true {
            let percentage = state.attributes["update_percentage"]?.doubleValue
            progress = percentage.map(Progress.percent) ?? (features & 4 != 0 ? .preparing : .installing)
        } else {
            progress = nil
        }
    }

    /// All updates, Home Assistant's own first (`filterUpdateEntities`).
    public static func list(_ states: some Sequence<HAEntityState>) -> [HAUpdate] {
        func rank(_ update: HAUpdate) -> Int { update.title.flatMap(systemTitles.firstIndex(of:)) ?? systemTitles.count }
        return states.compactMap(HAUpdate.init).sorted { a, b in
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            let order = a.displayTitle.localizedStandardCompare(b.displayTitle)
            return order == .orderedSame ? a.entityID < b.entityID : order == .orderedAscending
        }
    }
}

public struct HAConfigurationCheck: Sendable, Equatable {
    public let isValid: Bool
    public let errors: String?
    public let warnings: String?

    public init(json: JSONValue) {
        isValid = json["result"]?.stringValue == "valid"
        errors = json["errors"]?.stringValue
        warnings = json["warnings"]?.stringValue
    }
}

// MARK: - Commands (administrators only)

extension HomeAssistantClient {
    public var hasSystemLog: Bool { config?.components.contains("system_log") == true }
    public var hasBackups: Bool { config?.components.contains("backup") == true }

    /// Newest first, as the server keeps them.
    public func systemLog() async throws -> [HASystemLogEntry] {
        (try await send(["type": "system_log/list"]).arrayValue ?? []).compactMap(HASystemLogEntry.init(json:))
    }

    public func clearSystemLog() async throws {
        try await callService(HAServiceCall(domain: "system_log", service: "clear"))
    }

    public func checkConfiguration() async throws -> HAConfigurationCheck {
        HAConfigurationCheck(json: try await rest.request("api/config/core/check_config", method: "POST", timeout: 120))
    }

    /// Restarts Home Assistant. The server may be gone before it answers.
    public func restartServer() async throws {
        try await ignoringInterruption { try await self.callService(HAServiceCall(domain: "homeassistant", service: "restart")) }
    }

    /// False while Home Assistant answers but its integrations are still starting.
    public func hasFinishedStarting() async throws -> Bool {
        try await send(["type": "get_config"])["state"]?.stringValue == "RUNNING"
    }

    /// Starts an update. The service only answers when it is installed, which can take longer
    /// than any timeout; the entity tells how far it is.
    public func install(_ update: HAUpdate, backup: Bool) async throws {
        let data: [String: JSONValue] = update.canBackup ? ["backup": .bool(backup)] : [:]
        try await ignoringInterruption {
            try await self.callService(HAServiceCall(domain: "update", service: "install", data: data, target: ["entity_id": .string(update.entityID)]))
        }
    }

    /// Skips the latest version, or offers a skipped one again.
    public func setSkipped(_ update: HAUpdate, _ skipped: Bool) async throws {
        try await callService(HAServiceCall(domain: "update", service: skipped ? "skip" : "clear_skipped", target: ["entity_id": .string(update.entityID)]))
    }

    /// Asks the integrations to look for new versions.
    public func checkForUpdates(_ entityIDs: [String]) async throws {
        guard !entityIDs.isEmpty else { return }
        try await ignoringInterruption {
            try await self.callService(HAServiceCall(domain: "homeassistant", service: "update_entity", data: ["entity_id": .array(entityIDs.map(JSONValue.string))]))
        }
    }

    /// Markdown; older servers answer with the text alone.
    public func releaseNotes(_ entityID: String) async throws -> String? {
        var command: [String: JSONValue] = ["type": "update/release_notes", "entity_id": .string(entityID)]
        // Servers that don't know `language` yet reject the whole command.
        command["language"] = .string(translations.language)
        let json: JSONValue
        do {
            json = try await connection.send(command, timeout: .seconds(60))
        } catch HAError.server(code: "invalid_format", message: _) {
            command["language"] = nil
            json = try await connection.send(command, timeout: .seconds(60))
        }
        return json.stringValue ?? json["release_notes"]?.stringValue
    }

    public func backupInfo() async throws -> HABackupInfo {
        async let config = send(["type": "backup/config/info"])
        let info = try await connection.send(["type": "backup/info"], timeout: .seconds(60))
        return HABackupInfo(info: info, config: (try? await config) ?? .null)
    }

    /// Starts a backup; `subscribeBackupProgress` tells how it goes. With automatic settings it
    /// has the content, locations and password set up in Home Assistant, otherwise everything is
    /// saved on the server itself.
    public func createBackup(automaticSettings: Bool) async throws {
        if automaticSettings {
            _ = try await connection.send(["type": "backup/generate_with_automatic_settings"], timeout: .seconds(60))
            return
        }
        let agents = try await send(["type": "backup/agents/info"])
        let known = (agents["agents"]?.arrayValue ?? []).compactMap { $0["agent_id"]?.stringValue }
        guard let local = ["hassio.local", "backup.local"].first(where: known.contains) else {
            throw HAError.invalidResponse("backup/agents/info")
        }
        _ = try await connection.send([
            "type": "backup/generate", "agent_ids": [.string(local)],
            "include_homeassistant": true, "include_database": true, "include_all_addons": .bool(local == "hassio.local"),
        ], timeout: .seconds(60))
    }

    public func subscribeBackupProgress() -> AsyncThrowingStream<HABackupProgress, Error> {
        let connection = connection
        return AsyncThrowingStream { continuation in
            let task = Task {
                var progress = HABackupProgress()
                do {
                    for try await event in await connection.subscribe(["type": "backup/subscribe_events"]) {
                        progress.apply(event)
                        continuation.yield(progress)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// For commands that outlive the connection or any timeout: being cut off is no failure.
    private func ignoringInterruption(_ work: () async throws -> Void) async throws {
        do { try await work() } catch HAError.timeout {} catch HAError.connectionLost {}
    }
}
