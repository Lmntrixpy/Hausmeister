import HACore
import HADashboard
import SwiftUI

// MARK: - Shared shell

/// Loading / not configured / error states of an energy card around its content.
struct EnergyCardShell<Content: View>: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    var padding: CGFloat = 14
    @ViewBuilder let content: (EnergyCollection, EnergyData) -> Content

    var body: some View {
        let collection = context.energyCollection(for: card)
        VStack(alignment: .leading, spacing: 10) {
            if let title = card["title"]?.stringValue {
                Text(title).font(.headline)
            }
            if let data = collection.data {
                content(collection, data)
                    .opacity(collection.isLoading ? 0.6 : 1)
                    .animation(.easeInOut(duration: 0.2), value: collection.isLoading)
            } else if collection.notConfigured {
                EnergyMessage(text: String(localized: "Energie ist in Home Assistant nicht eingerichtet."), symbol: "bolt.slash")
            } else if let error = collection.error {
                EnergyMessage(text: error, symbol: "exclamationmark.triangle")
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardSurface(padding: padding)
        .energyCollection(collection)
    }
}

struct EnergyMessage: View {
    let text: String
    let symbol: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 60)
    }
}

// MARK: - Date selection

/// `type: energy-date-selection` – the period of the dashboard's energy cards.
struct EnergyDateSelectionCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var choosingDate = false

    var body: some View {
        let collection = context.energyCollection(for: card)
        let allowCompare = !(card["disable_compare"]?.boolValue ?? false)
        let offersCombining = card["show_combine_sources"]?.boolValue == true
            && collection.prefs?.hasCombinableSources([.grid, .solar, .battery, .gas, .water]) == true
        HStack(spacing: 8) {
            Button { collection.shift(by: -1) } label: {
                Image(systemName: "chevron.left").frame(width: 32, height: 32)
            }
            .accessibilityLabel("Vorheriger Zeitraum")
            Menu {
                Picker("Zeitraum", selection: Binding(get: { collection.range }, set: { collection.select($0) })) {
                    ForEach(EnergyCollection.Range.allCases) { range in
                        Text(range.title).tag(range)
                    }
                }
                if allowCompare {
                    Toggle("Mit vorherigem Zeitraum vergleichen", isOn: Binding(
                        get: { collection.compare == .previous },
                        set: { collection.compare = $0 ? .previous : .none }
                    ))
                }
                if offersCombining {
                    Toggle("Quellen zusammenfassen", isOn: Binding(
                        get: { collection.combineSources ?? false },
                        set: { collection.combineSources = $0 }
                    ))
                }
            } label: {
                VStack(spacing: 0) {
                    Text(collection.title).font(.headline).lineLimit(1)
                    Text(collection.isCustom ? String(localized: "Eigener Zeitraum") : collection.range.title)
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            Button { collection.shift(by: 1) } label: {
                Image(systemName: "chevron.right").frame(width: 32, height: 32)
            }
            .disabled(collection.isCurrentPeriod)
            .accessibilityLabel("Nächster Zeitraum")
            Button { choosingDate = true } label: {
                Image(systemName: collection.isCustom ? "calendar.circle.fill" : "calendar").frame(width: 32, height: 32)
            }
            .accessibilityLabel("Datum wählen")
            if !collection.isCurrentPeriod {
                Button("Jetzt") { collection.showNow() }
                    .font(.subheadline.weight(.medium))
            }
        }
        .buttonStyle(.borderless)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .cardSurface(padding: 10)
        .energyCollection(collection)
        .onChange(of: offersCombining, initial: true) { _, offers in if offers { collection.offersCombining = true } }
        .sheet(isPresented: $choosingDate) {
            HistoryDatePickerSheet(window: HistoryWindow(start: collection.start, end: collection.end), showsTime: false) { window in
                // The picker ends a span at the following midnight; the energy period ends on the last day.
                collection.select(from: window.start, through: window.end.addingTimeInterval(-1))
            }
        }
    }
}

/// `type: energy-compare` – a note while comparing with an earlier period.
struct EnergyCompareCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let collection = context.energyCollection(for: card)
        if collection.compare != .none, let data = collection.data, let start = data.startCompare, let end = data.endCompare {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "arrow.left.arrow.right.circle.fill").font(.title3).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Vergleich").font(.subheadline.weight(.semibold))
                    Text("\(Self.range(data.start, data.end ?? Date())) wird mit \(Self.range(start, end)) verglichen.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button("Beenden") { collection.compare = .none }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
            }
            .cardSurface(padding: 12)
            .energyCollection(collection)
        }
    }

    static func range(_ start: Date, _ end: Date) -> String {
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated).year()
        return Calendar.current.isDate(start, inSameDayAs: end) ? start.formatted(style) : "\(start.formatted(style)) – \(end.formatted(style))"
    }
}

