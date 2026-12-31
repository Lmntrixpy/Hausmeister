import HACore
import HADashboard
import MapKit
import SwiftUI

// MARK: - Logbook

/// `type: logbook` – recent state changes of the configured entities.
struct LogbookCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var entries: [HALogbookEntry] = []
    @State private var loaded = false
    @State private var showsHistory = false

    var body: some View {
        let entityIDs = Self.entityIDs(card)
        let hours = card["hours_to_show"]?.doubleValue ?? 24
        // Reload when any of the entities changes (the logbook gets a new line).
        let signature = entityIDs.map { context.entities.state($0)?.lastChanged?.timeIntervalSince1970 ?? 0 }

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let title = card["title"]?.stringValue { Text(title).font(.headline) }
                Spacer()
                if !entityIDs.isEmpty {
                    Button {
                        showsHistory = true
                    } label: {
                        Image(systemName: "calendar")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Älteres Logbuch anzeigen")
                }
            }
            if !loaded {
                ProgressView().frame(maxWidth: .infinity, minHeight: 80)
            } else if entries.isEmpty {
                Text("Keine Einträge").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 60)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(entries.prefix(100)) { entry in
                            LogbookRow(entry: entry)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .cardSurface(padding: 14)
        .sheet(isPresented: $showsHistory) {
            LogbookHistorySheet(title: card["title"]?.stringValue, entityIDs: entityIDs, hours: hours)
        }
        .task(id: "\(entityIDs)|\(hours)|\(signature)|\(context.client.connectionEpoch)") {
            guard !entityIDs.isEmpty else { loaded = true; return }
            if let result = try? await context.client.logbook(entityIDs: entityIDs, start: Date().addingTimeInterval(-hours * 3600)) {
                entries = result
            }
            loaded = true
        }
    }

    nonisolated static func entityIDs(_ card: CardConfig) -> [String] {
        let list = card["target"]?["entity_id"] ?? card["entities"]
        if let single = list?.stringValue { return [single] }
        return (list?.arrayValue ?? []).compactMap { $0.stringValue ?? $0["entity"]?.stringValue }
    }
}

struct LogbookRow: View {
    @Environment(DashboardContext.self) private var context
    let entry: HALogbookEntry

