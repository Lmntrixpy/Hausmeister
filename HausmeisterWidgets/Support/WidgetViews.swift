import AppIntents
import HACore
import SwiftUI
import WidgetKit

/// Colour of an "on" entity: warm for lights, the accent colour otherwise.
nonisolated func activeColor(for item: WidgetItem) -> Color {
    guard item.isOn, item.isAvailable else { return .secondary }
    switch item.domain {
    case "light": return .orange
    case "lock", "cover", "valve": return .blue
    case "fan", "climate": return .teal
    default: return .accentColor
    }
}

/// Wraps content in the action that fits the entity: switch, run, or open its details.
struct EntityAction<Label: View>: View {
    let item: WidgetItem
    @ViewBuilder let label: Label

    var body: some View {
        switch item.kind {
        case .switchable where item.isAvailable:
            Button(intent: SwitchEntityIntent(entityID: item.id, action: .toggle)) { label }
                .buttonStyle(.plain)
        case .runnable where item.isAvailable:
            Button(intent: RunEntityIntent(entityID: item.id)) { label }
                .buttonStyle(.plain)
        default:
            Link(destination: item.detailsURL) { label }
        }
    }
}

/// Icon in a tinted circle, as the app's tile cards show it.
struct EntityBadge: View {
    let item: WidgetItem
    var size: CGFloat = 30

    var body: some View {
        let color = activeColor(for: item)
        Image(systemName: item.symbol)
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(item.isOn ? color : .secondary)
            .frame(width: size, height: size)
            .background(Circle().fill((item.isOn ? color : Color.secondary).opacity(0.18)))
            .widgetAccentable()
    }
}

/// Compact row: icon, name and state.
struct EntityRow: View {
    let item: WidgetItem

    var body: some View {
        EntityAction(item: item) {
            HStack(spacing: 8) {
                EntityBadge(item: item)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.name)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text(item.stateText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .opacity(item.isAvailable ? 1 : 0.55)
    }
}

/// Message when the widget cannot show entities (not configured, signed out, offline).
struct WidgetStatusView: View {
    let status: WidgetStatus

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
            Text(text)
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .widgetURL(HADeepLink.open.url)
    }

    private var symbol: String {
        switch status {
        case .notConfigured: "square.and.pencil"
        case .notSignedIn: "person.crop.circle.badge.exclamationmark"
        case .offline, .ok: "wifi.exclamationmark"
        }
    }

    private var text: LocalizedStringKey {
        switch status {
        case .notConfigured: "Halte das Widget gedrückt und wähle „Widget bearbeiten“."
        case .notSignedIn: "Melde dich in Hausmeister an."
        case .offline, .ok: "Home Assistant ist nicht erreichbar."
        }
    }
}

/// Small "offline" marker when values could not be loaded.
struct OfflineBadge: View {
    var body: some View {
        Label("Offline", systemImage: "wifi.slash")
            .labelStyle(.iconOnly)
            .font(.caption2)
            .foregroundStyle(.secondary)
    }
}

nonisolated struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    var relevance: TimelineEntryRelevance? = nil
}

/// Timeline refresh: every 15 minutes, plus after every action and whenever the app syncs.
nonisolated let widgetRefreshInterval: TimeInterval = 15 * 60

nonisolated func snapshotTimeline(_ snapshot: WidgetSnapshot) -> Timeline<SnapshotEntry> {
    Timeline(entries: [SnapshotEntry(date: .now, snapshot: snapshot)], policy: .after(.now.addingTimeInterval(widgetRefreshInterval)))
}