// MARK: - Gauges

/// The four energy gauges of the frontend, on the native dial.
struct EnergyGaugeCardView: View {
    enum Kind { case selfSufficiency, gridNeutrality, solarConsumed, carbonConsumed }

    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    let kind: Kind

    var body: some View {
        EnergyCardShell(card: card) { _, data in
            let sums = data.sums
            if let model = gauge(sums, data: data) {
                VStack(spacing: 6) {
                    GaugeDial(model: model.model, value: model.value, decimals: 0, unit: model.unit, valueText: model.text)
                        .frame(maxWidth: 260, minHeight: 90, maxHeight: .infinity)
                        .frame(maxWidth: .infinity)
                    Text(model.label).font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                }
                .accessibilityElement(children: .combine)
                .accessibilityHint(model.help)
            } else {
                EnergyMessage(text: unavailableText, symbol: "gauge.with.dots.needle.0percent")
            }
        }
    }

    private struct Gauge {
        let model: GaugeModel
        let value: Double
        let unit: String
        let text: String?
        let label: String
        let help: String
    }

    private func gauge(_ sums: EnergySums, data: EnergyData) -> Gauge? {
        switch kind {
        case .selfSufficiency:
            return EnergyGauges.selfSufficiency(sums).map {
                Gauge(model: Self.model(segments: [(0, "yellow"), (50, "normal"), (75.0001, "green")]), value: $0, unit: "%", text: nil,
                      label: String(localized: "Autarkiegrad"), help: String(localized: "Anteil des Verbrauchs, der nicht aus dem Netz kam."))
            }
        case .solarConsumed:
            return EnergyGauges.solarConsumed(sums, hasBattery: data.prefs.hasBattery).map {
                Gauge(model: Self.model(segments: [(0, "yellow"), (50, "normal"), (75.0001, "green")]), value: $0, unit: "%", text: nil,
                      label: String(localized: "Selbst verbrauchte Solarenergie"), help: String(localized: "Anteil der Solarenergie, der im Haus verbraucht statt eingespeist wurde."))
            }
        case .carbonConsumed:
            return EnergyGauges.lowCarbon(sums, fossil: data.fossil).map {
                Gauge(model: Self.model(segments: [(0, "red"), (10, "yellow"), (30, "normal"), (75.0001, "green")]), value: $0, unit: "%", text: nil,
                      label: String(localized: "CO₂-arme Energie"), help: String(localized: "Anteil CO₂-armer Energie am Verbrauch (laut CO2 Signal)."))
            }
        case .gridNeutrality:
            guard let value = EnergyGauges.gridNeutrality(sums) else { return nil }
            let consumed = sums.total(.fromGrid) ?? 0, returned = sums.total(.toGrid) ?? 0
            let model = Self.model(min: -1, max: 1, needle: true, segments: [
                (-1, Self.hex(EnergyColors.gridExport(context))), (0, Self.hex(EnergyColors.gridImport(context))),
            ])
            return Gauge(model: model, value: value, unit: "kWh",
                         text: abs(returned - consumed).formatted(.number.precision(.fractionLength(0...2))),
                         label: returned >= consumed ? String(localized: "Netto ins Netz eingespeist") : String(localized: "Netto aus dem Netz bezogen"),
                         help: String(localized: "Links: mehr eingespeist als bezogen. Rechts: mehr bezogen als eingespeist."))
        }
    }