    var body: some View {
        let state = entry.entityID.flatMap { context.entities.state($0) }
        let text: String = {
            if let message = entry.message { return message }
            guard let value = entry.state else { return "" }
            if let entityID = entry.entityID {
                return context.client.displayState(HAEntityState(entityID: entityID, state: value, attributes: state?.attributes ?? [:]))
            }
            return value
        }()
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: EntityIcon.symbol(icon: nil, state: entry.state.map { HAEntityState(entityID: entry.entityID ?? "", state: $0, attributes: state?.attributes ?? [:]) }, entityID: entry.entityID))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name ?? entry.entityID.map { context.name(nil, entityID: $0) } ?? "")
                    .font(.subheadline.weight(.medium))
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text(entry.when, format: .relative(presentation: .named))
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The logbook of a time span from the date picker (logbook card and more-info).
struct LogbookHistorySheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String?
    let entityIDs: [String]
    @State private var window: HistoryWindow

    init(title: String?, entityIDs: [String], hours: Double) {
        self.title = title
        self.entityIDs = entityIDs
        _window = State(initialValue: HistoryWindow(preset: .closest(hours: hours)))
    }

    var body: some View {
        NavigationStack {
            List {
                Section { HistoryRangeControls(window: $window) }
                LogbookSection(entityIDs: entityIDs, window: window, limit: 500, header: false)
            }
            .navigationTitle(title ?? String(localized: "Logbuch"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
    }
}

/// Logbook entries of a time span, newest first (`logbook/get_events`).
struct LogbookSection: View {
    @Environment(DashboardContext.self) private var context
    let entityIDs: [String]
    let window: HistoryWindow
    var limit = 30
    var header = true
    /// Shows only this many entries until "Alle anzeigen" (entity details).
    var collapsedLimit: Int?

    @State private var entries: [HALogbookEntry] = []
    @State private var loaded = false
    @State private var expanded = false

    var body: some View {
        Section {
            if !loaded {
                ProgressView().frame(maxWidth: .infinity)
            } else if entries.isEmpty {
                Text("Keine Einträge in diesem Zeitraum").foregroundStyle(.secondary)
            } else {
                let shown = collapsedLimit.map { expanded ? limit : min($0, limit) } ?? limit
                ForEach(entries.prefix(shown)) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        LogbookRow(entry: entry)
                        Text(entry.when.formatted(.dateTime.day().month().hour().minute()))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 32)
                    }
                }
                if let collapsedLimit, !expanded, entries.count > collapsedLimit {
                    Button("Alle \(min(entries.count, limit)) anzeigen") { withAnimation(.smooth) { expanded = true } }
                        .font(.subheadline)
                } else if entries.count > limit {
                    Text("\(entries.count - limit) weitere Einträge – wähle einen kürzeren Zeitraum.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            if header { Text("Logbuch") }
        }
        .task(id: "\(entityIDs)|\(Int(window.start.timeIntervalSince1970))|\(Int(window.end.timeIntervalSince1970 / 60))|\(context.client.connectionEpoch)") {
            loaded = false
            let result = (try? await context.client.logbook(entityIDs: entityIDs, start: window.start, end: window.end)) ?? []
            guard !Task.isCancelled else { return }
            entries = result.sorted { $0.when > $1.when }
            loaded = true
        }
    }
}

// MARK: - To-do list

/// `type: todo-list` (and legacy `shopping-list`) – items of a `todo` entity: check off,
/// add, and clear completed items via the `todo.*` services.
struct TodoListCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var items: [HATodoItem] = []
    @State private var newItem = ""
    @State private var loaded = false

    var body: some View {
        let entityID = card.entity ?? (card.type == "shopping-list" ? "todo.shopping_list" : "")
        let state = context.entities.state(entityID)
        let open = items.filter { !$0.isCompleted }
        let done = items.filter(\.isCompleted)
        let hideCompleted = card["hide_completed"]?.boolValue ?? false
        let hideCreate = card["hide_create"]?.boolValue ?? false

        VStack(alignment: .leading, spacing: 6) {
            Text(card["title"]?.stringValue ?? context.name(nil, entityID: entityID)).font(.headline).padding(.bottom, 4)
            if !hideCreate {
                HStack {
                    TextField("Eintrag hinzufügen", text: $newItem)
                        .onSubmit(add)
                        .submitLabel(.done)
                    Button(action: add) { Image(systemName: "plus.circle.fill").font(.title3) }
                        .buttonStyle(.borderless)
                        .disabled(newItem.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityLabel("Hinzufügen")
                }
                .padding(10)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            }
            if !loaded {
                ProgressView().frame(maxWidth: .infinity, minHeight: 60)
            } else if open.isEmpty {
                Text("Keine offenen Einträge").font(.footnote).foregroundStyle(.secondary).padding(.vertical, 6)
            }
            ForEach(open) { item in row(item, entityID: entityID) }
            if !hideCompleted && !done.isEmpty {
                HStack {
                    Text("Erledigt").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Entfernen", role: .destructive) {
                        context.run(HAServiceCall(domain: "todo", service: "remove_completed_items", entityID: entityID), entity: entityID)
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                }
                .padding(.top, 6)
                ForEach(done) { item in row(item, entityID: entityID) }
            }
        }
        .cardSurface(padding: 14)
        .task(id: "\(entityID)|\(state?.lastUpdated?.timeIntervalSince1970 ?? 0)|\(context.client.connectionEpoch)") {
            // The entity's state (open item count) changes with every edit: reload then.
            if let result = try? await context.client.todoItems(entityID: entityID) { items = result }
            loaded = true
        }
    }

    private func row(_ item: HATodoItem, entityID: String) -> some View {
        Button {
            context.run(HAServiceCall(domain: "todo", service: "update_item", entityID: entityID,
                                      data: ["item": .string(item.uid), "status": .string(item.isCompleted ? "needs_action" : "completed")]), entity: entityID)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(item.isCompleted ? Color.accentColor : .secondary)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.summary)
                        .strikethrough(item.isCompleted)
                        .foregroundStyle(item.isCompleted ? .secondary : .primary)
                    if let due = item.due {
                        Text(due).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(item.isCompleted ? .isSelected : [])
    }

    private func add() {
        let text = newItem.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        let entityID = card.entity ?? "todo.shopping_list"
        context.run(HAServiceCall(domain: "todo", service: "add_item", entityID: entityID, data: ["item": .string(text)]), entity: entityID)
        newItem = ""
    }
}

// MARK: - Map

/// `type: map` – entities with coordinates (persons, device trackers, zones) on a native map.
struct MapCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var position: MapCameraPosition = .automatic

    var body: some View {
        // `show_all` (the built-in map) takes every entity that has a position.
        let entities = card["show_all"]?.boolValue == true
            ? context.entities.entityIDs.filter { ["person", "device_tracker", "zone", "geo_location"].contains(HAEntityID.domain(of: $0)) }
            : GraphEntity.list(card["entities"]).map(\.entityID)
        let points = entities.compactMap { id -> MapPoint? in
            guard let state = context.entities.state(id),
                  let lat = state.attributes["latitude"]?.doubleValue,
                  let lon = state.attributes["longitude"]?.doubleValue else { return nil }
            return MapPoint(entityID: id, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
                            radius: HAEntityID.domain(of: id) == "zone" ? state.attributes["radius"]?.doubleValue : nil,
                            picture: state.attributes["entity_picture"]?.stringValue)
        }

        ZStack(alignment: .topLeading) {
            Map(position: $position) {
                ForEach(points) { point in
                    if let radius = point.radius {
                        MapCircle(center: point.coordinate, radius: radius)
                            .foregroundStyle(Color.orange.opacity(0.2))
                            .stroke(Color.orange, lineWidth: 1)
                    }
                    Annotation(context.name(nil, entityID: point.entityID), coordinate: point.coordinate) {
                        // MapKit hosts annotations on their own, without this view's environment.
                        MapMarker(point: point).environment(context)
                    }
                }
            }
            .mapStyle(card["theme_mode"]?.stringValue == "dark" ? .standard(elevation: .flat, emphasis: .muted) : .standard)
            if let title = card["title"]?.stringValue {
                Text(title).font(.headline)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .glassSurface(in: Capsule())
                    .padding(10)
            }
        }
        .frame(minHeight: 200, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onChange(of: points.map(\.entityID)) { position = .automatic }
    }
}

struct MapPoint: Identifiable {
    let entityID: String
    let coordinate: CLLocationCoordinate2D
    let radius: Double?
    let picture: String?
    var id: String { entityID }
}

private struct MapMarker: View {
    @Environment(DashboardContext.self) private var context
    let point: MapPoint

    var body: some View {
        let state = context.entities.state(point.entityID)
        ZStack {
            if let picture = point.picture {
                RemoteImage(path: picture, contentMode: .fill)
            } else {
                Image(systemName: EntityIcon.symbol(icon: nil, state: state, entityID: point.entityID))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 36, height: 36)
        .background(Color.accentColor)
        .clipShape(Circle())
        .overlay(Circle().stroke(.white, lineWidth: 2))
        .shadow(radius: 2)
        .onTapGesture { context.perform(CardAction(kind: .moreInfo(entity: nil)), entity: point.entityID) }
    }
}

// MARK: - Plant status

/// `type: plant-status` – a `plant` entity with its sensor readings and problems.
struct PlantStatusCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    private static let readings: [(key: String, symbol: String)] = [
        ("moisture", "drop.fill"), ("temperature", "thermometer.medium"), ("brightness", "sun.max.fill"),
        ("conductivity", "bolt.fill"), ("battery", "battery.75percent"),
    ]

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let problem = state?.attributes["problem"]?.stringValue ?? "none"
        let units = state?.attributes["unit_of_measurement_dict"]

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "leaf.fill").foregroundStyle(context.namedColor("green") ?? .green)
                Text(context.name(card["name"], entityID: entityID)).font(.headline)
                Spacer()
            }
            HStack(spacing: 4) {
                ForEach(Self.readings, id: \.key) { reading in
                    if let value = state?.attributes[reading.key] {
                        let bad = problem.contains(reading.key)
                        VStack(spacing: 4) {
                            Image(systemName: reading.symbol)
                                .foregroundStyle(bad ? (context.namedColor("red") ?? .red) : .secondary)
                            Text("\(value.stringCoerced ?? "") \(units?[reading.key]?.stringValue ?? "")")
                                .font(.caption.monospacedDigit())
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            let sensor = state?.attributes["sensors"]?[reading.key]?.stringValue
                            context.perform(CardAction(kind: .moreInfo(entity: nil)), entity: sensor ?? entityID)
                        }
                    }
                }
            }
        }
        .cardSurface(padding: 14)
    }
}

