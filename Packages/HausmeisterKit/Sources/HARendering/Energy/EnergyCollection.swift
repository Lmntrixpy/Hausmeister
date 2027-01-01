import HACore
import HADashboard
import Observation
import SwiftUI

/// The shared period and data of the energy cards that use one `collection_key`
/// (default: one per dashboard), like the frontend's energy collection. The date
/// selection card changes the period; all other energy cards read the data.
@MainActor
@Observable
final class EnergyCollection {
    enum Range: String, CaseIterable, Identifiable {
        case day, week, month, year
        var id: String { rawValue }
        var title: String {
            switch self {
            case .day: String(localized: "Tag")
            case .week: String(localized: "Woche")
            case .month: String(localized: "Monat")
            case .year: String(localized: "Jahr")
            }
        }
        var component: Calendar.Component {
            switch self {
            case .day: .day
            case .week: .weekOfYear
            case .month: .month
            case .year: .year
            }
        }
    }

    private(set) var range: Range = .day
    private(set) var start: Date
    private(set) var end: Date
    /// Whole days chosen in the date picker instead of a calendar period.
    private(set) var isCustom = false
    var compare: EnergyCompareMode = .none {
        didSet { if compare != oldValue { scheduleReload() } }
    }
    /// "Quellen zusammenfassen": several sources of one type as one. Only changes the display;
    /// nil until the user decided. Stored per collection, like the frontend does.
    var combineSources: Bool? {
        didSet { if let combineSources { UserDefaults.standard.set(combineSources, forKey: storageKey) } }
    }
    /// Set once a switch for it is on the dashboard: until the user decides, every card then
    /// shows what the switch says, off.
    var offersCombining = false
    private(set) var data: EnergyData?
    private(set) var prefs: EnergyPreferences?
    private(set) var error: String?
    private(set) var isLoading = false
    /// No energy configuration on the server.
    private(set) var notConfigured = false

    @ObservationIgnored private weak var client: HomeAssistantClient?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var users = 0
    @ObservationIgnored private var loadedEpoch = -1
    @ObservationIgnored let calendar: Calendar
    @ObservationIgnored private let storageKey: String

    init(client: HomeAssistantClient, key: String = "", now: Date = Date()) {
        self.client = client
        storageKey = "energy-combine-sources-\(client.server.id)-\(key)"
        combineSources = UserDefaults.standard.object(forKey: storageKey) as? Bool
        var calendar = Calendar.current
        if let zone = client.config?.timeZone.flatMap(TimeZone.init(identifier:)) { calendar.timeZone = zone }
        self.calendar = calendar
        let today = Self.interval(.day, containing: now, calendar: calendar)
        // In the first hour of the day there is no hourly statistic yet: show yesterday.
        let initial = now < today.start.addingTimeInterval(3600)
            ? Self.interval(.day, containing: today.start.addingTimeInterval(-1), calendar: calendar)
            : today
        start = initial.start
        end = initial.end
    }

    nonisolated static func interval(_ range: Range, containing date: Date, calendar: Calendar) -> (start: Date, end: Date) {
        let interval = calendar.dateInterval(of: range.component, for: date) ?? DateInterval(start: date, duration: 86400)
        return (interval.start, interval.end.addingTimeInterval(-0.001))
    }

    /// Whether a card merges its sources: its own `combine_sources` wins over the menu.
    /// Without either, the Sankey cards combine and the graphs don't (`default`).
    func combines(_ card: CardConfig, default fallback: Bool = false) -> Bool {
        card["combine_sources"]?.boolValue ?? combineSources ?? (offersCombining ? false : fallback)
    }

    var isCurrentPeriod: Bool { end >= Date() }