    private var unavailableText: String {
        switch kind {
        case .selfSufficiency: String(localized: "Autarkiegrad nicht berechenbar")
        case .solarConsumed: String(localized: "Keine Solarproduktion im Zeitraum")
        case .carbonConsumed: String(localized: "CO₂-Anteil nicht verfügbar (CO2 Signal fehlt)")
        case .gridNeutrality: String(localized: "Netzbilanz nicht berechenbar")
        }
    }

    static func model(min: Double = 0, max: Double = 100, needle: Bool = false, segments: [(Double, String)]) -> GaugeModel {
        let json: JSONValue = [
            "type": "gauge", "min": .number(min), "max": .number(max), "needle": .bool(needle),
            "segments": .array(segments.map { ["from": .number($0.0), "color": .string($0.1)] }),
        ]
        return GaugeModel(DashboardParser().card(from: json, parent: StableID("energy-gauge"))!)
    }

    @MainActor
    static func hex(_ color: Color) -> String {
        let resolved = color.resolve(in: EnvironmentValues())
        return String(format: "#%02X%02X%02X", Int(resolved.red * 255), Int(resolved.green * 255), Int(resolved.blue * 255))
    }
}

// MARK: - Grid balance

/// `type: energy-grid-balance` – import minus export with a centred balance bar.
struct EnergyGridBalanceCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        EnergyCardShell(card: CardConfig.withoutTitle(card)) { _, data in
            let sums = data.sums
            let imported = sums.total(.fromGrid) ?? 0
            let exported = sums.total(.toGrid) ?? 0
            let net = imported - exported
            let maximum = max(imported, exported)
            let importColor = EnergyColors.gridImport(context)
            let exportColor = EnergyColors.gridExport(context)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "bolt.horizontal.circle.fill")
                        .font(.title2).foregroundStyle(importColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card["title"]?.stringValue ?? String(localized: "Netzbilanz")).font(.subheadline.weight(.semibold))
                        (Text(EnergyFormat.energy(imported)).foregroundStyle(importColor)
                         + Text(" − ").foregroundStyle(.secondary)
                         + Text(EnergyFormat.energy(exported)).foregroundStyle(exportColor)
                         + Text(" = ").foregroundStyle(.secondary)
                         + Text(EnergyFormat.energy(net)).bold().foregroundStyle(net >= 0 ? importColor : exportColor))
                            .font(.subheadline.monospacedDigit())
                    }
                }
                GeometryReader { proxy in
                    let half = proxy.size.width / 2
                    ZStack {
                        Capsule().fill(Color.secondary.opacity(0.12))
                        HStack(spacing: 0) {
                            HStack { Spacer(minLength: 0); exportColor.opacity(0.35).frame(width: maximum > 0 ? half * exported / maximum : 0) }
                            HStack { importColor.opacity(0.35).frame(width: maximum > 0 ? half * imported / maximum : 0); Spacer(minLength: 0) }
                        }
                        HStack(spacing: 0) {
                            HStack { Spacer(minLength: 0); (net < 0 ? exportColor : .clear).frame(width: maximum > 0 && net < 0 ? half * abs(net) / maximum : 0) }
                            HStack { (net > 0 ? importColor : .clear).frame(width: maximum > 0 && net > 0 ? half * net / maximum : 0); Spacer(minLength: 0) }
                        }
                        Rectangle().fill(.primary.opacity(0.5)).frame(width: 1.5)
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 12)
                HStack {
                    Text("Eingespeist").foregroundStyle(exportColor)
                    Spacer()
                    Text("Bezogen").foregroundStyle(importColor)
                }
                .font(.caption)
            }
        }
    }
}

