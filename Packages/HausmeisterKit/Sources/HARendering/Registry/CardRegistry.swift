import HADashboard
import SwiftUI

/// Maps Lovelace card types to native SwiftUI views (`type: tile` → `TileCardView`).
///
/// Unknown built-in types render `UnsupportedCardView`. `custom:` types without a native
/// version are routed by `DashboardContext.cardView(for:)` to `CustomCardView`, which runs the
/// official frontend in a web view.
/// The registry is a value type so tests or hosts can extend it.
public struct CardRegistry {
    public typealias Builder = @MainActor (CardConfig) -> AnyView

    private var builders: [String: Builder] = [:]

    public init() {}

    public mutating func register(_ type: String, builder: @escaping Builder) {
        builders[type] = builder
    }

    public func isSupported(_ type: String) -> Bool {
        builders[type] != nil
    }

    public var supportedTypes: [String] { builders.keys.sorted() }

    @MainActor
    public func view(for card: CardConfig) -> AnyView {
        if let builder = builders[card.type] { return builder(card) }
        return AnyView(UnsupportedCardView(card: card))
    }

    /// All natively implemented cards.
    @MainActor
    public static var standard: CardRegistry {
        var registry = CardRegistry()
        registry.register("tile") { AnyView(TileCardView(card: $0)) }
        registry.register("heading") { AnyView(HeadingCardView(card: $0)) }
        registry.register("entities") { AnyView(EntitiesCardView(card: $0)) }
        registry.register("button") { AnyView(ButtonCardView(card: $0)) }
        registry.register("entity-button") { AnyView(ButtonCardView(card: $0)) }
        registry.register("empty-state") { AnyView(EmptyStateCardView(card: $0)) }
        registry.register("starting") { _ in AnyView(StartingCardView()) }
        registry.register("recovery-mode") { _ in AnyView(RecoveryModeCardView()) }
        registry.register("error") { AnyView(ErrorCardView(card: $0)) }
        registry.register("markdown") { AnyView(MarkdownCardView(card: $0)) }
        registry.register("vertical-stack") { AnyView(StackCardView(card: $0, axis: .vertical)) }
        registry.register("horizontal-stack") { AnyView(StackCardView(card: $0, axis: .horizontal)) }
        registry.register("grid") { AnyView(GridCardView(card: $0)) }
        registry.register("gauge") { AnyView(GaugeCardView(card: $0)) }
        registry.register("thermostat") { AnyView(ThermostatCardView(card: $0)) }
        registry.register("sensor") { AnyView(SensorCardView(card: $0)) }
        registry.register("entity") { AnyView(SensorCardView(card: $0, showsGraph: false)) }
        registry.register("weather-forecast") { AnyView(WeatherForecastCardView(card: $0)) }
        registry.register("clock") { AnyView(ClockCardView(card: $0)) }
        registry.register("calendar") { AnyView(CalendarCardView(card: $0)) }
        registry.register("picture") { AnyView(PictureCardView(card: $0)) }
        registry.register("picture-entity") { AnyView(PictureEntityCardView(card: $0)) }
        registry.register("iframe") { AnyView(IframeCardView(card: $0)) }
        registry.register("glance") { AnyView(GlanceCardView(card: $0)) }
        registry.register("light") { AnyView(LightCardView(card: $0)) }
        registry.register("humidifier") { AnyView(HumidifierCardView(card: $0)) }
        registry.register("history-graph") { AnyView(HistoryGraphCardView(card: $0)) }
        registry.register("statistics-graph") { AnyView(StatisticsGraphCardView(card: $0)) }
        registry.register("statistic") { AnyView(StatisticCardView(card: $0)) }
        registry.register("media-control") { AnyView(MediaControlCardView(card: $0)) }
        registry.register("alarm-panel") { AnyView(AlarmPanelCardView(card: $0)) }
        registry.register("area") { AnyView(AreaCardView(card: $0)) }
        registry.register("picture-glance") { AnyView(PictureGlanceCardView(card: $0)) }
        registry.register("picture-elements") { AnyView(PictureElementsCardView(card: $0)) }
        registry.register("map") { AnyView(MapCardView(card: $0)) }
        registry.register("logbook") { AnyView(LogbookCardView(card: $0)) }
        registry.register("todo-list") { AnyView(TodoListCardView(card: $0)) }
        registry.register("shopping-list") { AnyView(TodoListCardView(card: $0)) }
        registry.register("plant-status") { AnyView(PlantStatusCardView(card: $0)) }
        registry.register("date") { AnyView(DateCardView(card: $0)) }
        registry.register("toggle-group") { AnyView(ToggleGroupCardView(card: $0)) }
        registry.register("distribution") { AnyView(DistributionCardView(card: $0)) }
        registry.register("alert") { AnyView(AlertCardView(card: $0)) }
        registry.register("updates") { AnyView(UpdatesCardView(card: $0)) }
        registry.register("shortcut") { AnyView(ShortcutCardView(card: $0)) }
        registry.register("conditional") { AnyView(ConditionalCardView(card: $0)) }
        registry.register("entity-filter") { AnyView(EntityFilterCardView(card: $0)) }
        registry.register("timer-list") { AnyView(TimerListCardView(card: $0)) }
        registry.register("home-summary") { AnyView(HomeSummaryCardView(card: $0)) }
        registry.register("repairs") { AnyView(AdminSummaryCardView(card: $0, kind: .repairs)) }
        registry.register("discovered-devices") { AnyView(AdminSummaryCardView(card: $0, kind: .discovered)) }
        registry.registerEnergyCards()
        registry.registerCustomCards()
        return registry
    }
}

