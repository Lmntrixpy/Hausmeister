import HACore
import HADashboard
import SwiftUI
import WebKit

/// `type: iframe` (and the `iframe` dashboard strategy): an external web page. This is the only
/// web content besides custom cards – the page itself is web content, so there is nothing to
/// render natively. Only http(s) URLs are loaded; new windows open in the browser.
struct IframeCardView: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.cardPlacement) private var placement
    let card: CardConfig
    @State private var url: URL?
    @State private var resolved = false

    var body: some View {
        // In panel and grid layouts the card fills its cell; elsewhere the aspect ratio applies.
        let factor = placement.fillsCell ? nil : (AspectRatio.heightFactor(card["aspect_ratio"]?.stringValue) ?? 0.5)
        VStack(alignment: .leading, spacing: 0) {
            if let title = card["title"]?.stringValue {
                Text(title).font(.headline).padding(12)
            }
            Group {
                if let url {
                    IframeWebView(url: url, openExternally: { context.openURL($0) })
                } else if resolved {
                    Label("Ungültige URL", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .modifier(AspectHeight(factor: factor))
        }
        .background(CardSurface.background)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .task(id: card["url"]?.stringValue) {
            // Relative URLs (e.g. /local/page.html) point to the Home Assistant server.
            let base = try? await context.client.activeBaseURL()
            url = IframeURL.sanitized(card["url"]?.stringValue, relativeTo: base)
            resolved = true
        }
    }
}

private struct AspectHeight: ViewModifier {
    let factor: Double?

    func body(content: Content) -> some View {
        if let factor {
            content.frame(maxWidth: .infinity).aspectRatio(1 / factor, contentMode: .fit)
        } else {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private final class IframeNavigation: NSObject, WKNavigationDelegate, WKUIDelegate {
    var openExternally: (URL) -> Void = { _ in }
    /// URL from the card config that was loaded last.
    var configuredURL: URL?

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        let scheme = action.request.url?.scheme?.lowercased() ?? ""
        if ["http", "https", "about", "blob", "data"].contains(scheme) {
            decisionHandler(.allow)
        } else {
            if let url = action.request.url, ["tel", "mailto"].contains(scheme) { openExternally(url) }
            decisionHandler(.cancel)
        }
    }

    // target=_blank / window.open
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { openExternally(url) }
        return nil
    }
}

#if os(iOS)
private struct IframeWebView: UIViewRepresentable {
    let url: URL
    let openExternally: (URL) -> Void

    func makeCoordinator() -> IframeNavigation { IframeNavigation() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        context.coordinator.configuredURL = url
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.openExternally = openExternally
        // Reload only when the configured URL changed, not after navigation inside the page.
        if context.coordinator.configuredURL != url {
            context.coordinator.configuredURL = url
            webView.load(URLRequest(url: url))
        }
    }
}
#else
private struct IframeWebView: NSViewRepresentable {
    let url: URL
    let openExternally: (URL) -> Void

    func makeCoordinator() -> IframeNavigation { IframeNavigation() }

    func makeNSView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.openExternally = openExternally
    }
}
#endif
