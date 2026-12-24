import Foundation

/// A repair issue (`repairs/list_issues`, `RepairsIssue` in the frontend).
public struct HARepairsIssue: Sendable, Equatable, Identifiable {
    public let domain: String
    public let issueDomain: String?
    public let issueID: String
    public let severity: String
    public let isFixable: Bool
    public let isIgnored: Bool
    public let breaksInVersion: String?
    public let learnMoreURL: URL?
    public let translationKey: String?
    public let placeholders: [String: String]
    public let created: Date?

    public var id: String { "\(domain).\(issueID)" }

    public init?(json: JSONValue) {
        guard let domain = json["domain"]?.stringValue, let issueID = json["issue_id"]?.stringValue else { return nil }
        self.domain = domain
        self.issueID = issueID
        issueDomain = json["issue_domain"]?.stringValue
        severity = json["severity"]?.stringValue ?? "warning"
        isFixable = json["is_fixable"]?.boolValue ?? false
        isIgnored = json["ignored"]?.boolValue ?? false
        breaksInVersion = json["breaks_in_ha_version"]?.stringValue
        learnMoreURL = json["learn_more_url"]?.stringValue.flatMap(URL.init(string:))
        translationKey = json["translation_key"]?.stringValue
        placeholders = (json["translation_placeholders"]?.objectValue ?? [:]).compactMapValues(\.stringCoerced)
        created = json["created"]?.stringValue.flatMap(HADate.parse)
    }

    /// `severitySort`: critical, error, warning.
    public var severityRank: Int {
        switch severity {
        case "critical": 1
        case "error": 2
        default: 3
        }
    }

    /// Not ignored issues, most severe first (like the repairs panel).
    public static func visible(_ issues: [HARepairsIssue]) -> [HARepairsIssue] {
        issues.filter { !$0.isIgnored }.sorted { ($0.severityRank, $0.created ?? .distantPast) < ($1.severityRank, $1.created ?? .distantPast) }
    }

    /// Title from the `issues` translations (`component.<domain>.issues.<key>.title`), else the id.
    public func title(_ translations: [String: String]) -> String {
        let domain = issueDomain ?? domain
        guard let key = translationKey, let template = translations["component.\(self.domain).issues.\(key).title"]
                ?? translations["component.\(domain).issues.\(key).title"] else {
            return issueID.replacingOccurrences(of: "_", with: " ").capitalized
        }
        return Self.fill(template, placeholders)
    }

    /// Replaces `{name}` placeholders.
    static func fill(_ template: String, _ placeholders: [String: String]) -> String {
        placeholders.reduce(template) { $0.replacingOccurrences(of: "{\($1.key)}", with: $1.value) }
    }
}

/// A config flow started by discovery (`config_entries/flow/subscribe`).
public struct HADiscoveredFlow: Sendable, Equatable, Identifiable {
    public let flowID: String
    public let handler: String
    public let source: String
    /// `title_placeholders.name`, the device name shown by the frontend.
    public let name: String?

    public var id: String { flowID }

    /// `DISCOVERY_SOURCES` of the frontend.
    public static let discoverySources: Set<String> = [
        "bluetooth", "dhcp", "discovery", "esphome", "hardware", "hassio", "homekit", "integration_discovery",
        "mqtt", "ssdp", "unignore", "usb", "zeroconf",
    ]

    public init?(json: JSONValue) {
        guard let id = json["flow_id"]?.stringValue, let handler = json["handler"]?.stringValue else { return nil }
        flowID = id
        self.handler = handler
        source = json["context"]?["source"]?.stringValue ?? ""
        name = json["context"]?["title_placeholders"]?["name"]?.stringCoerced
    }

    /// Applies one subscription message (a list of `{type: null|added|removed, flow_id, flow}`), like
    /// `_handleFlowMessages`: `null` entries are a full snapshot, only discovery sources count.
    public static func apply(_ message: JSONValue, to flows: [HADiscoveredFlow]?) -> [HADiscoveredFlow] {
        let messages = message.arrayValue ?? []
        if messages.isEmpty { return [] }
        var current = flows ?? []
        var added: [HADiscoveredFlow] = []
        var fullUpdate = false
        for item in messages {
            let type = item["type"]?.stringValue
            if type == "removed" {
                let id = item["flow_id"]?.stringValue
                current.removeAll { $0.flowID == id }
                continue
            }
            if type == nil { fullUpdate = true }
            if type == nil || type == "added", let flow = item["flow"].flatMap(HADiscoveredFlow.init(json:)),
               discoverySources.contains(flow.source) {
                added.append(flow)
            }
        }
        if added.isEmpty && !fullUpdate { return current }
        return (fullUpdate ? [] : current) + added
    }
}

extension HomeAssistantClient {
    /// Repair issues, refetched (debounced) on `repairs_issue_registry_updated` like
    /// `subscribeRepairsIssueRegistry`.
    public func subscribeRepairs() -> AsyncThrowingStream<[HARepairsIssue], Error> {
        let connection = connection
        return AsyncThrowingStream { continuation in
            let task = Task {
                func fetch() async throws {
                    let json = try await connection.send(["type": "repairs/list_issues"])
                    continuation.yield((json["issues"]?.arrayValue ?? []).compactMap(HARepairsIssue.init(json:)))
                }
                do {
                    let events = await connection.subscribeEvents("repairs_issue_registry_updated")
                    try await fetch()
                    for try await _ in events {
                        try await Task.sleep(for: .milliseconds(500))
                        try await fetch()
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Discovered devices waiting to be added (admin only).
    public func subscribeDiscoveredFlows() -> AsyncThrowingStream<[HADiscoveredFlow], Error> {
        let connection = connection
        return AsyncThrowingStream { continuation in
            let task = Task {
                var flows: [HADiscoveredFlow]?
                let stream = await connection.subscribe(["type": "config_entries/flow/subscribe"])
                do {
                    for try await message in stream {
                        flows = HADiscoveredFlow.apply(message, to: flows)
                        continuation.yield(flows ?? [])
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Backend translations of another category (`issues`, `title`) for some integrations.
    public func translations(category: String, integrations: [String]) async throws -> [String: String] {
        let language = translations.language
        let json = try await connection.send([
            "type": "frontend/get_translations", "language": .string(language), "category": .string(category),
            "integration": .array(integrations.map(JSONValue.string)),
        ])
        return (json["resources"]?.objectValue ?? [:]).compactMapValues(\.stringValue)
    }
}
