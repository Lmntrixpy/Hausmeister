import HACore
import HADashboard
import SwiftUI

/// Native "more info" dialog: live state, primary control, history and attributes.
struct MoreInfoSheet: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.dismiss) private var dismiss
    let entityID: String

    var body: some View {
        NavigationStack {
            MoreInfoContent(entityID: entityID)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
                }
        }
        .presentationDetents([.medium, .large])
    }
}

/// The content of the more-info dialog; also pushed from the graph detail.
struct MoreInfoContent: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.moreInfoAccessory) private var accessory
    let entityID: String
    @State private var window = HistoryWindow(preset: .day)
    @State private var fullScreenCamera = false

    var body: some View {
        let state = context.entities.state(entityID)
        let domain = HAEntityID.domain(of: entityID)
        let translations = context.client.translations
            Form {
                if domain == "camera", state?.isUnavailable == false {
                    Section {
                        CameraLiveView(entityID: entityID, contentMode: .fit, showsControls: true)
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .listRowInsets(EdgeInsets())
                        Button("Vollbild", systemImage: "arrow.up.left.and.arrow.down.right") { fullScreenCamera = true }
                    }
                }
                Section {
                    VStack(spacing: 10) {
                        EntityIconBadge(
                            symbol: EntityIcon.symbol(icon: nil, state: state, entityID: entityID),
                            color: context.stateColor(state, entityID: entityID),
                            isActive: context.pendingToggles[entityID] ?? HAColor.isActive(state),
                            size: 72
                        )
                        Text(state.map { context.client.displayState($0) } ?? "—")
                            .font(.title2.weight(.semibold))
                            .contentTransition(.numericText())
                        if let changed = state?.lastChanged {
                            Text("Geändert \(changed.formatted(.relative(presentation: .named)))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                if ToggleResolver.toggleDomains.contains(domain), state?.isUnavailable == false {
                    Section {
                        Toggle("Eingeschaltet", isOn: Binding(get: { context.displayedIsOn(entityID) }, set: { _ in context.toggle(entityID) }))
                    }
                } else if ["scene", "script", "button", "input_button"].contains(domain) {
                    Section {
                        Button(domain == "scene" ? "Aktivieren" : domain == "script" ? "Ausführen" : "Drücken") {
                            if domain == "script" {
                                context.run(HAServiceCall(domain: "script", service: "turn_on", entityID: entityID), entity: entityID)
                            } else {
                                context.toggle(entityID)
                            }
                        }
                    }
                }
                if let accessory, state != nil {
                    accessory.content(entityID)
                }
                if Self.hasHistory(domain) {
                    Section("Verlauf") {
                        HistoryRangeControls(window: $window)
                        DetailedHistoryChart(entities: [GraphEntity(entityID: entityID, name: nil, color: nil)], window: window, chartHeight: 200)
                            .padding(.vertical, 4)
                    }
                    LogbookSection(entityIDs: [entityID], window: window)
                }
                if let attributes = state?.attributes, !attributes.isEmpty {
                    Section("Attribute") {
                        ForEach(attributes.keys.sorted().filter { !Self.hidden.contains($0) }, id: \.self) { key in
                            LabeledContent(translations.attributeName(key, domain: domain) ?? key.replacingOccurrences(of: "_", with: " ").capitalized) {
                                Text(Self.format(attributes[key]!)).multilineTextAlignment(.trailing)
                            }
                        }
                    }
                }
                Section {
                    LabeledContent("Entität", value: entityID).font(.caption)
                }
            }
            #if os(iOS)
            .fullScreenCover(isPresented: $fullScreenCamera) { CameraFullScreenView(entityID: entityID) }
            #endif
            .navigationTitle(state?.friendlyName ?? entityID)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .onChange(of: state) { context.stateDidChange(entityID) }
    }

    /// Domains the frontend shows no history for (`DOMAINS_NO_INFO` / stateless ones).
    nonisolated static func hasHistory(_ domain: String) -> Bool {
        !["scene", "script", "button", "input_button", "event", "automation", "update", "image", "camera", "notify", "tts", "stt", "conversation", "assist_satellite"].contains(domain)
    }

    static let hidden: Set<String> = ["friendly_name", "icon", "entity_picture", "supported_features", "supported_color_modes", "attribution"]

    static func format(_ value: JSONValue) -> String {
        switch value {
        case .array(let items): return items.compactMap(\.stringCoerced).joined(separator: ", ")
        case .object: return (try? value.serializedString(sortedKeys: true)) ?? ""
        case .null: return "—"
        default: return value.stringCoerced ?? ""
        }
    }
}

/// The more-info dialog outside a dashboard (e.g. opened from a widget): brings its own
/// context for the given client.
public struct EntityDetailsSheet: View {
    @State private var context: DashboardContext
    let entityID: String

    public init(client: HomeAssistantClient, entityID: String) {
        _context = State(initialValue: DashboardContext(client: client, dashboardPath: ""))
        self.entityID = entityID
    }

    public var body: some View {
        MoreInfoSheet(entityID: entityID)
            .environment(context)
    }
}

extension EnvironmentValues {
    /// Extra section the app adds to every entity's details (e.g. "Als Live-Aktivität
    /// anzeigen"), so the package stays free of app-only frameworks.
    @Entry public var moreInfoAccessory: MoreInfoAccessory? = nil
}

/// A section for the entity details; compared by `id` (closures are not comparable, and
/// SwiftUI would otherwise treat every update as a change).
public struct MoreInfoAccessory: Equatable, Sendable {
    let id: String
    let content: @MainActor @Sendable (String) -> AnyView

    public init(id: String, content: @escaping @MainActor @Sendable (String) -> AnyView) {
        self.id = id
        self.content = content
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}
