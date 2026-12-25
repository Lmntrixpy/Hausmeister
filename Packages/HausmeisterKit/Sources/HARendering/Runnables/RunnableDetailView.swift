import HACore
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Read-only view of an automation, scene or script: what it does, in readable steps, and
/// the configuration as YAML. Nothing can be edited here. The configuration commands need
/// admin rights (`automation/config`, `script/config`, `/api/config/scene/config`); other
/// users see what the entity's state tells: scene members, mode, last run.
public struct RunnableDetailView: View {
    let client: HomeAssistantClient
    let kind: HARunnableKind
    let entityID: String

    @State private var config: JSONValue?
    /// Entity registry id → entity id: steps made in the editor refer to entities by
    /// registry id (`config/entity_registry/list`, admin only like the configs).
    @State private var registryIDs: [String: String] = [:]
    @State private var loadError: String?
    @State private var loading = false

    public init(client: HomeAssistantClient, kind: HARunnableKind, entityID: String) {
        self.client = client
        self.kind = kind
        self.entityID = entityID
    }

    private var isAdmin: Bool { client.currentUser?.isAdmin ?? false }

    public var body: some View {
        let state = client.entities.state(entityID)
        List {
            header(state)
            switch kind {
            case .scene: sceneSections(state)
            case .automation, .script: stepSections
            }
            if let config {
                Section {
                    NavigationLink {
                        ConfigYAMLView(title: state?.friendlyName ?? entityID, yaml: HAYAML.string(config))
                    } label: {
                        Label("YAML anzeigen", systemImage: "doc.plaintext")
                    }
                }
            }
            if !isAdmin {
                Section {
                } footer: {
                    Text("Die vollständige Konfiguration können nur Administratoren ansehen. Bearbeiten ist nur in Home Assistant möglich.")
                }
            }
        }
        .navigationTitle(state?.friendlyName ?? entityID)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: client.connectionEpoch) { await load(state) }
    }

    // MARK: Header

    @ViewBuilder
    private func header(_ state: HAEntityState?) -> some View {
        Section {
            HStack(spacing: 14) {
                Image(systemName: EntityIcon.symbol(icon: state?.icon, state: state, entityID: entityID))
                    .font(.title)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(state?.friendlyName ?? entityID).font(.headline)
                    if let state {
                        Text(statusText(state)).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            if let description = description, !description.isEmpty {
                Text(description).font(.subheadline)
            }
            if kind != .scene, let mode = state?.attributes["mode"]?.stringValue ?? config?["mode"]?.stringValue {
                LabeledContent("Modus", value: Self.modeTitle(mode))
            }
            if let area = client.registry.areaName(of: entityID) {
                LabeledContent("Bereich", value: area)
            }
        }
    }

    private var description: String? {
        config?["description"]?.stringValue
    }

    private func statusText(_ state: HAEntityState) -> String {
        if state.isUnavailable { return String(localized: "Nicht verfügbar") }
        var parts: [String] = []
        if kind == .automation { parts.append(state.state == "on" ? String(localized: "Aktiviert") : String(localized: "Deaktiviert")) }
        if kind == .script, state.runningCount > 0 { parts.append(String(localized: "Läuft")) }
        if let date = state.lastRun {
            parts.append(String(localized: "Zuletzt \(date.formatted(.relative(presentation: .named)))"))
        } else {
            parts.append(String(localized: "Noch nie ausgeführt"))
        }
        return parts.joined(separator: " · ")
    }

    static func modeTitle(_ mode: String) -> String {
        switch mode {
        case "single": String(localized: "Einzeln")
        case "restart": String(localized: "Neu starten")
        case "queued": String(localized: "Warteschlange")
        case "parallel": String(localized: "Parallel")
        default: mode
        }
    }

    // MARK: Automations and scripts

    @ViewBuilder
    private var stepSections: some View {
        if let config {
            let description = describer.description(kind: kind, config: config)
            if kind == .automation {
                StepSection(title: String(localized: "Auslöser"), symbol: "bolt", steps: description.triggers,
                            empty: String(localized: "Keine Auslöser"))
                if !description.conditions.isEmpty {
                    StepSection(title: String(localized: "Bedingungen"), symbol: "checkmark.circle", steps: description.conditions, empty: "")
                }
            }
            StepSection(title: String(localized: "Aktionen"), symbol: "play", steps: description.actions,
                        empty: String(localized: "Keine Aktionen"))
        } else if loading {
            Section { ProgressView().frame(maxWidth: .infinity) }
        } else if let loadError {
            Section { Label(loadError, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
        }
    }

    private var describer: Describer { Describer(client: client, registryIDs: registryIDs) }

    // MARK: Scenes

    @ViewBuilder
    private func sceneSections(_ state: HAEntityState?) -> some View {
        let targets = config?["entities"]?.objectValue
        let members = targets.map { Array($0.keys) } ?? (state?.attributes["entity_id"]?.arrayValue ?? []).compactMap(\.stringValue)
        Section {
            if members.isEmpty {
                Text(loading ? String(localized: "Wird geladen …") : String(localized: "Keine Entitäten bekannt"))
                    .foregroundStyle(.secondary)
            }
            ForEach(members.sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }, id: \.self) { member in
                let current = client.entities.state(member)
                HStack(spacing: 12) {
                    Image(systemName: EntityIcon.symbol(icon: current?.icon, state: current, entityID: member))
                        .foregroundStyle(.secondary)
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name(member))
                        if let target = targets?[member] {
                            Text("Ziel: \(targetText(member, target))").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let current {
                        Text(client.displayState(current)).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Entitäten")
        } footer: {
            if targets == nil, !members.isEmpty {
                Text("Rechts steht der aktuelle Zustand. Die Zielzustände der Szene können nur Administratoren ansehen.")
            }
        }
    }

    private func name(_ entityID: String) -> String {
        client.entities.state(entityID)?.friendlyName ?? entityID
    }

    /// A scene target: the state plus the attributes that matter most, as HA shows states.
    private func targetText(_ entityID: String, _ target: JSONValue) -> String {
        let state = target["state"]?.stringCoerced ?? target.stringCoerced ?? "?"
        var attributes = target.objectValue ?? [:]
        attributes.removeValue(forKey: "state")
        var text = client.displayState(HAEntityState(entityID: entityID, state: state,
                                                     attributes: client.entities.state(entityID)?.attributes ?? [:]))
        if let brightness = attributes["brightness"]?.doubleValue, state == "on" {
            text += " · \(Int((brightness / 255 * 100).rounded())) %"
        }
        if let temperature = attributes["temperature"]?.stringCoerced {
            text += " · \(temperature)°"
        }
        return text
    }

    // MARK: Loading

    private func load(_ state: HAEntityState?) async {
        guard isAdmin else { return }
        loading = true
        defer { loading = false }
        do {
            switch kind {
            case .automation: config = try await client.automationConfig(entityID)
            case .script: config = try await client.scriptConfig(entityID)
            case .scene:
                // Only scenes made in the UI have an id and a stored config.
                guard let id = state?.attributes["id"]?.stringCoerced else { return }
                config = try await client.sceneConfig(id: id)
            }
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
        if kind != .scene, registryIDs.isEmpty, let list = try? await client.send(["type": "config/entity_registry/list"]) {
            registryIDs = Dictionary((list.arrayValue ?? []).compactMap { item -> (String, String)? in
                guard let id = item["id"]?.stringValue, let entityID = item["entity_id"]?.stringValue else { return nil }
                return (id, entityID)
            }, uniquingKeysWith: { first, _ in first })
        }
    }
}

/// Builds the describer with the current names (MainActor data copied for the pure code).
@MainActor
private struct Describer {
    let client: HomeAssistantClient
    let registryIDs: [String: String]

    func description(kind: HARunnableKind, config: JSONValue) -> HAConfigDescription {
        let entities = client.entities
        let names = Dictionary(uniqueKeysWithValues: entities.entityIDs.compactMap { id in entities.state(id).map { (id, $0.friendlyName) } })
        let devices = client.registry.devices.mapValues(\.name)
        let areas = client.registry.areas
        let registryIDs = registryIDs
        let client = client
        let describer = HAConfigDescriber(names: HAConfigNames(
            entity: { id in names[registryIDs[id] ?? id] ?? registryIDs[id] ?? id },
            device: { devices[$0] ?? $0 },
            area: { areas[$0] ?? $0 },
            state: { entityID, value in
                guard let entityID = entityID.map({ registryIDs[$0] ?? $0 }), HAEntityID.isValid(entityID) else { return value }
                // The describer runs synchronously inside this main-actor call.
                return MainActor.assumeIsolated {
                    client.displayState(HAEntityState(entityID: entityID, state: value,
                                                      attributes: client.entities.state(entityID)?.attributes ?? [:]))
                }
            }
        ))
        return kind == .script ? describer.script(config) : describer.automation(config)
    }
}

private struct StepSection: View {
    let title: String
    let symbol: String
    let steps: [HAConfigStep]
    let empty: String

    var body: some View {
        Section {
            if steps.isEmpty {
                Text(empty).foregroundStyle(.secondary)
            }
            ForEach(steps) { step in
                StepRow(step: step, depth: 0)
            }
        } header: {
            Label(title, systemImage: symbol)
        }
    }
}

private struct StepRow: View {
    let step: HAConfigStep
    let depth: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: step.symbol)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(step.title)
                    if let detail = step.detail {
                        Text(detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    if step.disabled {
                        Text("Deaktiviert").font(.caption.weight(.medium)).foregroundStyle(.orange)
                    }
                }
            }
            .opacity(step.disabled ? 0.55 : 1)
            ForEach(step.groups) { group in
                VStack(alignment: .leading, spacing: 6) {
                    if !group.title.isEmpty {
                        Text(group.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    ForEach(group.steps) { child in
                        StepRow(step: child, depth: depth + 1)
                    }
                }
                .padding(.leading, 14)
                .overlay(alignment: .leading) {
                    Rectangle().fill(.quaternary).frame(width: 2)
                }
                .padding(.leading, 10)
            }
        }
        .padding(.vertical, 2)
    }
}

/// The configuration as YAML, selectable and copyable, not editable.
private struct ConfigYAMLView: View {
    let title: String
    let yaml: String
    @State private var copied = 0

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            Text(yaml)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("YAML")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    #if canImport(UIKit)
                    UIPasteboard.general.string = yaml
                    #else
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(yaml, forType: .string)
                    #endif
                    copied += 1
                } label: {
                    Label(copied > 0 ? "Kopiert" : "Kopieren", systemImage: copied > 0 ? "checkmark" : "doc.on.doc")
                        .contentTransition(.symbolEffect(.replace))
                }
                ShareLink(item: yaml, preview: SharePreview(title))
            }
        }
        .sensoryFeedback(.success, trigger: copied) { _, new in new > 0 }
        .task(id: copied) {
            guard copied > 0 else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = 0
        }
    }
}
