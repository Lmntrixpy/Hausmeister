import HACore
import HADashboard
import SwiftUI

/// Native counterpart of `custom:ha-bambulab-print_status-card` (style simple): print
/// progress, remaining time, layers and temperatures of a Bambu Lab printer. The printer's
/// entities are found through the entity registry by device id and translation key.
struct BambuPrintStatusCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let deviceID = card["printer"]?.stringValue ?? ""
        let registry = context.client.registry
        let printer = BambuPrinterEntities(deviceID: deviceID, registry: registry)
        let progress = value(printer.progress).flatMap(Double.init)
        let statusState = printer.status.flatMap { context.entities.state($0) }
        let deviceName = registry.devices[deviceID]?.name ?? String(localized: "Drucker")

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "printer.fill").font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(deviceName).font(.headline).lineLimit(1)
                    Text(statusState.map { context.client.displayState($0) } ?? (registry == .empty ? "Lade …" : String(localized: "Status unbekannt")))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let light = printer.chamberLight {
                    let on = context.displayedIsOn(light)
                    Button { context.toggle(light) } label: {
                        Image(systemName: on ? "lightbulb.fill" : "lightbulb")
                            .foregroundStyle(on ? context.namedColor("amber")! : .secondary)
                            .frame(width: 40, height: 40)
                            .background(.fill.tertiary, in: Circle())
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityLabel("Druckraumbeleuchtung")
                }
            }

            if let task = value(printer.taskName), !task.isEmpty, task != "unknown" {
                Text(task).font(.subheadline.weight(.medium)).lineLimit(2)
            }
            if let progress {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: min(max(progress, 0), 100), total: 100).tint(.accentColor)
                    HStack {
                        Text("\(Int(progress)) %").font(.caption.weight(.semibold).monospacedDigit())
                        Spacer()
                        if let current = value(printer.currentLayer), let total = value(printer.totalLayers) {
                            Text("Schicht \(current)/\(total)").font(.caption).foregroundStyle(.secondary)
                        }
                        if let remaining = remainingText(printer.remainingTime) {
                            Label(remaining, systemImage: "clock").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                metric(String(localized: "Düse"), "flame", current: printer.nozzleTemp, target: printer.targetNozzleTemp)
                metric(String(localized: "Bett"), "square.3.layers.3d.down.right", current: printer.bedTemp, target: printer.targetBedTemp)
            }
            let custom = [("custom_temperature", "thermometer.medium"), ("custom_humidity", "humidity")].compactMap { key, symbol in
                card[key]?.stringValue.map { ($0, symbol) }
            }
            if !custom.isEmpty || card["custom_power"] != nil {
                HStack(spacing: 8) {
                    ForEach(custom, id: \.0) { entity, symbol in
                        let state = context.entities.state(entity)
                        Label(state.map { context.client.displayState($0) } ?? "—", systemImage: symbol)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(.fill.tertiary, in: Capsule())
                    }
                    Spacer()
                    if let power = card["custom_power"]?.stringValue {
                        Toggle(isOn: Binding(get: { context.displayedIsOn(power) }, set: { _ in context.toggle(power) })) {
                            Label("Steckdose", systemImage: "powerplug.fill").font(.caption)
                        }
                        .fixedSize()
                    }
                }
            }
        }
        .cardSurface(padding: 14)
        .contentShape(Rectangle())
        .onTapGesture { if let status = printer.status { context.perform(CardAction(kind: .moreInfo(entity: nil)), entity: status) } }
    }

    private func value(_ entityID: String?) -> String? {
        guard let entityID, let state = context.entities.state(entityID), !state.isUnavailable, !state.isUnknown else { return nil }
        return state.state
    }

    /// `remaining_time` is reported in minutes.
    private func remainingText(_ entityID: String?) -> String? {
        guard let minutes = value(entityID).flatMap(Double.init), minutes > 0 else { return nil }
        return Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    private func metric(_ title: String, _ symbol: String, current: String?, target: String?) -> some View {
        let currentText = current.flatMap { context.entities.state($0) }.map { context.client.displayState($0) } ?? "—"
        let targetValue = value(target).flatMap(Double.init)
        return VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: symbol).font(.caption).foregroundStyle(.secondary)
            Text(currentText).font(.subheadline.weight(.semibold).monospacedDigit())
            if let targetValue, targetValue > 0 {
                Text("Ziel \(Int(targetValue)) °C").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
