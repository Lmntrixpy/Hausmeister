import HACore
import SwiftUI
import UIKit

/// Kiosk mode state: settings, idle detection, dimming and the "back to the start
/// dashboard" signal (`homeToken`) for the main view.
@MainActor
@Observable
final class KioskController {
    var settings: KioskSettings {
        didSet {
            settings.save()
            apply()
        }
    }
    private(set) var isDimmed = false
    /// Incremented when the idle time for "back to start" has passed.
    private(set) var homeToken = 0
    @ObservationIgnored private var lastInteraction = Date()
    @ObservationIgnored private var returnedThisIdle = false
    @ObservationIgnored private var timer: Task<Void, Never>?

    var isActive: Bool { settings.isEnabled }

    init() {
        settings = KioskSettings.load()
        apply()
    }

    /// Any touch anywhere in the window.
    func registerInteraction() {
        lastInteraction = .now
        returnedThisIdle = false
        if isDimmed { isDimmed = false }
    }

    func exit() async {
        if settings.requireAuthenticationToExit {
            guard await DeviceAuthentication.authenticate(reason: String(localized: "Kiosk-Modus beenden")) else { return }
        }
        settings.isEnabled = false
    }

    private func apply() {
        UIApplication.shared.isIdleTimerDisabled = settings.isEnabled && settings.keepScreenOn
        if settings.isEnabled {
            registerInteraction()
            guard timer == nil else { return }
            timer = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    self?.tick()
                }
            }
        } else {
            timer?.cancel()
            timer = nil
            isDimmed = false
        }
    }

    private func tick() {
        let state = settings.idleState(lastInteraction: lastInteraction, now: .now)
        if state.returnHome, !returnedThisIdle {
            returnedThisIdle = true
            homeToken += 1
        }
        if state.dim != isDimmed {
            withAnimation(.easeInOut(duration: 1)) { isDimmed = state.dim }
        }
    }
}

/// Registers every touch in the window without taking part in gesture handling.
struct TouchActivityReporter: UIViewRepresentable {
    let onTouch: @MainActor () -> Void

    func makeUIView(context: Context) -> ReporterView {
        let view = ReporterView()
        view.onTouch = onTouch
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ReporterView, context: Context) {
        view.onTouch = onTouch
    }

    final class ReporterView: UIView {
        var onTouch: (@MainActor () -> Void)?
        private var recognizer: TouchRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            recognizer.map { $0.view?.removeGestureRecognizer($0) }
            recognizer = nil
            guard let window else { return }
            let recognizer = TouchRecognizer { [weak self] in self?.onTouch?() }
            window.addGestureRecognizer(recognizer)
            self.recognizer = recognizer
        }
    }

    final class TouchRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
        private let handler: () -> Void

        init(handler: @escaping () -> Void) {
            self.handler = handler
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
            delegate = self
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            handler()
            state = .failed
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

/// Dimming layer with a clock, and the hidden exit corner (long press top right).
struct KioskOverlay: View {
    @Environment(KioskController.self) private var kiosk

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if kiosk.isDimmed {
                Color.black.opacity(kiosk.settings.dimLevel)
                    .ignoresSafeArea()
                    .overlay {
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            Text(context.date, style: .time)
                                .font(.system(size: 96, weight: .thin, design: .rounded))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                    }
                    .contentShape(Rectangle())
                    // The touch itself wakes the screen (TouchActivityReporter); swallow it here.
                    .onTapGesture {}
                    .transition(.opacity)
                    .accessibilityLabel("Bildschirm abgedunkelt")
                    .accessibilityHint("Tippen, um ihn aufzuwecken.")
            }
            Color.clear
                .frame(width: 64, height: 56)
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: 2) {
                    Task { await kiosk.exit() }
                }
                .ignoresSafeArea()
                .accessibilityLabel("Kiosk-Modus beenden")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { Task { await kiosk.exit() } }
        }
    }
}

struct KioskSettingsView: View {
    @Environment(KioskController.self) private var kiosk

    var body: some View {
        @Bindable var kiosk = kiosk
        Form {
            Section {
                Toggle("Kiosk-Modus", isOn: $kiosk.settings.isEnabled)
            } footer: {
                Text("Für Tablets an der Wand: Vollbild ohne Seitenleiste und Navigationsleiste. Zum Beenden oben rechts in die Ecke tippen und zwei Sekunden halten.")
            }
            Section("Bildschirm") {
                Toggle("Bildschirm bleibt an", isOn: $kiosk.settings.keepScreenOn)
                Picker("Zurück zum Start-Dashboard", selection: $kiosk.settings.returnHomeAfterMinutes) {
                    minuteOptions
                }
            }
            Section {
                Picker("Abdunkeln", selection: $kiosk.settings.dimAfterMinutes) {
                    minuteOptions
                }
                if kiosk.settings.dimAfterMinutes > 0 {
                    LabeledContent("Stärke") {
                        Slider(value: $kiosk.settings.dimLevel, in: 0.3...0.95)
                            .frame(maxWidth: 220)
                    }
                    Toggle("Nur nachts (22–6 Uhr)", isOn: $kiosk.settings.dimOnlyAtNight)
                }
            } header: {
                Text("Abdunkeln")
            } footer: {
                Text("Nach der gewählten Zeit ohne Berührung wird der Bildschirm abgedunkelt und zeigt die Uhrzeit. Eine Berührung weckt ihn, ohne etwas auszulösen.")
            }
            Section {
                Toggle("Beenden mit \(DeviceAuthentication.methodName)", isOn: $kiosk.settings.requireAuthenticationToExit)
            } footer: {
                Text("Ohne eingerichteten Gerätecode lässt sich der Kiosk-Modus immer beenden.")
            }
        }
        .navigationTitle("Kiosk-Modus")
    }

    @ViewBuilder
    private var minuteOptions: some View {
        ForEach(KioskSettings.minuteChoices, id: \.self) { minutes in
            Text(minutes == 0 ? String(localized: "Nie") : String(localized: "Nach \(minutes) Min.")).tag(minutes)
        }
    }
}
