import Foundation
import HACore
import HADashboard

extension StrategyContext {
    /// A snapshot of the client's states, registries, config and user for strategy generation.
    @MainActor
    public init(client: HomeAssistantClient, panels: Set<String> = []) {
        var states: [String: HAEntityState] = [:]
        for id in client.entities.entityIDs {
            if let state = client.entities.state(id) { states[id] = state }
        }
        self.init(states: states, registry: client.registry, translations: client.translations, config: client.config,
                  isAdmin: client.currentUser?.isAdmin ?? false, userName: client.currentUser?.name,
                  loader: ClientStrategyLoader(client: client), panels: panels)
    }
}

private struct ClientStrategyLoader: StrategyDataLoader {
    let client: HomeAssistantClient

    func energyPreferences() async -> EnergyPreferences? {
        guard let json = try? await client.send(["type": "energy/get_prefs"]) else { return nil }
        return EnergyPreferences(json: json)
    }

    func send(_ command: [String: JSONValue]) async throws -> JSONValue {
        try await client.send(command)
    }
}

/// Inputs that make a strategy dashboard regenerate: the stored config, the registries and the
/// set of entities (not their states), like the frontend's `registryDependencies`.
public struct StrategyExpansionKey: Equatable {
    public let raw: JSONValue?
    public let registry: HARegistry
    public let entityIDs: [String]
    public let language: String

    @MainActor
    public init(raw: JSONValue?, client: HomeAssistantClient) {
        self.raw = raw
        registry = client.registry
        entityIDs = client.entities.entityIDs
        language = client.translations.language
    }
}
