import HACore
import HARendering
import SwiftUI

/// Unobtrusive status bar shown only while the WebSocket is not connected.
struct ConnectionBanner: View {
    let client: HomeAssistantClient

    var body: some View {
        Group {
            if let message {
                HStack(spacing: 8) {
                    if client.connectionState.isTransient { ProgressView().controlSize(.small) }
                    Text(message).font(.footnote.weight(.medium))
                    Spacer()
                    if case .waitingToReconnect = client.connectionState {
                        Button("Jetzt verbinden") { client.resume() }
                            .font(.footnote.weight(.semibold))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .glassSurface()
                .padding(.horizontal)
                .padding(.top, 4)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut, value: message)
    }

    private var message: String? {
        switch client.connectionState {
        case .connected: nil
        case .idle, .connecting: String(localized: "Verbinde mit Home Assistant …")
        case .authenticating: "Anmeldung …"
        case .waitingToReconnect(let attempt, let delay, _):
            attempt <= 1 ? String(localized: "Verbindung unterbrochen – verbinde erneut …") : String(localized: "Keine Verbindung – nächster Versuch in \(Int(delay.rounded())) s")
        case .authenticationFailed: String(localized: "Anmeldung abgelaufen")
        }
    }
}

private extension HAWebSocketConnection.State {
    var isTransient: Bool {
        switch self {
        case .idle, .connecting, .authenticating: true
        case .waitingToReconnect(let attempt, _, _): attempt <= 1
        default: false
        }
    }
}

extension View {
    /// Shows the connection banner below the navigation bar of this column.
    func connectionBanner(_ client: HomeAssistantClient) -> some View {
        safeAreaInset(edge: .top, spacing: 0) { ConnectionBanner(client: client) }
    }
}
