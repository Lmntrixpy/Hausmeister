#if os(iOS)
import SwiftTerm
import UIKit

/// The row above the keyboard with the keys an iPhone keyboard lacks: Ctrl and Alt (sticky,
/// for the next key), Esc, Tab, arrows, Home/End, Page Up/Down, Delete, F1–F12 and symbols
/// that are buried in the keyboard's second and third pages.
@MainActor
final class TerminalKeyBar: UIInputView, UIInputViewAudioFeedback {
    private weak var terminalView: TerminalView?
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let trailing = UIStackView()
    private var controlButton: UIButton!
    private var altButton: UIButton!
    private var allButtons: [UIButton] = []
    private var keys: [UIButton: TerminalKey] = [:]
    private var repeatTimer: Timer?
    private var theme: TerminalTheme?

    private var modifiers: TerminalModifiers = [] {
        didSet {
            controlButton.isSelected = modifiers.contains(.control)
            altButton.isSelected = modifiers.contains(.alt)
            // Typed characters go through SwiftTerm, which applies (and resets) these itself.
            terminalView?.controlModifier = modifiers.contains(.control)
            terminalView?.metaModifier = modifiers.contains(.alt)
            restyle()
        }
    }

    var enableInputClicksWhenVisible: Bool { true }

    init(terminalView: TerminalView) {
        self.terminalView = terminalView
        let height: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 52 : 46
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: height), inputViewStyle: .keyboard)
        autoresizingMask = [.flexibleWidth]
        build()
        NotificationCenter.default.addObserver(self, selector: #selector(modifierReset), name: .terminalViewControlModifierReset, object: terminalView)
        NotificationCenter.default.addObserver(self, selector: #selector(modifierReset), name: .terminalViewMetaModifierReset, object: terminalView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: frame.height)
    }

    private func build() {
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = true
        scrollView.delaysContentTouches = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.spacing = 6
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        trailing.axis = .horizontal
        trailing.spacing = 6
        trailing.translatesAutoresizingMaskIntoConstraints = false

        controlButton = makeButton(title: "ctrl", accessibility: String(localized: "Steuerung (Ctrl)"), action: #selector(toggleControl))
        altButton = makeButton(title: "alt", accessibility: String(localized: "Wahltaste (Alt)"), action: #selector(toggleAlt))
        stack.addArrangedSubview(controlButton)
        stack.addArrangedSubview(altButton)
        for key in TerminalKey.bar {
            let button = makeButton(title: key.title, accessibility: Self.accessibilityLabel(key), action: nil)
            keys[button] = key
            if key.repeats {
                button.addTarget(self, action: #selector(repeatingKeyDown(_:)), for: .touchDown)
                button.addTarget(self, action: #selector(stopRepeating), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
            } else {
                button.addTarget(self, action: #selector(keyTapped(_:)), for: .touchUpInside)
            }
            stack.addArrangedSubview(button)
        }
        trailing.addArrangedSubview(makeButton(symbol: "doc.on.clipboard", accessibility: String(localized: "Einfügen"), action: #selector(pasteClipboard)))
        trailing.addArrangedSubview(makeButton(symbol: "keyboard.chevron.compact.down", accessibility: String(localized: "Tastatur ausblenden"), action: #selector(hideKeyboard)))

        scrollView.addSubview(stack)
        addSubview(scrollView)
        addSubview(trailing)
        let inset: CGFloat = 6
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailing.leadingAnchor, constant: -inset),
            trailing.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -inset),
            trailing.topAnchor.constraint(equalTo: topAnchor, constant: inset),
            trailing.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -inset),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: inset),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -inset),
            stack.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor, constant: -2 * inset),
        ])
        restyle()
    }

    private func makeButton(title: String? = nil, symbol: String? = nil, accessibility: String, action: Selector?) -> UIButton {
        let button = UIButton(type: .custom)
        var configuration = UIButton.Configuration.filled()
        configuration.cornerStyle = .medium
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
        if let title {
            var attributed = AttributedString(title)
            attributed.font = UIFont.monospacedSystemFont(ofSize: 15, weight: .medium)
            configuration.attributedTitle = attributed
        }
        if let symbol {
            configuration.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))
        }
        button.configuration = configuration
        button.accessibilityLabel = accessibility
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        if let action { button.addTarget(self, action: action, for: .touchUpInside) }
        allButtons.append(button)
        return button
    }

    func apply(theme: TerminalTheme) {
        self.theme = theme
        restyle()
    }

    /// Key caps in the theme's colours; active modifiers use the cursor colour.
    private func restyle() {
        let isDark = theme?.isDark ?? (traitCollection.userInterfaceStyle == .dark)
        overrideUserInterfaceStyle = isDark ? .dark : .light
        let normalBackground = isDark ? UIColor(white: 1, alpha: 0.16) : UIColor(white: 1, alpha: 0.95)
        let normalForeground = isDark ? UIColor.white : UIColor.black
        let activeBackground = theme?.cursor.uiColor ?? tintColor ?? .systemBlue
        let activeForeground = (theme?.cursor.luminance ?? 0) > 0.6 ? UIColor.black : UIColor.white
        for button in allButtons {
            let active = button.isSelected
            button.configuration?.baseBackgroundColor = active ? activeBackground : normalBackground
            button.configuration?.baseForegroundColor = active ? activeForeground : normalForeground
            button.configuration?.background.strokeColor = isDark ? nil : UIColor(white: 0, alpha: 0.08)
            button.configuration?.background.strokeWidth = isDark ? 0 : 0.5
        }
    }

    // MARK: Actions

    @objc private func toggleControl() {
        UIDevice.current.playInputClick()
        modifiers.formSymmetricDifference(.control)
    }

    @objc private func toggleAlt() {
        UIDevice.current.playInputClick()
        modifiers.formSymmetricDifference(.alt)
    }

    /// SwiftTerm used a modifier for a typed character and reset it.
    @objc private func modifierReset() {
        guard let terminalView else { return }
        var current = modifiers
        if !terminalView.controlModifier { current.remove(.control) }
        if !terminalView.metaModifier { current.remove(.alt) }
        if current != modifiers { modifiers = current }
    }

    @objc private func keyTapped(_ sender: UIButton) {
        guard let key = keys[sender] else { return }
        UIDevice.current.playInputClick()
        send(key)
    }

    @objc private func repeatingKeyDown(_ sender: UIButton) {
        guard let key = keys[sender] else { return }
        UIDevice.current.playInputClick()
        let held = modifiers
        send(key, modifiers: held)
        stopRepeating()
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.07, repeats: true) { _ in
                    MainActor.assumeIsolated { self?.send(key, modifiers: held, resetModifiers: false) }
                }
            }
        }
    }

    @objc private func stopRepeating() {
        repeatTimer?.invalidate()
        repeatTimer = nil
    }

    private func send(_ key: TerminalKey, modifiers explicit: TerminalModifiers? = nil, resetModifiers: Bool = true) {
        guard let terminalView else { return }
        let applicationCursor = terminalView.getTerminal().applicationCursor
        terminalView.send(key.bytes(applicationCursor: applicationCursor, modifiers: explicit ?? modifiers))
        if resetModifiers && !modifiers.isEmpty { modifiers = [] }
    }

    @objc private func pasteClipboard() {
        UIDevice.current.playInputClick()
        // SwiftTerm's paste honours bracketed-paste mode.
        terminalView?.paste(nil)
    }

    @objc private func hideKeyboard() {
        _ = terminalView?.resignFirstResponder()
    }

    private static func accessibilityLabel(_ key: TerminalKey) -> String {
        switch key {
        case .escape: String(localized: "Escape")
        case .tab: String(localized: "Tabulator")
        case .up: String(localized: "Pfeil nach oben")
        case .down: String(localized: "Pfeil nach unten")
        case .left: String(localized: "Pfeil nach links")
        case .right: String(localized: "Pfeil nach rechts")
        case .home: String(localized: "Pos1")
        case .end: String(localized: "Ende")
        case .pageUp: String(localized: "Bild auf")
        case .pageDown: String(localized: "Bild ab")
        case .delete: String(localized: "Entfernen")
        case .function, .character: key.title
        }
    }
}
#endif
