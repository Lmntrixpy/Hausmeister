import HACore
import HADashboard
import SwiftUI

/// Native counterpart of `custom:firemote-card` for Android / Fire TV devices of the
/// `androidtv` integration. Keys are sent with `androidtv.adb_command` using the
/// integration's key names (UP, CENTER, BACK, …) – Firemote's "strong" compatibility mode,
/// which works without device-specific input paths. Power and play/pause use media_player.
struct FiremoteCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let available = state != nil && state?.isUnavailable == false
        let on = HAColor.isActive(state) || state?.state == "idle" || state?.state == "standby"

        VStack(spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(context.name(card["name"], entityID: entityID)).font(.headline).lineLimit(1)
                    Text(state.map { context.client.displayState($0) } ?? "—").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                RemoteKey(symbol: "power", tint: on ? .red : .secondary, label: "Ein/Aus") {
                    context.run(HAServiceCall(domain: "media_player", service: on ? "turn_off" : "turn_on", entityID: entityID), entity: entityID)
                }
            }
            DirectionPad { key in adb(key, entityID) }
                .frame(maxWidth: 260)
            HStack(spacing: 14) {
                RemoteKey(symbol: "arrow.uturn.backward", label: String(localized: "Zurück")) { adb("BACK", entityID) }
                RemoteKey(symbol: "house.fill", label: String(localized: "Home")) { adb("HOME", entityID) }
                RemoteKey(symbol: "line.3.horizontal", label: String(localized: "Menü")) { adb("MENU", entityID) }
            }
            HStack(spacing: 14) {
                RemoteKey(symbol: "backward.fill", label: String(localized: "Zurückspulen")) { adb("REWIND", entityID) }
                RemoteKey(symbol: "playpause.fill", label: String(localized: "Wiedergabe")) {
                    context.run(HAServiceCall(domain: "media_player", service: "media_play_pause", entityID: entityID), entity: entityID)
                }
                RemoteKey(symbol: "forward.fill", label: String(localized: "Vorspulen")) { adb("FAST_FORWARD", entityID) }
            }
            HStack(spacing: 14) {
                RemoteKey(symbol: "speaker.minus.fill", label: String(localized: "Leiser")) { adb("VOLUME_DOWN", entityID) }
                RemoteKey(symbol: "speaker.slash.fill", label: String(localized: "Stumm")) { adb("MUTE", entityID) }
                RemoteKey(symbol: "speaker.plus.fill", label: String(localized: "Lauter")) { adb("VOLUME_UP", entityID) }
            }
        }
        .disabled(!available)
        .opacity(available ? 1 : 0.5)
        .overlay {
            if !available {
                Label("Gerät nicht verfügbar", systemImage: "tv.slash")
                    .font(.footnote.weight(.semibold))
                    .padding(10)
                    .background(.regularMaterial, in: Capsule())
            }
        }
        .cardSurface(padding: 14)
    }

    private func adb(_ command: String, _ entityID: String) {
        context.run(HAServiceCall(domain: "androidtv", service: "adb_command", entityID: entityID, data: ["command": .string(command)]), entity: nil)
    }
}

/// Round remote button.
private struct RemoteKey: View {
    let symbol: String
    var tint: Color = .primary
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 52, height: 52)
                .background(.fill.tertiary, in: Circle())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(label)
    }
}

/// Up / down / left / right ring with a centre OK button.
private struct DirectionPad: View {
    let send: (String) -> Void

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                Circle().fill(.fill.tertiary)
                ForEach([("chevron.up", "UP", 0.0, -1.0), ("chevron.down", "DOWN", 0.0, 1.0), ("chevron.left", "LEFT", -1.0, 0.0), ("chevron.right", "RIGHT", 1.0, 0.0)], id: \.1) { symbol, key, x, y in
                    Button { send(key) } label: {
                        Image(systemName: symbol).font(.system(size: 22, weight: .bold))
                            .frame(width: side * 0.3, height: side * 0.3)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableButtonStyle())
                    .offset(x: x * side * 0.34, y: y * side * 0.34)
                    .accessibilityLabel(key)
                }
                Button { send("CENTER") } label: {
                    Text("OK").font(.headline)
                        .frame(width: side * 0.36, height: side * 0.36)
                        .background(Circle().fill(CardSurface.background))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("OK")
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .foregroundStyle(.primary)
    }
}