// MARK: - Date

/// `type: date` – today's date in the configured size and format.
struct DateCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let size = card["date_size"]?.stringValue ?? "small"
        let zone = card["time_zone"]?.stringValue.flatMap(TimeZone.init(identifier:)) ?? context.client.config?.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current
        TimelineView(.everyMinute) { timeline in
            VStack(alignment: size == "small" ? .leading : .center, spacing: 2) {
                if let title = card["title"]?.stringValue {
                    Text(title).font(.subheadline).foregroundStyle(.secondary)
                }
                Text(Self.format(timeline.date, format: card["date_format"]?.stringValue, size: size, zone: zone))
                    .font(size == "large" ? .system(.largeTitle, design: .rounded).weight(.semibold) : size == "medium" ? .title2.weight(.semibold) : .headline)
                    .minimumScaleFactor(0.6)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: size == "small" ? .leading : .center)
        }
        .modifier(OptionalCardSurface(enabled: !(card["no_background"]?.boolValue ?? false)))
    }

    nonisolated static func format(_ date: Date, format: String?, size: String, zone: TimeZone) -> String {
        var style = Date.FormatStyle(timeZone: zone)
        switch format {
        case "short": style = style.day().month(.twoDigits).year()
        case "long": style = style.weekday(.wide).day().month(.wide).year()
        case "weekday": style = style.weekday(.wide)
        case "day_month": style = style.day().month(.wide)
        default: style = size == "small" ? style.weekday(.abbreviated).day().month(.abbreviated) : style.weekday(.wide).day().month(.wide)
        }
        return date.formatted(style)
    }
}

