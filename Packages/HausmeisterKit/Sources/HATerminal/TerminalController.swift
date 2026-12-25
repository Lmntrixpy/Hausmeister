#if os(iOS)
import Observation
import SwiftTerm
import SwiftUI
import UIKit

/// Owns the terminal view and its SSH session. Kept for the whole server session, so the
/// scrollback and the connection survive leaving the shell screen.
@MainActor
@Observable
public final class TerminalController {
    public let session: SSHShellSession
    /// Window title set by the remote program (e.g. `user@host: ~`).
    public private(set) var title: String?

    @ObservationIgnored public private(set) lazy var terminalView: TerminalView = makeTerminalView()
    @ObservationIgnored private var bridge: Bridge?
    @ObservationIgnored private var keyBar: TerminalKeyBar?
    @ObservationIgnored private var appliedTheme: TerminalTheme?

    public init(session: SSHShellSession = SSHShellSession()) {
        self.session = session
    }

    private func makeTerminalView() -> TerminalView {
        let view = TerminalView(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        let bridge = Bridge(controller: self)
        self.bridge = bridge
        view.terminalDelegate = bridge
        view.optionAsMetaKey = true
        let keyBar = TerminalKeyBar(terminalView: view)
        self.keyBar = keyBar
        view.inputAccessoryView = keyBar
        session.onOutput = { [weak view] bytes in view?.feed(byteArray: bytes[...]) }
        return view
    }

    /// Colours and font size; cheap to call repeatedly.
    public func apply(theme: TerminalTheme, fontSize: Double) {
        let view = terminalView
        if appliedTheme != theme {
            appliedTheme = theme
            view.installColors(theme.ansi.map(\.terminalColor))
            view.nativeForegroundColor = theme.foreground.uiColor
            view.nativeBackgroundColor = theme.background.uiColor
            view.backgroundColor = theme.background.uiColor
            view.layer.backgroundColor = theme.background.uiColor.cgColor
            view.caretColor = theme.cursor.uiColor
            view.selectedTextBackgroundColor = theme.cursor.uiColor.withAlphaComponent(0.35)
            view.keyboardAppearance = theme.isDark ? .dark : .light
            keyBar?.apply(theme: theme)
            if view.isFirstResponder { view.reloadInputViews() }
        }
        let size = CGFloat(fontSize)
        if view.font.pointSize != size {
            view.font = UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
        }
    }

    /// Shows the keyboard.
    public func focus() {
        _ = terminalView.becomeFirstResponder()
    }

    /// Hides the keyboard and key bar.
    public func unfocus() {
        _ = terminalView.resignFirstResponder()
    }

    public func clearScreen() {
        terminalView.getTerminal().resetToInitialState()
        terminalView.setNeedsDisplay()
    }

    fileprivate func titleChanged(_ title: String) {
        self.title = title.isEmpty ? nil : title
    }

    /// `TerminalViewDelegate` is not main-actor isolated; SwiftTerm calls it on the main thread.
    @MainActor
    private final class Bridge: @preconcurrency TerminalViewDelegate {
        weak var controller: TerminalController?

        init(controller: TerminalController) {
            self.controller = controller
        }

        func send(source: TerminalView, data: ArraySlice<UInt8>) {
            controller?.session.send(Array(data))
        }

        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            controller?.session.resize(cols: newCols, rows: newRows)
        }

        func setTerminalTitle(source: TerminalView, title: String) {
            controller?.titleChanged(title)
        }

        func bell(source: TerminalView) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }

        func clipboardCopy(source: TerminalView, content: Data) {
            if let text = String(data: content, encoding: .utf8) {
                UIPasteboard.general.string = text
            }
        }

        func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
            guard let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased()) else { return }
            UIApplication.shared.open(url)
        }

        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func scrolled(source: TerminalView, position: Double) {}
        func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }
}

/// The terminal view for SwiftUI. The view itself belongs to the controller and is moved
/// into whichever container shows it.
public struct TerminalSurface: UIViewRepresentable {
    let controller: TerminalController

    public init(controller: TerminalController) {
        self.controller = controller
    }

    public func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.clipsToBounds = true
        attach(to: container)
        return container
    }

    public func updateUIView(_ container: UIView, context: Context) {
        if controller.terminalView.superview !== container { attach(to: container) }
    }

    private func attach(to container: UIView) {
        let view = controller.terminalView
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.bottomAnchor.constraint(equalTo: container.keyboardLayoutGuide.topAnchor),
        ])
    }
}

extension TerminalRGB {
    var uiColor: UIColor {
        UIColor(red: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
    }

    /// SwiftTerm uses 16-bit components.
    var terminalColor: SwiftTerm.Color {
        SwiftTerm.Color(red: UInt16(red) * 257, green: UInt16(green) * 257, blue: UInt16(blue) * 257)
    }

    public var color: SwiftUI.Color { SwiftUI.Color(uiColor: uiColor) }
}
#endif