extension CardRegistry {
    /// Native versions of popular custom cards (Mushroom, Bubble Card). They replace the
    /// web runtime for these types; other `custom:` cards keep the fallback.
    @MainActor
    /// The energy cards of the frontend (release 2025.12 format).
    mutating func registerEnergyCards() {
        register("energy-date-selection") { AnyView(EnergyDateSelectionCardView(card: $0)) }
        register("energy-compare") { AnyView(EnergyCompareCardView(card: $0)) }
        register("energy-usage-graph") { AnyView(EnergyUsageGraphCardView(card: $0)) }
        register("energy-solar-graph") { AnyView(EnergySolarGraphCardView(card: $0)) }
        register("energy-gas-graph") { AnyView(EnergyMeterGraphCardView(card: $0, type: .gas)) }
        register("energy-water-graph") { AnyView(EnergyMeterGraphCardView(card: $0, type: .water)) }
        register("energy-devices-graph") { AnyView(EnergyDevicesGraphCardView(card: $0)) }
        register("energy-devices-detail-graph") { AnyView(EnergyDevicesDetailGraphCardView(card: $0)) }
        register("energy-distribution") { AnyView(EnergyDistributionCardView(card: $0)) }
        register("energy-sources-table") { AnyView(EnergySourcesTableCardView(card: $0)) }
        register("energy-grid-balance") { AnyView(EnergyGridBalanceCardView(card: $0)) }
        register("energy-self-sufficiency-gauge") { AnyView(EnergyGaugeCardView(card: $0, kind: .selfSufficiency)) }
        register("energy-grid-neutrality-gauge") { AnyView(EnergyGaugeCardView(card: $0, kind: .gridNeutrality)) }
        register("energy-solar-consumed-gauge") { AnyView(EnergyGaugeCardView(card: $0, kind: .solarConsumed)) }
        register("energy-carbon-consumed-gauge") { AnyView(EnergyGaugeCardView(card: $0, kind: .carbonConsumed)) }
        register("energy-sankey") { AnyView(EnergySankeyCardView(card: $0)) }
        register("power-sankey") { AnyView(PowerSankeyCardView(card: $0)) }
        register("power-sources-graph") { AnyView(PowerSourcesGraphCardView(card: $0)) }
        register("gas-sankey") { AnyView(MeterSankeyCardView(card: $0, type: .gas, live: false)) }
        register("water-sankey") { AnyView(MeterSankeyCardView(card: $0, type: .water, live: false)) }
        register("gas-flow-sankey") { AnyView(MeterSankeyCardView(card: $0, type: .gas, live: true)) }
        register("water-flow-sankey") { AnyView(MeterSankeyCardView(card: $0, type: .water, live: true)) }
    }