private struct OptionalCardSurface: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.cardSurface(padding: 12) } else { content.padding(4) }
    }
}

// MARK: - Toggle group

/// `type: toggle-group` – one button that switches a group of entities together.
struct ToggleGroupCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entities = GraphEntity.list(card["entities"]).map(\.entityID)
        let onCount = entities.filter { context.displayedIsOn($0) }.count
        let anyOn = onCount > 0
        let color = card["color"]?.stringValue.flatMap { context.namedColor($0) } ?? (entities.first.map { context.stateColor(context.entities.state($0), entityID: $0) } ?? .accentColor)
        let vertical = card["vertical"]?.boolValue ?? false

        Button {
            for id in entities where context.displayedIsOn(id) == anyOn { context.toggle(id) }
        } label: {
            let layout = vertical ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Image(systemName: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: entities.first.flatMap { context.entities.state($0) }, entityID: entities.first))
                    .font(.title3)
                    .foregroundStyle(anyOn ? color : .secondary)
                    .frame(width: 40, height: 40)
                    .background((anyOn ? color : Color.secondary).opacity(0.15), in: Circle())
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: vertical ? .center : .leading, spacing: 1) {
                    Text(card["title"]?.stringValue ?? card["name"]?.stringValue ?? String(localized: "Gruppe")).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(anyOn ? "\(onCount) von \(entities.count) an" : "Alle aus").font(.caption).foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                if !vertical { Spacer(minLength: 0) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(PressableButtonStyle())
        .cardSurface(padding: 10)
    }
}

// MARK: - Distribution

/// `type: distribution` – the share of each entity's value in a stacked bar with legend.
struct DistributionCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entities = GraphEntity.list(card["entities"])
        let values = entities.enumerated().map { index, entity in
            (entity, max(0, Double(context.entities.state(entity.entityID)?.state ?? "") ?? 0), GraphPalette.color(index, custom: entity.color, context: context))
        }
        let total = values.reduce(0) { $0 + $1.1 }
        let unit = entities.first.flatMap { context.entities.state($0.entityID)?.attributes["unit_of_measurement"]?.stringValue } ?? ""

        VStack(alignment: .leading, spacing: 10) {
            if let title = card["title"]?.stringValue { Text(title).font(.headline) }
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    ForEach(Array(values.enumerated()), id: \.offset) { _, item in
                        if total > 0, item.1 > 0 {
                            item.2.frame(width: max(2, (proxy.size.width - 2 * CGFloat(values.count)) * item.1 / total))
                        }
                    }
                    if total == 0 { Color.secondary.opacity(0.2) }
                }
                .clipShape(Capsule())
            }
            .frame(height: 14)
            .animation(.snappy, value: values.map(\.1))
            FlowLegend(items: values.map { item in
                (context.name(item.0.name, entityID: item.0.entityID),
                 "\(item.1.formatted(.number.precision(.fractionLength(0...1)))) \(unit)",
                 item.2)
            })
        }
        .cardSurface(padding: 14)
    }
}