    var title: String {
        if isCustom {
            if calendar.isDate(start, inSameDayAs: end) { return start.formatted(.dateTime.weekday(.wide).day().month(.wide)) }
            return "\(start.formatted(.dateTime.day().month(.abbreviated))) – \(end.formatted(.dateTime.day().month(.abbreviated).year()))"
        }
        switch range {
        case .day:
            if calendar.isDateInToday(start) { return String(localized: "Heute") }
            if calendar.isDateInYesterday(start) { return String(localized: "Gestern") }
            return start.formatted(.dateTime.weekday(.wide).day().month(.wide))
        case .week:
            return "\(start.formatted(.dateTime.day().month(.abbreviated))) – \(end.formatted(.dateTime.day().month(.abbreviated).year()))"
        case .month:
            return start.formatted(.dateTime.month(.wide).year())
        case .year:
            return start.formatted(.dateTime.year())
        }
    }

    func select(_ range: Range) {
        isCustom = false
        self.range = range
        let reference = isCurrentPeriod ? Date() : start
        (start, end) = Self.interval(range, containing: reference, calendar: calendar)
        scheduleReload()
    }

    func shift(by steps: Int) {
        if isCustom {
            let days = (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1
            guard let newStart = calendar.date(byAdding: .day, value: days * steps, to: start),
                  let newEnd = calendar.date(byAdding: .day, value: days * steps, to: end) else { return }
            (start, end) = (newStart, newEnd)
            scheduleReload()
            return
        }
        guard let moved = calendar.date(byAdding: range.component, value: steps, to: start) else { return }
        (start, end) = Self.interval(range, containing: moved, calendar: calendar)
        scheduleReload()
    }

    /// Whole days from the date picker: from the start of the first to the end of the last day.
    func select(from first: Date, through last: Date) {
        let lastDay = calendar.startOfDay(for: max(first, last))
        start = calendar.startOfDay(for: min(first, last))
        end = (calendar.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay).addingTimeInterval(-0.001)
        isCustom = true
        scheduleReload()
    }

    func showNow() {
        isCustom = false
        (start, end) = Self.interval(range, containing: Date(), calendar: calendar)
        scheduleReload()
    }

    // MARK: Lifecycle

    /// Cards call this while visible; the first one starts loading.
    func attach() {
        users += 1
        if data == nil || loadedEpoch != (client?.connectionEpoch ?? 0) { scheduleReload() }
        scheduleHourlyRefresh()
    }

    func detach() {
        users = max(0, users - 1)
        if users == 0 { refreshTask?.cancel() }
    }

    func reloadIfNeeded() {
        if loadedEpoch != (client?.connectionEpoch ?? 0) { scheduleReload() }
    }

    private func scheduleReload() {
        loadTask?.cancel()
        loadTask = Task { [weak self] in await self?.load() }
    }

    private func load() async {
        guard let client else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            if prefs == nil {
                do {
                    prefs = try await client.energyPreferences()
                } catch HAError.server(code: "not_found", message: _) {
                    notConfigured = true
                    prefs = .empty
                }
            }
            guard let prefs, !notConfigured else { return }
            let (start, end, compare) = (self.start, self.end, self.compare)
            let result = try await client.energyData(prefs: prefs, start: start, end: end, compare: compare, calendar: calendar)
            guard !Task.isCancelled, start == self.start, compare == self.compare else { return }
            data = result
            error = nil
            loadedEpoch = client.connectionEpoch
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    /// New statistics are compiled shortly after each full hour: refresh at :20.
    private func scheduleHourlyRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                let now = Date()
                var components = Calendar.current.dateComponents([.year, .month, .day, .hour], from: now)
                components.minute = 20
                var next = Calendar.current.date(from: components) ?? now.addingTimeInterval(3600)
                if next <= now { next = next.addingTimeInterval(3600) }
                try? await Task.sleep(for: .seconds(next.timeIntervalSince(now)))
                guard let self, !Task.isCancelled else { return }
                if self.isCurrentPeriod { self.scheduleReload() }
            }
        }
    }
}

extension DashboardContext {
    /// The collection of a card (`collection_key`, default one per dashboard).
    func energyCollection(for card: CardConfig) -> EnergyCollection {
        energyCollection(key: card["collection_key"]?.stringValue ?? "energy_\(dashboardPath)")
    }

