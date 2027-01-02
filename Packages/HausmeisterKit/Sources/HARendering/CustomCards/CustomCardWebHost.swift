import HACore
import HADashboard
import OSLog
import SwiftUI
import WebKit

/// One custom card rendered by the official Home Assistant frontend in a `WKWebView`.
///
/// The page is the frontend of the active server address; the frontend authenticates through
/// the external auth protocol (`getExternalAuth` → `externalAuthSetToken`), the same one the
/// official companion apps use, so the app never hands the refresh token to the web view.
@MainActor
@Observable
final class CustomCardWebHost {
    enum Phase: Equatable {
        case idle
        case loading
        case rendered
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    /// Natural card height reported by the runtime.
    private(set) var contentHeight: CGFloat?
    @ObservationIgnored private(set) var webView: WKWebView?

    @ObservationIgnored weak var context: DashboardContext?
    @ObservationIgnored let cardID: StableID
    @ObservationIgnored private var payload: CustomCardPayload
    @ObservationIgnored private var baseURL: URL?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private lazy var bridge = ScriptBridge(host: self)
    @ObservationIgnored private lazy var navigation = NavigationGuard(host: self)

    private static let log = Logger(subsystem: "Hausmeister", category: "CustomCards")

    init(cardID: StableID, payload: CustomCardPayload) {
        self.cardID = cardID
        self.payload = payload
    }

    var isLoaded: Bool { webView != nil }

    // MARK: - Lifecycle