private struct FlowLegend: View {
    let items: [(String, String, Color)]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 6) {
                    Circle().fill(item.2).frame(width: 8, height: 8)
                    Text(item.0).font(.caption).lineLimit(1)
                    Text(item.1).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Alert

/// `type: alert` – a binary entity shown as an alert tile: coloured and (optionally)
/// pulsing while active.
struct AlertCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let active = HAColor.isActive(state)
        let alertColor = context.namedColor(card["alert_color"]?.stringValue ?? "red") ?? .red
        let clearColor = context.namedColor(card["clear_color"]?.stringValue ?? "green") ?? .green
        let color = active ? alertColor : clearColor
        let vertical = card["vertical"]?.boolValue ?? false
        let tap = CardAction.parse(card["tap_action"], fallback: CardAction(kind: .moreInfo(entity: nil)))
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))

        layout {
            Image(systemName: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID))
                .font(.title3)
                .foregroundStyle(active ? .white : color)
                .frame(width: 40, height: 40)
                .background(active ? color : color.opacity(0.15), in: Circle())
                .modifier(OptionalPulse(enabled: active && (card["pulse"]?.boolValue ?? true)))
            VStack(alignment: vertical ? .center : .leading, spacing: 1) {
                Text(context.name(card["name"], entityID: entityID)).font(.subheadline.weight(.semibold)).lineLimit(1)
                if card["hide_state"]?.boolValue != true {
                    Text(state.map { context.client.displayState($0) } ?? "—").font(.caption).foregroundStyle(.secondary)
                }
            }
            if !vertical { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .cardSurface(padding: 10)
        .background(active ? color.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { context.perform(tap, entity: entityID) }
    }
}

// MARK: - Updates

/// `type: updates` – number of available updates (`update.*` entities that are on).
struct UpdatesCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let pending = context.entities.entityIDs.filter { HAEntityID.domain(of: $0) == "update" && context.entities.state($0)?.state == "on" }
        let vertical = card["vertical"]?.boolValue ?? false
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))
        let color = pending.isEmpty ? Color.secondary : (context.namedColor("blue") ?? .blue)

        if !(pending.isEmpty && card["hide_empty"]?.boolValue == true) {
            Menu {
                ForEach(pending, id: \.self) { id in
                    Button(context.name(nil, entityID: id)) {
                        context.perform(CardAction(kind: .moreInfo(entity: nil)), entity: id)
                    }
                }
            } label: {
                layout {
                    Image(systemName: pending.isEmpty ? "checkmark.seal" : "arrow.down.circle.fill")
                        .font(.title3)
                        .foregroundStyle(color)
                        .frame(width: 40, height: 40)
                        .background(color.opacity(0.15), in: Circle())
                    VStack(alignment: vertical ? .center : .leading, spacing: 1) {
                        Text("Updates").font(.subheadline.weight(.semibold))
                        Text(pending.isEmpty ? "Alles aktuell" : "\(pending.count) verfügbar").font(.caption).foregroundStyle(.secondary)
                    }
                    if !vertical { Spacer(minLength: 0) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .foregroundStyle(.primary)
            }
            .disabled(pending.isEmpty)
            .cardSurface(padding: 10)
        }
    }
}

// MARK: - Shortcut

/// `type: shortcut` – a labelled button that runs its tap action.
struct ShortcutCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let color = card["color"]?.stringValue.flatMap { context.namedColor($0) } ?? .accentColor
        let vertical = card["vertical"]?.boolValue ?? false
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))

        Button {
            context.perform(CardAction.parse(card["tap_action"]), entity: nil)
        } label: {
            layout {
                Image(systemName: EntityIcon.symbol(icon: card["icon"]?.stringValue ?? "mdi:gesture-tap-button", state: nil, entityID: nil))
                    .font(.title3)
                    .foregroundStyle(color)
                    .frame(width: 40, height: 40)
                    .background(color.opacity(0.15), in: Circle())
                VStack(alignment: vertical ? .center : .leading, spacing: 1) {
                    Text(card["label"]?.stringValue ?? card["name"]?.stringValue ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
                    if let description = card["description"]?.stringValue {
                        Text(description).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                if !vertical { Spacer(minLength: 0) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(PressableButtonStyle())
        .cardSurface(padding: 10)
        .contextMenu {
            let hold = CardAction.parse(card["hold_action"])
            if !hold.isNone {
                Button("Halten-Aktion") { context.perform(hold, entity: nil) }
            }
        }
    }
}

private struct OptionalPulse: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.modifier(PulseEffect()) } else { content }
    }
}