    mutating func registerCustomCards() {
        let mushroom: [(String, Builder)] = [
            ("entity", { AnyView(MushroomEntityCard(card: $0)) }),
            ("light", { AnyView(MushroomLightCard(card: $0)) }),
            ("fan", { AnyView(MushroomFanCard(card: $0)) }),
            ("cover", { AnyView(MushroomCoverCard(card: $0)) }),
            ("climate", { AnyView(MushroomClimateCard(card: $0)) }),
            ("media-player", { AnyView(MushroomMediaPlayerCard(card: $0)) }),
            ("select", { AnyView(MushroomSelectCard(card: $0)) }),
            ("number", { AnyView(MushroomNumberCard(card: $0)) }),
            ("lock", { AnyView(MushroomLockCard(card: $0)) }),
            ("humidifier", { AnyView(MushroomHumidifierCard(card: $0)) }),
            ("update", { AnyView(MushroomUpdateCard(card: $0)) }),
            ("vacuum", { AnyView(MushroomVacuumCard(card: $0)) }),
            ("alarm-control-panel", { AnyView(MushroomAlarmCard(card: $0)) }),
            ("person", { AnyView(MushroomPersonCard(card: $0)) }),
            ("template", { AnyView(MushroomTemplateCard(card: $0)) }),
            ("title", { AnyView(MushroomTitleCard(card: $0)) }),
            ("chips", { AnyView(MushroomChipsCard(card: $0)) }),
        ]
        for (name, builder) in mushroom {
            register("custom:mushroom-\(name)-card", builder: builder)
        }
        register("custom:bubble-card") { AnyView(BubbleCardView(card: $0)) }
        register("custom:firemote-card") { AnyView(FiremoteCardView(card: $0)) }
        register("custom:ha-bambulab-print_status-card") { AnyView(BambuPrintStatusCardView(card: $0)) }
    }
}

/// Renders one card through the registry, applying `visibility` and `disabled`.
struct CardView: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.dashboardLayout) private var layout
    let card: CardConfig

    var body: some View {
        if isVisible {
            context.cardView(for: card)
        }
    }

    private var isVisible: Bool {
        CardVisibility.isVisible(card, context: context, layout: layout)
    }
}

enum CardVisibility {
    @MainActor
    static func isVisible(_ card: CardConfig, context: DashboardContext, layout: DashboardLayoutInfo) -> Bool {
        guard !card.isDisabled, !BubblePopups.isPopup(card) else { return false }
        let conditionContext = context.conditionContext(width: layout.width, viewColumns: layout.viewColumns, hostEntity: card.entity)
        if !card.visibility.isEmpty, !VisibilityCondition.allMet(VisibilityCondition.parse(card.visibility), in: conditionContext) {
            return false
        }
        switch card.type {
        case "conditional":
            // `hui-conditional-card`: hidden (and out of the grid) unless every condition holds.
            let conditions = VisibilityCondition.parse(card["conditions"]?.arrayValue ?? [])
            return card.children.first != nil && VisibilityCondition.allMet(conditions, in: conditionContext)
        case "entity-filter":
            return !EntityFilter.isHidden(card, context: context)
        case "energy-compare":
            return context.energyCollection(for: card).compare != .none
        case "repairs":
            return context.isAdminCardVisible(card, kind: .repairs)
        case "discovered-devices":
            return context.isAdminCardVisible(card, kind: .discovered)
        default:
            return true
        }
    }

    @MainActor
    static func visibleCards(_ cards: [CardConfig], context: DashboardContext, layout: DashboardLayoutInfo) -> [CardConfig] {
        cards.filter { isVisible($0, context: context, layout: layout) }
    }
}

/// Width and view column count, needed by `screen` and `view_columns` conditions.
public struct DashboardLayoutInfo: Equatable, Sendable {
    public var width: Double
    public var viewColumns: Int?

    public init(width: Double, viewColumns: Int?) {
        self.width = width
        self.viewColumns = viewColumns
    }
}

private struct DashboardLayoutKey: EnvironmentKey {
    static let defaultValue = DashboardLayoutInfo(width: 390, viewColumns: nil)
}

extension EnvironmentValues {
    var dashboardLayout: DashboardLayoutInfo {
        get { self[DashboardLayoutKey.self] }
        set { self[DashboardLayoutKey.self] = newValue }
    }
}