    /// A named collection; `today` fixes it to the current day (home summary).
    func energyCollection(key: String, today: Bool = false) -> EnergyCollection {
        if let existing = energyCollections[key] { return existing }
        let collection = EnergyCollection(client: client, key: key)
        if today { collection.showNow() }
        energyCollections[key] = collection
        return collection
    }
}

/// Attaches a card to its collection while it is on screen.
struct EnergyCollectionAttachment: ViewModifier {
    let collection: EnergyCollection
    @Environment(DashboardContext.self) private var context

    func body(content: Content) -> some View {
        content
            .onAppear { collection.attach() }
            .onDisappear { collection.detach() }
            .onChange(of: context.client.connectionEpoch) { collection.reloadIfNeeded() }
    }
}

extension View {
    func energyCollection(_ collection: EnergyCollection) -> some View {
        modifier(EnergyCollectionAttachment(collection: collection))
    }
}

/// HA's energy colours (`--energy-*-color`), overridable by the theme.
@MainActor
enum EnergyColors {
    static func color(_ variable: String, _ fallback: String, context: DashboardContext) -> Color {
        context.palette.color(variable) ?? Color(css: CSSColor(fallback) ?? CSSColor(red: 0, green: 0, blue: 0))
    }
    static func gridImport(_ c: DashboardContext) -> Color { color("energy-grid-consumption-color", "#488fc2", context: c) }
    static func gridExport(_ c: DashboardContext) -> Color { color("energy-grid-return-color", "#8353d1", context: c) }
    static func solar(_ c: DashboardContext) -> Color { color("energy-solar-color", "#ff9800", context: c) }
    static func batteryIn(_ c: DashboardContext) -> Color { color("energy-battery-in-color", "#f06292", context: c) }
    static func batteryOut(_ c: DashboardContext) -> Color { color("energy-battery-out-color", "#4db6ac", context: c) }
    static func gas(_ c: DashboardContext) -> Color { color("energy-gas-color", "#8e021b", context: c) }
    static func water(_ c: DashboardContext) -> Color { color("energy-water-color", "#00bcd4", context: c) }
    static func nonFossil(_ c: DashboardContext) -> Color { color("energy-non-fossil-color", "#0f9d58", context: c) }

    /// Colour of the n-th source of a type: the same one, lighter each time.
    static func shade(_ base: Color, _ index: Int) -> Color {
        index == 0 ? base : base.opacity(max(0.3, 1 - Double(index) * 0.25))
    }
}

/// Names for one of several sources of a type.
@MainActor
enum EnergySourceName {
    enum Direction { case imported, exported, charged, discharged }

    static func label(_ source: EnergyPreferences.Source, _ direction: Direction?, index: Int, context: DashboardContext) -> String {
        func name(_ id: String?) -> String? { id.flatMap { context.entities.state($0)?.friendlyName } }
        switch direction {
        case .charged:
            return String(localized: "\(source.name ?? battery(index)) – Laden")
        case .discharged:
            return String(localized: "\(source.name ?? battery(index)) – Entladen")
        case .imported:
            // Only a connection that goes both ways needs the direction.
            guard let own = source.name else { return name(source.statEnergyFrom) ?? "\(String(localized: "Netz")) \(index + 1)" }
            return source.statEnergyTo == nil ? own : String(localized: "\(own) – Bezug")
        case .exported:
            guard let own = source.name else { return name(source.statEnergyTo) ?? "\(String(localized: "Einspeisung")) \(index + 1)" }
            return source.statEnergyFrom == nil ? own : String(localized: "\(own) – Einspeisung")
        case nil:
            return source.name ?? name(source.statEnergyFrom) ?? "\(String(localized: "Solar")) \(index + 1)"
        }
    }

    private static func battery(_ index: Int) -> String { "\(String(localized: "Batterie")) \(index + 1)" }
}