    func load() {
        guard webView == nil, let context else { return }
        phase = .loading
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let controller = configuration.userContentController
        controller.addUserScript(WKUserScript(source: CustomCardRuntimeScript.source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.add(bridge, name: "hausmeister")
        controller.add(bridge, name: "getExternalAuth")
        controller.add(bridge, name: "revokeExternalAuth")
        #if os(iOS)
        configuration.allowsInlineMediaPlayback = true
        #endif

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = navigation
        #if os(iOS)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        #else
        webView.setValue(false, forKey: "drawsBackground")
        #endif
        #if DEBUG
        if #available(iOS 16.4, macOS 13.3, *) { webView.isInspectable = true }
        #endif
        self.webView = webView

        let client = context.client
        loadTask = Task { [weak self] in
            do {
                let base = try await client.activeBaseURL()
                guard let self, !Task.isCancelled, let webView = self.webView else { return }
                self.baseURL = base
                // Only this request gets the headers of an access proxy. Scripts and the
                // WebSocket pass with the cookie it sets in return.
                webView.load(HAServerAccessRegistry.shared.prepare(URLRequest(url: base.appending(path: ExternalAuthProtocol.hostPath))))
            } catch {
                self?.phase = .failed(String(localized: "Server nicht erreichbar"))
            }
        }
    }

    /// Frees the web view (and its frontend runtime); the last height is kept as placeholder.
    func unload() {
        loadTask?.cancel()
        loadTask = nil
        guard let webView else { return }
        webView.stopLoading()
        webView.navigationDelegate = nil
        let controller = webView.configuration.userContentController
        controller.removeAllScriptMessageHandlers()
        controller.removeAllUserScripts()
        self.webView = nil
        phase = .idle
    }

    func update(_ newPayload: CustomCardPayload) {
        guard newPayload != payload else { return }
        payload = newPayload
        if phase == .rendered || phase == .loading { sendPayload() }
    }

    private func sendPayload() {
        webView?.callAsyncJavaScript(
            "if (window.__hausmeister) { window.__hausmeister.render(JSON.parse(payload)); }",
            arguments: ["payload": payload.json],
            in: nil,
            in: .page
        ) { _ in }
    }

    // MARK: - Messages

    fileprivate func pageDidLoad() {
        sendPayload()
    }

    fileprivate func pageDidFail(_ error: Error) {
        Self.log.error("Custom card page failed: \(error.localizedDescription, privacy: .public)")
        phase = .failed(String(localized: "Frontend konnte nicht geladen werden"))
    }

    fileprivate func contentProcessTerminated() {
        // WebKit dropped the process (memory pressure): start over.
        unload()
        load()
    }

    fileprivate func handle(_ message: CustomCardMessage) {
        Self.log.debug("Bridge message: \(String(describing: message), privacy: .public)")
        switch message {
        case .rendered:
            phase = .rendered
        case .size(let height):
            if height > 0, abs((contentHeight ?? 0) - height) > 0.5 { contentHeight = height }
        case .gridOptions(let options):
            context?.reportGridOptions(options, for: cardID)
        case .moreInfo(let entityID):
            context?.perform(CardAction(kind: .moreInfo(entity: entityID)), entity: entityID)
        case .action(let config, let action):
            let resolved = CustomCardMessage.resolveAction(config: config, action: action)
            context?.perform(resolved.action, entity: resolved.entity)
        case .navigate(let path):
            context?.perform(CardAction(kind: .navigate(path: path)), entity: nil)
        case .failed(let message):
            Self.log.error("Custom card failed: \(message, privacy: .public)")
            phase = .failed(message)
        case .log(let message):
            Self.log.debug("Custom card: \(message, privacy: .public)")
        }
    }

    /// `getExternalAuth`: answer with a valid access token through `externalAuthSetToken`.
    fileprivate func provideToken(force: Bool) {
        guard let client = context?.client else { return }
        Task { [weak self] in
            let answer: (success: Bool, token: String, expiresIn: Int)
            do {
                let result = try await client.auth.accessTokenWithLifetime(forceRefresh: force)
                answer = (true, result.token, result.expiresIn)
            } catch {
                answer = (false, "", 0)
            }
            guard let webView = self?.webView else { return }
            webView.callAsyncJavaScript(
                "window[callback] && window[callback](success, success ? { access_token: token, expires_in: expiresIn } : undefined);",
                arguments: ["callback": ExternalAuthProtocol.setTokenCallback, "success": answer.success, "token": answer.token, "expiresIn": answer.expiresIn],
                in: nil,
                in: .page
            ) { _ in }
        }
    }

    /// Logging out from inside a card is not allowed; the app owns the session.
    fileprivate func refuseRevoke() {
        webView?.callAsyncJavaScript(
            "window[callback] && window[callback](false);",
            arguments: ["callback": ExternalAuthProtocol.revokeTokenCallback],
            in: nil,
            in: .page
        ) { _ in }
    }

    fileprivate func isTrusted(_ frame: WKFrameInfo) -> Bool {
        guard frame.isMainFrame, let baseURL else { return false }
        let origin = frame.securityOrigin
        return ExternalAuthProtocol.isSameOrigin(scheme: origin.protocol, host: origin.host, port: origin.port, as: baseURL)
    }

    fileprivate func decide(_ action: WKNavigationAction) -> WKNavigationActionPolicy {
        guard let url = action.request.url, let baseURL else { return .cancel }
        // Sub-frames (iframes inside a card) may load what they like.
        guard action.targetFrame?.isMainFrame ?? false else {
            if action.targetFrame == nil { context?.openURL(url) }
            return action.targetFrame == nil ? .cancel : .allow
        }
        let hostURL = baseURL.appending(path: ExternalAuthProtocol.hostPath)
        if url.absoluteString.hasPrefix(hostURL.absoluteString) || action.navigationType == .reload { return .allow }
        if ExternalAuthProtocol.isSameOrigin(url, as: baseURL) {
            // A link to another frontend page: navigate natively instead.
            var path = url.path(percentEncoded: true)
            if let query = url.query(percentEncoded: true) { path += "?\(query)" }
            if let fragment = url.fragment(percentEncoded: true) { path += "#\(fragment)" }
            context?.perform(CardAction(kind: .navigate(path: path)), entity: nil)
        } else if ["http", "https", "tel", "mailto"].contains(url.scheme?.lowercased() ?? "") {
            context?.openURL(url)
        }
        return .cancel
    }

    // MARK: - Delegates (weak, so WebKit does not retain the host)

    private final class ScriptBridge: NSObject, WKScriptMessageHandler {
        weak var host: CustomCardWebHost?
        init(host: CustomCardWebHost) { self.host = host }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let host, host.isTrusted(message.frameInfo) else { return }
            let body = JSONValue(any: message.body)
            switch message.name {
            case "getExternalAuth":
                host.provideToken(force: body["force"]?.boolValue ?? false)
            case "revokeExternalAuth":
                host.refuseRevoke()
            default:
                if let parsed = CustomCardMessage(body) { host.handle(parsed) }
            }
        }
    }

    private final class NavigationGuard: NSObject, WKNavigationDelegate {
        weak var host: CustomCardWebHost?
        init(host: CustomCardWebHost) { self.host = host }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            decisionHandler(host?.decide(action) ?? .cancel)
        }

        func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                     completionHandler: @escaping @MainActor (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            let (disposition, credential) = HAServerAccessRegistry.shared.answer(challenge)
            completionHandler(disposition, credential)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            host?.pageDidLoad()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            host?.pageDidFail(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            host?.pageDidFail(error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            host?.contentProcessTerminated()
        }
    }
}
