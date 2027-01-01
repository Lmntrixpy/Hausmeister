import HACore
import HADashboard
import SwiftUI

/// Native "more info" dialog: live state, primary control, history and attributes.
struct MoreInfoSheet: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    let entityID: String
    @State private var detent: PresentationDetent = .medium

    var body: some View {
        NavigationStack {
            MoreInfoContent(entityID: entityID)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
                }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .moreInfoSheetSizing()
        // iPad: open fully, the two columns need the height.
        .onAppear { if sizeClass == .regular { detent = .large } }
    }
}

private extension View {
    /// iPad: a page-sized sheet, so controls and history fit side by side.
    @ViewBuilder
    func moreInfoSheetSizing() -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            presentationSizing(.page)
        } else {
            self
        }
    }
}

/// The content of the more-info dialog; also pushed from the graph detail.
///
/// Laid out to use the space: a compact header (state and the main switch in one row),
/// the entity's controls as in the frontend's more-info (brightness, colour, position,
/// modes, …), then history and logbook. Attributes are folded away. On wide sheets
/// (iPad) controls and history sit side by side.
struct MoreInfoContent: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.moreInfoAccessory) private var accessory
    let entityID: String
    @State private var window = HistoryWindow(preset: .day)
    @State private var fullScreenCamera = false
    @State private var showsAttributes = false

    /// Below this width everything is one column.
    static let twoColumnWidth: CGFloat = 720

    var body: some View {
        let state = context.entities.state(entityID)
        let domain = HAEntityID.domain(of: entityID)
        GeometryReader { proxy in
            if proxy.size.width >= Self.twoColumnWidth, Self.hasHistory(domain) {
                HStack(spacing: 0) {
                    // Each column gets its own, even margins; the sheet's would only
                    // inset the outer edges and leave the cards touching the divider.
                    Form { primarySections(state: state, domain: domain) }
                        .contentMargins(.horizontal, 20, for: .scrollContent)
                        .frame(width: min(440, proxy.size.width * 0.45))
                    Divider()
                    Form { historySections(wide: true) }
                        .contentMargins(.horizontal, 20, for: .scrollContent)
                }
            } else {
                Form {
                    primarySections(state: state, domain: domain)
                    if Self.hasHistory(domain) { historySections(wide: false) }
                }
            }
        }
        // Less empty space between and above the sections.
        #if os(iOS)
        .listSectionSpacing(.compact)
        #endif
        .contentMargins(.top, 8, for: .scrollContent)
        #if os(iOS)
        .fullScreenCover(isPresented: $fullScreenCamera) { CameraFullScreenView(entityID: entityID) }
        #endif
        .navigationTitle(state?.friendlyName ?? entityID)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .entityEditing(client: context.client, entityID: entityID)
        .onChange(of: state) { context.stateDidChange(entityID) }
    }

    // MARK: - Sections

    @ViewBuilder
    private func primarySections(state: HAEntityState?, domain: String) -> some View {
        if domain == "camera", state?.isUnavailable == false {
            Section {
                Group {
                    // One stream is enough; full screen has its own.
                    if fullScreenCamera {
                        Color.black
                    } else {
                        CameraLiveView(entityID: entityID, contentMode: .fit, showsControls: true)
                    }
                }
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .listRowInsets(EdgeInsets())
                Button("Vollbild", systemImage: "arrow.up.left.and.arrow.down.right") { fullScreenCamera = true }
            }
        }
        Section { header(state: state, domain: domain) }
        let features = Self.features(for: domain).filter { feature in
            feature["type"]?.stringValue.map { CardFeatureSupport.supports($0, state) } ?? false
        }
        if !features.isEmpty, state?.isUnavailable == false {
            Section {
                CardFeaturesView(features: features, entityID: entityID, tint: context.stateColor(state, entityID: entityID))
                    .padding(.vertical, 4)
            }
        }
        if let state, !state.isUnavailable, ValueInput.domains.contains(domain) {
            Section { ValueInput(entityID: entityID, domain: domain, state: state) }
        }
        if domain == "script", state?.isUnavailable == false {
            ScriptInputSection(client: context.client, entityID: entityID)
        }
        if domain == "media_player" {
            MediaPlayerActionsSection(entityID: entityID)
        }
        if domain == "todo", state?.isUnavailable == false {
            Section { TodoListContent(entityID: entityID) }
        }
        if domain == "calendar", state?.isUnavailable == false {
            Section { CalendarAgenda(entityIDs: [entityID], initialView: nil, title: String(localized: "Termine"), scrolls: false) }
        }
        if let accessory, state != nil {
            accessory.content(entityID)
        }
        attributesSection(state: state, domain: domain)
    }

    @ViewBuilder
    private func historySections(wide: Bool) -> some View {
        Section("Verlauf") {
            HistoryRangeControls(window: $window)
                .listRowSeparator(.hidden)
            DetailedHistoryChart(entities: [GraphEntity(entityID: entityID, name: nil, color: nil)], window: window,
                                 chartHeight: wide ? 260 : 180)
                .padding(.vertical, 4)
        }
        LogbookSection(entityIDs: [entityID], window: window, collapsedLimit: wide ? 10 : 5)
    }

    /// Icon, state, since when and where, with the main switch or run button on the right.
    private func header(state: HAEntityState?, domain: String) -> some View {
        let available = state.map { !$0.isUnavailable } ?? false
        return HStack(spacing: 14) {
            EntityIconBadge(
                symbol: EntityIcon.symbol(icon: nil, state: state, entityID: entityID),
                color: context.stateColor(state, entityID: entityID),
                isActive: context.pendingToggles[entityID] ?? HAColor.isActive(state),
                size: 52
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(headline(state))
                    .font(.title2.weight(.semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
                Text(subtitle(state))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if available { primaryControl(domain: domain) }
        }
        .padding(.vertical, 4)
    }

    /// The state, plus the value that matters most for the domain (as the frontend's
    /// more-info header): brightness, position, current → target temperature.
    private func headline(_ state: HAEntityState?) -> String {
        guard let state else { return "—" }
        let text = context.client.displayState(state)
        guard !state.isUnavailable else { return text }
        let percent = { (value: Double) in (value / 100).formatted(.percent.precision(.fractionLength(0))) }
        switch state.domain {
        case "light" where state.state == "on":
            guard let brightness = state.attributes["brightness"]?.doubleValue else { return text }
            return "\(text) · \(percent((brightness / 255 * 100).rounded()))"
        case "cover", "valve":
            guard let position = state.attributes["current_position"]?.doubleValue, position > 0, position < 100 else { return text }
            return "\(text) · \(percent(position))"
        case "fan" where state.state == "on":
            guard let speed = state.attributes["percentage"]?.doubleValue else { return text }
            return "\(text) · \(percent(speed))"
        case "media_player":
            guard let title = state.attributes["media_title"]?.stringValue else { return text }
            return title
        case "climate", "water_heater":
            let unit = context.client.config?.unitSystem["temperature"] ?? "°C"
            let format = { (value: Double) in "\(value.formatted(.number.precision(.fractionLength(0...1)))) \(unit)" }
            let current = state.attributes["current_temperature"]?.doubleValue
            let target = state.attributes["temperature"]?.doubleValue
            switch (current, target) {
            case let (current?, target?): return "\(format(current)) → \(format(target))"
            case let (current?, nil): return "\(text) · \(format(current))"
            default: return text
            }
        default:
            return text
        }
    }

    /// "Wohnzimmer · vor 5 Minuten"
    private func subtitle(_ state: HAEntityState?) -> String {
        let area = context.client.registry.areaName(of: entityID)
        let changed = state?.lastChanged.map { $0.formatted(.relative(presentation: .named)) }
        let parts = [area, changed].compactMap { $0 }
        return parts.isEmpty ? entityID : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func primaryControl(domain: String) -> some View {
        if ToggleResolver.toggleDomains.contains(domain) {
            Toggle("Eingeschaltet", isOn: Binding(get: { context.displayedIsOn(entityID) }, set: { _ in context.toggle(entityID) }))
                .labelsHidden()
        } else if domain == "script", !context.client.fields(ofScript: entityID).isEmpty {
            // Runs from the form below.
            EmptyView()
        } else if ["scene", "script", "button", "input_button"].contains(domain) {
            Button(domain == "scene" ? "Aktivieren" : domain == "script" ? "Ausführen" : "Drücken") {
                if domain == "script" {
                    context.runScript(entityID)
                } else {
                    context.toggle(entityID)
                }
            }
            .buttonStyle(.borderedProminent)
        }
    }

    /// Folded away: rarely needed, and long for some entities (media players, weather).
    @ViewBuilder
    private func attributesSection(state: HAEntityState?, domain: String) -> some View {
        let translations = context.client.translations
        let keys = (state?.attributes.keys.sorted() ?? []).filter { !Self.hidden.contains($0) }
        Section {
            DisclosureGroup(isExpanded: $showsAttributes) {
                ForEach(keys, id: \.self) { key in
                    LabeledContent(translations.attributeName(key, domain: domain) ?? key.replacingOccurrences(of: "_", with: " ").capitalized) {
                        Text(Self.format(state?.attributes[key] ?? .null))
                            .multilineTextAlignment(.trailing)
                            .textSelection(.enabled)
                    }
                }
                LabeledContent("Entität") {
                    Text(entityID).font(.callout.monospaced()).textSelection(.enabled)
                }
            } label: {
                LabeledContent("Attribute") {
                    if !keys.isEmpty { Text(keys.count.formatted()) }
                }
            }
        }
    }

    // MARK: - Controls per domain

    /// The controls the frontend's more-info shows, as tile features (unsupported ones are
    /// filtered with `CardFeatureSupport`, so only what the entity can do appears).
    nonisolated static func features(for domain: String) -> [JSONValue] {
        let types: [String] = switch domain {
        case "light": ["light-brightness", "light-color-temp", "light-color", "light-effect"]
        case "cover": ["cover-open-close", "cover-position", "cover-tilt", "cover-tilt-position"]
        case "valve": ["valve-open-close", "valve-position"]
        case "fan": ["fan-speed", "fan-preset-modes", "fan-oscillate", "fan-direction"]
        case "climate": ["target-temperature", "climate-hvac-modes", "climate-preset-modes", "climate-fan-modes",
                         "climate-swing-modes", "climate-swing-horizontal-modes", "target-humidity"]
        case "humidifier": ["target-humidity", "humidifier-modes"]
        case "water_heater": ["target-temperature", "water-heater-operation-modes"]
        case "media_player": ["media-player-playback", "media-player-volume-slider", "media-player-source", "media-player-sound-mode"]
        case "alarm_control_panel": ["alarm-modes"]
        case "lock": ["lock-commands", "lock-open-door"]
        case "vacuum": ["vacuum-commands", "vacuum-fan-speed"]
        case "lawn_mower": ["lawn-mower-commands"]
        case "number", "input_number": ["numeric-input"]
        case "select", "input_select": ["select-options"]
        case "counter": ["counter-actions"]
        case "timer": ["timer-actions"]
        case "update": ["update-actions"]
        case "weather": ["temperature-forecast"]
        default: []
        }
        return types.map { type in
            switch type {
            case "vacuum-commands": ["type": .string(type), "commands": ["start_pause", "stop", "clean_spot", "locate", "return_home"]]
            case "light-color": ["type": .string(type), "controls": "hue_saturation"]
            default: ["type": .string(type)]
            }
        }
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

/// The more-info content as a pushed page (entity list), with its own context.
public struct EntityDetailsPage: View {
    @State private var context: DashboardContext
    let entityID: String

    public init(client: HomeAssistantClient, entityID: String) {
        _context = State(initialValue: DashboardContext(client: client, dashboardPath: ""))
        self.entityID = entityID
    }

    public var body: some View {
        MoreInfoContent(entityID: entityID)
            .overlay(alignment: .bottom) {
                if let error = context.actionError {
                    ActionErrorBanner(message: error) { context.actionError = nil }
                }
            }
            .sensoryFeedback(.success, trigger: context.actionCount)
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
