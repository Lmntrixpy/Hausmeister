import HACore
import HADashboard
import SwiftUI

/// Shared building blocks of the tile card features (`ha-control-*` in the frontend):
/// a row of buttons, a mode selector (buttons or menu), a slider and a − value + stepper.
enum FeatureMetrics {
    static let height: CGFloat = 42
    static let cornerRadius: CGFloat = 12
}

/// One button of a feature button group.
struct FeatureButton: Identifiable {
    let id: String
    let symbol: String?
    let label: String
    var isActive = false
    var isEnabled = true
    let action: () -> Void
}

/// `ha-control-button-group`: equal-width buttons, icon or text.
struct FeatureButtonGroup: View {
    let buttons: [FeatureButton]
    var tint: Color = .accentColor
    var stretch = true

    var body: some View {
        HStack(spacing: 8) {
            ForEach(buttons) { button in
                Button(action: button.action) {
                    Group {
                        if let symbol = button.symbol {
                            Image(systemName: symbol).font(.body.weight(.semibold))
                        } else {
                            Text(button.label).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                    .frame(maxWidth: stretch ? .infinity : FeatureMetrics.height, minHeight: FeatureMetrics.height)
                    .padding(.horizontal, button.symbol == nil ? 8 : 0)
                    .foregroundStyle(button.isActive ? Color.white : tint)
                    .background(button.isActive ? tint : tint.opacity(0.15),
                                in: RoundedRectangle(cornerRadius: FeatureMetrics.cornerRadius, style: .continuous))
                }
                .buttonStyle(PressableButtonStyle())
                .disabled(!button.isEnabled)
                .opacity(button.isEnabled ? 1 : 0.4)
                .accessibilityLabel(button.label)
                .accessibilityAddTraits(button.isActive ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: buttons.map(\.isActive))
    }
}

/// Mode selector of the `*-modes` features: `icons` style as buttons, `dropdown` as menu.
struct FeatureModeSelector: View {
    let title: String
    let options: [String]
    let current: String?
    let label: (String) -> String
    var symbol: (String) -> String? = { _ in nil }
    var style: String?
    var tint: Color = .accentColor
    let select: (String) -> Void

    var body: some View {
        let useMenu = style == "dropdown" || (style == nil && options.count > 4)
        if useMenu {
            Menu {
                Picker(title, selection: Binding(get: { current ?? "" }, set: { select($0) })) {
                    ForEach(options, id: \.self) { option in
                        if let symbol = symbol(option) {
                            Label(label(option), systemImage: symbol).tag(option)
                        } else {
                            Text(label(option)).tag(option)
                        }
                    }
                }
            } label: {
                HStack {
                    if let current, let symbol = symbol(current) { Image(systemName: symbol) }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(.caption2).foregroundStyle(.secondary)
                        Text(current.map(label) ?? "—").font(.subheadline.weight(.semibold)).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: FeatureMetrics.height)
                .foregroundStyle(tint)
                .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: FeatureMetrics.cornerRadius, style: .continuous))
            }
            .accessibilityLabel(title)
        } else {
            FeatureButtonGroup(buttons: options.map { option in
                FeatureButton(id: option, symbol: symbol(option), label: label(option), isActive: option == current) { select(option) }
            }, tint: tint)
        }
    }
}

/// − value + stepper with debounced commit (`ha-big-number` + buttons in the frontend).
struct FeatureStepper: View {
    let value: Double?
    let range: ClosedRange<Double>
    let step: Double
    var unit: String = ""
    var label: String
    var tint: Color = .accentColor
    let commit: (Double) -> Void

    @State private var pending: Double?

    var body: some View {
        let shown = pending ?? value
        HStack(spacing: 0) {
            Button { adjust(-1) } label: { Image(systemName: "minus").frame(width: FeatureMetrics.height, height: FeatureMetrics.height) }
                .disabled(shown.map { $0 <= range.lowerBound } ?? true)
            Text(shown.map { format($0) } ?? "—")
                .font(.body.monospacedDigit().weight(.semibold))
                .frame(maxWidth: .infinity)
                .contentTransition(.numericText(value: shown ?? 0))
            Button { adjust(1) } label: { Image(systemName: "plus").frame(width: FeatureMetrics.height, height: FeatureMetrics.height) }
                .disabled(shown.map { $0 >= range.upperBound } ?? true)
        }
        .buttonStyle(PressableButtonStyle())
        .foregroundStyle(tint)
        .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: FeatureMetrics.cornerRadius, style: .continuous))
        .animation(.snappy, value: shown)
        .onChange(of: value) { pending = nil }
        .task(id: pending) {
            guard let pending else { return }
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            commit(pending)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(shown.map { format($0) } ?? "—")
        .accessibilityAdjustableAction { adjust($0 == .increment ? 1 : -1) }
    }

    private func adjust(_ direction: Double) {
        guard let current = pending ?? value else { return }
        let next = ((current + direction * step) / step).rounded() * step
        pending = min(range.upperBound, max(range.lowerBound, next))
    }

    private func format(_ number: Double) -> String {
        let decimals = step < 1 ? max(1, String(step).split(separator: ".").last?.count ?? 1) : 0
        let text = number.formatted(.number.precision(.fractionLength(decimals)))
        return unit.isEmpty ? text : unit == "%" ? "\(text) %" : "\(text) \(unit)"
    }
}

extension DashboardContext {
    /// Runs a service on one or more entities of a feature.
    func runFeature(_ domain: String, _ service: String, entityID: String, data: [String: JSONValue] = [:]) {
        run(HAServiceCall(domain: domain, service: service, entityID: entityID, data: data), entity: entityID)
    }

    /// Translated attribute value (modes), falling back to the raw value.
    func attributeLabel(_ attribute: String, value: String, domain: String) -> String {
        client.translations.attributeValue(attribute, value: value, domain: domain)
            ?? value.replacingOccurrences(of: "_", with: " ").capitalized
    }
}

extension DashboardContext {
    /// `options` of the extended entity registry entry (`config/entity_registry/get`, no admin
    /// needed), e.g. favourite positions, colours or timer presets. Cached per entity.
    func registryOptions(_ entityID: String) async -> JSONValue? {
        if let cached = RegistryOptionsCache.shared.values[entityID] { return cached }
        guard let entry = try? await client.send(["type": "config/entity_registry/get", "entity_id": .string(entityID)]) else { return nil }
        let options = entry["options"] ?? [:]
        RegistryOptionsCache.shared.values[entityID] = options
        return options
    }
}

@MainActor
final class RegistryOptionsCache {
    static let shared = RegistryOptionsCache()
    var values: [String: JSONValue] = [:]
}
