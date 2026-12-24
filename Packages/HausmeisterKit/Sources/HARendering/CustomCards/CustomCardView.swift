import HACore
import HADashboard
import SwiftUI
import WebKit

/// How the surrounding layout places a card: inside a fixed grid cell of a sections view, or
/// with its natural height (masonry, stacks, auto rows).
struct CardPlacement: Equatable {
    var fillsCell = false
    /// Value for the card element's `layout` property (`grid` in sections views).
    var layout: String?
}

private struct CardPlacementKey: EnvironmentKey {
    static let defaultValue = CardPlacement()
}

extension EnvironmentValues {
    var cardPlacement: CardPlacement {
        get { self[CardPlacementKey.self] }
        set { self[CardPlacementKey.self] = newValue }
    }
}

/// A `custom:` card rendered by the official frontend runtime (`CustomCardWebHost`).
/// The web view is created when the card appears and handed back to `CustomCardRuntimePool`
/// when it leaves the screen, so large dashboards keep only a few runtimes alive.
struct CustomCardView: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.cardPlacement) private var placement
    @Environment(\.colorScheme) private var colorScheme
    let card: CardConfig

    @State private var host: CustomCardWebHost?

    var body: some View {
        let payload = CustomCardPayload(config: card.raw, fillsCell: placement.fillsCell, layout: placement.layout)
        ZStack {
            if let host, host.isLoaded {
                CustomCardWebViewRepresentable(host: host, colorScheme: colorScheme)
                    .opacity(host.phase == .rendered ? 1 : 0)
            }
            overlay
        }
        .frame(maxWidth: .infinity)
        .frame(height: placement.fillsCell ? nil : max(host?.contentHeight ?? 0, minimumHeight))
        .frame(maxHeight: placement.fillsCell ? .infinity : nil)
        .animation(.easeOut(duration: 0.2), value: host?.contentHeight)
        .onAppear {
            let host = host ?? CustomCardWebHost(cardID: card.id, payload: payload)
            host.context = context
            self.host = host
            host.update(payload)
            CustomCardRuntimePool.shared.didAppear(host)
        }
        .onDisappear {
            if let host { CustomCardRuntimePool.shared.didDisappear(host) }
        }
        .onChange(of: payload) { _, newValue in host?.update(newValue) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(card.type.replacingOccurrences(of: "custom:", with: ""))
    }

    private var minimumHeight: CGFloat {
        host?.phase == .rendered ? 1 : 56
    }

    @ViewBuilder
    private var overlay: some View {
        switch host?.phase ?? .idle {
        case .rendered:
            EmptyView()
        case .failed(let message):
            VStack(spacing: 6) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Erneut laden") {
                    host?.unload()
                    if let host { CustomCardRuntimePool.shared.didAppear(host) }
                }
                .font(.footnote.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .cardSurface(padding: 10)
        case .idle, .loading:
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(CardSurface.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}

/// Keeps the number of live frontend runtimes bounded. Visible cards always get one; cards
/// that left the screen keep theirs (for quick scroll-back) until the limit is exceeded, then
/// the least recently hidden ones are unloaded.
@MainActor
final class CustomCardRuntimePool {
    static let shared = CustomCardRuntimePool()

    /// Each runtime is a full frontend with its own WebSocket connection.
    var limit = 6

    private var visible: [ObjectIdentifier: CustomCardWebHost] = [:]
    private var hidden: [CustomCardWebHost] = []

    func didAppear(_ host: CustomCardWebHost) {
        hidden.removeAll { $0 === host }
        visible[ObjectIdentifier(host)] = host
        if !host.isLoaded { host.load() }
        trim()
    }

    func didDisappear(_ host: CustomCardWebHost) {
        guard visible.removeValue(forKey: ObjectIdentifier(host)) != nil else { return }
        hidden.append(host)
        trim()
    }

    private func trim() {
        while visible.count + hidden.count > limit, !hidden.isEmpty {
            hidden.removeFirst().unload()
        }
    }
}

#if os(iOS)
private struct CustomCardWebViewRepresentable: UIViewRepresentable {
    let host: CustomCardWebHost
    let colorScheme: ColorScheme

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .clear
        attach(to: container)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        attach(to: container)
        // The frontend follows prefers-color-scheme, which follows the view's style.
        container.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
    }

    private func attach(to container: UIView) {
        guard let webView = host.webView, webView.superview !== container else { return }
        webView.removeFromSuperview()
        webView.frame = container.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(webView)
    }
}
#else
private struct CustomCardWebViewRepresentable: NSViewRepresentable {
    let host: CustomCardWebHost
    let colorScheme: ColorScheme

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        attach(to: container)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        attach(to: container)
        container.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
    }

    private func attach(to container: NSView) {
        guard let webView = host.webView, webView.superview !== container else { return }
        webView.removeFromSuperview()
        webView.frame = container.bounds
        webView.autoresizingMask = [.width, .height]
        container.addSubview(webView)
    }
}
#endif
