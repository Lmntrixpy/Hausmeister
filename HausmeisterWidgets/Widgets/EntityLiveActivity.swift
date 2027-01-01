import ActivityKit
import AppIntents
import HACore
import SwiftUI
import WidgetKit

/// Lock Screen and Dynamic Island presentation of `EntityActivityAttributes`.
struct EntityLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: EntityActivityAttributes.self) { context in
            ActivityLockScreenView(attributes: context.attributes, state: present(context))
                .padding(16)
                .activityBackgroundTint(nil)
                .widgetURL(context.attributes.detailsURL)
        } dynamicIsland: { context in
            let attributes = context.attributes
            let state = present(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ActivityBadge(attributes: attributes, state: state, size: 44)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ActivityButtons(attributes: attributes, state: state)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        ActivityValueText(state: state)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(activityColor(attributes, state))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let progress = state.progress {
                        ProgressView(value: progress)
                            .tint(activityColor(attributes, state))
                    }
                }
            } compactLeading: {
                Image(systemName: state.symbol)
                    .foregroundStyle(activityColor(attributes, state))
            } compactTrailing: {
                ActivityValueText(state: state, compact: true)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(activityColor(attributes, state))
                    .frame(maxWidth: 64)
                    .lineLimit(1)
            } minimal: {
                Image(systemName: state.symbol)
                    .foregroundStyle(activityColor(attributes, state))
            }
            .widgetURL(attributes.detailsURL)
            .keylineTint(activityColor(attributes, state))
        }
    }
}

/// Words the raw state like the app does; the catalogue (names, translations) is read
/// from the App Group once per process and refreshed after a minute.
private func present(_ context: ActivityViewContext<EntityActivityAttributes>) -> EntityActivityPresentation {
    EntityActivityPresentation(entityID: context.attributes.entityID, content: context.state, catalog: ActivityCatalogCache.catalog(for: context.attributes.target))
}

private enum ActivityCatalogCache {
    nonisolated(unsafe) private static var cached: [HAScopedID: (catalog: HAWidgetCatalog, loaded: Date)] = [:]

    static func catalog(for target: HAScopedID) -> HAWidgetCatalog {
        if let cached = cached[target], cached.loaded.timeIntervalSinceNow > -60 { return cached.catalog }
        let catalog = IntentBackend.catalog(for: target)
        cached[target] = (catalog, .now)
        return catalog
    }
}

/// Colour of the activity: warm for lights that are on, the accent colour for other "on"
/// entities, secondary otherwise (as the widgets do).
nonisolated func activityColor(_ attributes: EntityActivityAttributes, _ state: EntityActivityPresentation) -> Color {
    guard state.isAvailable else { return .secondary }
    if state.countdownEnd != nil { return .orange }
    guard state.isOn else { return .secondary }
    switch attributes.domain {
    case "light": return .orange
    case "lock", "cover", "valve": return .blue
    case "fan", "climate": return .teal
    default: return .accentColor
    }
}

private struct ActivityLockScreenView: View {
    let attributes: EntityActivityAttributes
    let state: EntityActivityPresentation

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ActivityBadge(attributes: attributes, state: state, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    ActivityValueText(state: state)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(state.isAvailable ? .primary : .secondary)
                        .lineLimit(1)
                    if let changed = state.lastChanged, state.countdownEnd == nil {
                        Text("Seit \(changed, style: .time)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                ActivityButtons(attributes: attributes, state: state)
            }
            if let progress = state.progress {
                ProgressView(value: progress)
                    .tint(activityColor(attributes, state))
            }
        }
    }
}

/// The state, or a live countdown for running timers.
private struct ActivityValueText: View {
    let state: EntityActivityPresentation
    var compact = false

    var body: some View {
        if let end = state.countdownEnd, end > .now {
            Text(timerInterval: Date.now...end, countsDown: true)
                .monospacedDigit()
                .multilineTextAlignment(compact ? .trailing : .leading)
        } else {
            Text(state.stateText)
                .contentTransition(.numericText())
                .multilineTextAlignment(compact ? .trailing : .leading)
        }
    }
}

private struct ActivityBadge: View {
    let attributes: EntityActivityAttributes
    let state: EntityActivityPresentation
    let size: CGFloat

    var body: some View {
        let color = activityColor(attributes, state)
        let active = state.isOn || state.countdownEnd != nil
        Image(systemName: state.symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(active ? color : .secondary)
            .frame(width: size, height: size)
            .background(Circle().fill((active ? color : Color.secondary).opacity(0.2)))
            .opacity(state.isAvailable ? 1 : 0.55)
    }
}

/// Switch / run (where it clearly applies) and refresh. Both run in the app process, which
/// updates the activity with the server's new state.
private struct ActivityButtons: View {
    let attributes: EntityActivityAttributes
    let state: EntityActivityPresentation

    var body: some View {
        HStack(spacing: 8) {
            if attributes.action != .none, state.isAvailable {
                Button(intent: ActivityEntityActionIntent(entityID: attributes.target.text)) {
                    Image(systemName: attributes.action == .run ? "play.fill" : "power")
                        .font(.body.weight(.semibold))
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(activityColor(attributes, state).opacity(state.isOn ? 0.3 : 0.15)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(attributes.action == .run ? Text("Ausführen") : Text("Umschalten"))
            }
            Button(intent: RefreshEntityActivityIntent(entityID: attributes.target.text)) {
                Image(systemName: "arrow.clockwise")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.secondary.opacity(0.15)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Aktualisieren"))
        }
    }
}