extension CardConfig {
    /// The card without its `title` (for cards that place the title themselves).
    static func withoutTitle(_ card: CardConfig) -> CardConfig {
        guard var object = card.raw.objectValue, object["title"] != nil else { return card }
        object["title"] = nil
        return DashboardParser().card(from: .object(object), parent: card.id) ?? card
    }
}

// MARK: - Sources table

/// `type: energy-sources-table` – energy and cost per source with totals.
struct EnergySourcesTableCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    struct Row: Identifiable {
        /// Rows of one kind can be combined.
        enum Kind { case solar, batteryOut, batteryIn, gridImport, gridExport, gas, water }

        let id: String
        let kind: Kind
        let name: String
        let color: Color
        let energy: Double?
        let compareEnergy: Double?
        let unit: String
        let cost: Double?
    }

    var body: some View {
        EnergyCardShell(card: card) { collection, data in
            let all = Self.rows(data, context: context)
            let rows = collection.combines(card) || card["show_only_totals"]?.boolValue == true ? Self.combined(all) : all
            let currency = context.client.config?.currency ?? "EUR"
            let compare = data.statsCompare != nil
            VStack(spacing: 0) {
                HStack {
                    Text("Quelle").frame(maxWidth: .infinity, alignment: .leading)
                    if compare { Text("Vorher").frame(width: 80, alignment: .trailing) }
                    Text("Energie").frame(width: 90, alignment: .trailing)
                    if rows.contains(where: { $0.cost != nil }) { Text("Kosten").frame(width: 80, alignment: .trailing) }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 6)
                ForEach(rows) { row in
                    Divider()
                    HStack {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 3).fill(row.color).frame(width: 12, height: 12)
                            Text(row.name).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if compare { Text(row.compareEnergy.map { Self.amount($0, unit: row.unit) } ?? "—").foregroundStyle(.secondary).frame(width: 80, alignment: .trailing) }
                        Text(row.energy.map { Self.amount($0, unit: row.unit) } ?? "—").frame(width: 90, alignment: .trailing)
                        if rows.contains(where: { $0.cost != nil }) {
                            Text(row.cost.map { $0.formatted(.currency(code: currency)) } ?? "").frame(width: 80, alignment: .trailing)
                        }
                    }
                    .font(.subheadline.monospacedDigit())
                    .padding(.vertical, 7)
                }
                let totalCost = rows.compactMap(\.cost).reduce(0, +)
                if rows.contains(where: { $0.cost != nil }) {
                    Divider()
                    HStack {
                        Text("Gesamtkosten").bold()
                        Spacer()
                        Text(totalCost.formatted(.currency(code: currency))).bold().monospacedDigit()
                    }
                    .font(.subheadline)
                    .padding(.top, 7)
                }
            }
        }
    }

    static func amount(_ value: Double, unit: String) -> String {
        unit == "kWh" ? EnergyFormat.energy(value) : "\(value.formatted(.number.precision(.fractionLength(0...2)))) \(unit)"
    }

    /// One row with the sums for every kind that has several sources.
    nonisolated static func combined(_ rows: [Row]) -> [Row] {
        func sum(_ values: [Double?]) -> Double? {
            let known = values.compactMap { $0 }
            return known.isEmpty ? nil : known.reduce(0, +)
        }
        var seen: Set<Row.Kind> = []
        return rows.compactMap { row in
            let same = rows.filter { $0.kind == row.kind }
            guard same.count > 1 else { return row }
            guard seen.insert(row.kind).inserted else { return nil }
            return Row(id: row.id, kind: row.kind, name: row.kind.name, color: row.color, energy: sum(same.map(\.energy)),
                       compareEnergy: sum(same.map(\.compareEnergy)), unit: row.unit, cost: sum(same.map(\.cost)))
        }
    }

    @MainActor
    static func rows(_ data: EnergyData, context: DashboardContext) -> [Row] {
        var rows: [Row] = []
        let prefs = data.prefs
        func label(_ id: String?, _ fallback: String, name: String?) -> String {
            name ?? id.flatMap { context.entities.state($0)?.friendlyName } ?? fallback
        }
        func cost(_ energy: String?, _ statCost: String?, sign: Double) -> Double? {
            guard let energy, let stat = statCost ?? data.info.costSensors[energy] else { return nil }
            return data.total(stat).map { $0 * sign }
        }
        for (index, source) in prefs.sources(.solar).enumerated() {
            rows.append(Row(id: "solar\(index)", kind: .solar, name: label(source.statEnergyFrom, String(localized: "Solar"), name: source.name), color: EnergyColors.solar(context),
                            energy: data.total(source.statEnergyFrom), compareEnergy: data.total(source.statEnergyFrom, compare: true), unit: "kWh", cost: nil))
        }
        for (index, source) in prefs.sources(.battery).enumerated() {
            let stats = source.batteryEnergyStats
            let out = stats.discharge.compactMap { data.total($0) }.reduce(0, +)
            let into = stats.charge.compactMap { data.total($0) }.reduce(0, +)
            rows.append(Row(id: "battery-out\(index)", kind: .batteryOut, name: String(localized: "\(source.name ?? String(localized: "Batterie")) – Entladen"), color: EnergyColors.batteryOut(context), energy: out, compareEnergy: nil, unit: "kWh", cost: nil))
            rows.append(Row(id: "battery-in\(index)", kind: .batteryIn, name: String(localized: "\(source.name ?? String(localized: "Batterie")) – Laden"), color: EnergyColors.batteryIn(context), energy: into, compareEnergy: nil, unit: "kWh", cost: nil))
        }
        for (index, source) in prefs.sources(.grid).enumerated() {
            if let from = source.statEnergyFrom {
                rows.append(Row(id: "grid-from\(index)", kind: .gridImport, name: label(from, String(localized: "Netzbezug"), name: source.name.map { String(localized: "\($0) – Bezug") }), color: EnergyColors.gridImport(context),
                                energy: data.total(from), compareEnergy: data.total(from, compare: true), unit: "kWh", cost: cost(from, source.statCost, sign: 1)))
            }
            if let to = source.statEnergyTo {
                rows.append(Row(id: "grid-to\(index)", kind: .gridExport, name: label(to, String(localized: "Einspeisung"), name: source.name.map { String(localized: "\($0) – Einspeisung") }), color: EnergyColors.gridExport(context),
                                energy: data.total(to), compareEnergy: data.total(to, compare: true), unit: "kWh", cost: cost(to, source.statCompensation, sign: -1)))
            }
        }
        for (index, source) in prefs.sources(.gas).enumerated() {
            rows.append(Row(id: "gas\(index)", kind: .gas, name: label(source.statEnergyFrom, String(localized: "Gas"), name: source.name), color: EnergyColors.gas(context),
                            energy: data.total(source.statEnergyFrom), compareEnergy: data.total(source.statEnergyFrom, compare: true), unit: data.gasUnit, cost: cost(source.statEnergyFrom, source.statCost, sign: 1)))
        }
        for (index, source) in prefs.sources(.water).enumerated() {
            rows.append(Row(id: "water\(index)", kind: .water, name: label(source.statEnergyFrom, String(localized: "Wasser"), name: source.name), color: EnergyColors.water(context),
                            energy: data.total(source.statEnergyFrom), compareEnergy: data.total(source.statEnergyFrom, compare: true), unit: data.waterUnit, cost: cost(source.statEnergyFrom, source.statCost, sign: 1)))
        }
        return rows
    }
}

private extension EnergySourcesTableCardView.Row.Kind {
    var name: String {
        switch self {
        case .solar: String(localized: "Solar")
        case .batteryOut: String(localized: "\(String(localized: "Batterie")) – Entladen")
        case .batteryIn: String(localized: "\(String(localized: "Batterie")) – Laden")
        case .gridImport: String(localized: "Netzbezug")
        case .gridExport: String(localized: "Einspeisung")
        case .gas: String(localized: "Gas")
        case .water: String(localized: "Wasser")
        }
    }
}
