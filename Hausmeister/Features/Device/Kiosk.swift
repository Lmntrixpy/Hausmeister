import HACore
import HADashboard
import HARendering
import SwiftUI
import UIKit

/// Kiosk mode state: settings, idle detection, dimming, waking on motion, commands from Home
/// Assistant, and the "back to the start dashboard" signal (`homeToken`) for the main view.
@MainActor
@Observable
final class KioskController {
    static let shared = KioskController()

    var settings: KioskSettings {
        didSet {
            settings.save()
            apply()
        }
    }
    private(set) var isDimmed = false
    /// The kiosk button (dashboards, exit) shows for a few seconds after a touch.
    private(set) var showsControls = false
    @ObservationIgnored private var hideControls: Task<Void, Never>?
    /// Incremented when the idle time for "back to start" has passed.
    private(set) var homeToken = 0
    /// Incremented by the remote command to reload the dashboard.
    private(set) var reloadToken = 0
    @ObservationIgnored private var lastInteraction = Date()
    /// Someone was seen by the presence entity or the camera.
    @ObservationIgnored private var lastMotion: Date?
    @ObservationIgnored private var isPresent = false
    /// Dimmed by a command: until a touch, new motion or the opposite command.
    @ObservationIgnored private var isDimmedByCommand = false
    @ObservationIgnored private var motionCamera: KioskMotionCamera?
    @ObservationIgnored private var returnedThisIdle = false
    @ObservationIgnored private var timer: Task<Void, Never>?

    var isActive: Bool { settings.isEnabled }

    private init() {
        settings = KioskSettings.load()
        apply()
    }

    /// Any touch anywhere in the window.
    func registerInteraction() {
        wake()
        guard settings.isEnabled else { return }
        if !showsControls { withAnimation(.easeOut(duration: 0.2)) { showsControls = true } }
        hideControls?.cancel()
        hideControls = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.controlsDuration))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.4)) { self?.showsControls = false }
        }
    }

    static let controlsDuration = 6.0

    /// Starts all idle times again, as after a touch.
    private func wake() {
        lastInteraction = .now
        returnedThisIdle = false
        undim()
    }

    private func undim() {
        isDimmedByCommand = false
        if isDimmed { isDimmed = false }
        updateCamera()
    }

    // MARK: - Motion

    /// Motion wakes the screen, but only a touch delays the return to the start dashboard.
    private func registerMotion() {
        guard settings.isEnabled else { return }
        lastMotion = .now
        withAnimation(.easeOut(duration: 0.3)) { undim() }
    }

    /// State of the presence entity. While someone is there, the screen stays awake.
    func presenceChanged(_ present: Bool) {
        guard present != isPresent else { return }
        isPresent = present
        if present { registerMotion() } else { lastMotion = .now }
    }

    /// The camera only runs while it could make a difference.
    private func updateCamera() {
        let isNeeded = settings.isEnabled && settings.wakesOnCameraMotion && (settings.dimAfterMinutes > 0 || isDimmed)
        if isNeeded {
            let camera = motionCamera ?? KioskMotionCamera { [weak self] in self?.registerMotion() }
            motionCamera = camera
            camera.start(sensitivity: settings.cameraSensitivity)
        } else {
            motionCamera?.stop()
            motionCamera = nil
        }
    }

    // MARK: - Commands

    /// A command from Home Assistant. Only for a kiosk that is on screen, as in the official app.
    func receive(_ command: HAKioskCommand, home: UUID?) {
        guard settings.isEnabled, settings.acceptsRemoteCommands,
              UIApplication.shared.applicationState == .active else { return }
        switch command {
        case .showScreensaver:
            isDimmedByCommand = true
            withAnimation(.easeInOut(duration: 1)) { isDimmed = true }
            updateCamera()
        case .hideScreensaver:
            wake()
        case .setScreensaverMode(let mode):
            settings.screensaverMode = mode
        case .setScreensaverBrightness(let level):
            settings.dimLevel = 1 - level
        case .setBrightness(let level):
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            scenes.first { $0.activationState == .foregroundActive }?.screen.brightness = level
        case .reload:
            reloadToken += 1
        case .home:
            wake()
            homeToken += 1
        case .open(let link):
            wake()
            DeepLinkRouter.shared.open(link, home: home)
        }
    }

    func exit() async {
        if settings.requireAuthenticationToExit {
            guard await DeviceAuthentication.authenticate(reason: String(localized: "Kiosk-Modus beenden")) else { return }
        }
        settings.isEnabled = false
    }

    private func apply() {
        UIApplication.shared.isIdleTimerDisabled = settings.isEnabled && settings.keepScreenOn
        updateCamera()
        if settings.isEnabled {
            guard timer == nil else { return }
            registerInteraction()
            timer = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    self?.tick()
                }
            }
        } else {
            timer?.cancel()
            timer = nil
            undim()
            lastMotion = nil
            hideControls?.cancel()
            showsControls = false
        }
    }

    private func tick() {
        if isPresent { lastMotion = .now }
        let state = settings.idleState(lastInteraction: lastInteraction, lastMotion: lastMotion, now: .now)
        if state.returnHome, !returnedThisIdle {
            returnedThisIdle = true
            homeToken += 1
        }
        let dim = state.dim || isDimmedByCommand
        if dim != isDimmed {
            withAnimation(.easeInOut(duration: 1)) { isDimmed = dim }
        }
    }
}

/// Follows the presence entity. A view of its own, so a state change redraws nothing else.
struct KioskPresenceObserver: View {
    @Environment(KioskController.self) private var kiosk
    let client: HomeAssistantClient

    private var isPresent: Bool {
        guard kiosk.isActive, let entity = kiosk.settings.presenceEntity.map(HAScopedID.init),
              entity.serverID == nil || entity.serverID == client.server.id else { return false }
        return KioskSettings.isPresent(entityID: entity.id, state: client.entities.state(entity.id)?.state)
    }

    var body: some View {
        Color.clear
            .onChange(of: isPresent, initial: true) { _, present in kiosk.presenceChanged(present) }
            .onDisappear { kiosk.presenceChanged(false) }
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

/// Dimming layer with a clock, and the kiosk button: after a touch a button appears top right
/// for a few seconds, with the dashboards to switch to and "exit kiosk mode".
struct KioskOverlay: View {
    @Environment(KioskController.self) private var kiosk
    let dashboards: [DashboardSummary]
    let current: String?
    let select: (String) -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if kiosk.isDimmed {
                Color.black.opacity(kiosk.settings.screensaverMode == .blank ? 1 : kiosk.settings.dimLevel)
                    .ignoresSafeArea()
                    .overlay {
                        if kiosk.settings.screensaverMode == .clock {
                            TimelineView(.periodic(from: .now, by: 30)) { context in
                                Text(context.date, style: .time)
                                    .font(.system(size: 96, weight: .thin, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                        }
                    }
                    .contentShape(Rectangle())
                    // The touch itself wakes the screen (TouchActivityReporter); swallow it here.
                    .onTapGesture {}
                    .transition(.opacity)
                    .accessibilityLabel("Bildschirm abgedunkelt")
                    .accessibilityHint("Tippen, um ihn aufzuwecken.")
            } else if kiosk.showsControls {
                menu
                    .padding(12)
                    .transition(.opacity)
            }
        }
        // Fill the screen: the ZStack alone is only as large as its content and was centred,
        // which put the old exit corner in the middle of the screen.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }

    private var menu: some View {
        Menu {
            if dashboards.count > 1 {
                Section("Dashboard") {
                    ForEach(dashboards) { dashboard in
                        Button {
                            select(dashboard.urlPath)
                        } label: {
                            if dashboard.urlPath == current {
                                Label(dashboard.title, systemImage: "checkmark")
                            } else {
                                Label(dashboard.title, systemImage: dashboard.symbol)
                            }
                        }
                    }
                }
            }
            Section {
                Button("Kiosk-Modus beenden", systemImage: "xmark.circle") {
                    Task { await kiosk.exit() }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.title3.weight(.semibold))
                .frame(width: 44, height: 44)
                .glassSurface(in: Circle(), interactive: true)
        }
        .accessibilityLabel("Kiosk-Menü")
    }
}

struct KioskSettingsView: View {
    @Environment(KioskController.self) private var kiosk
    let client: HomeAssistantClient
    let dashboards: DashboardRepository
    @State private var cameraDenied = false

    var body: some View {
        @Bindable var kiosk = kiosk
        Form {
            Section {
                Toggle("Kiosk-Modus", isOn: $kiosk.settings.isEnabled)
            } footer: {
                Text("Für Tablets an der Wand: Vollbild ohne Seitenleiste und Navigationsleiste. Nach einer Berührung erscheint oben rechts für einige Sekunden ein Knopf zum Wechseln des Dashboards und zum Beenden.")
            }
            Section {
                Picker("Dashboard", selection: $kiosk.settings.dashboard) {
                    Text("Start-Dashboard").tag(String?.none)
                    ForEach(dashboards.sidebar.visible) { dashboard in
                        Text(dashboard.title).tag(Optional(dashboard.urlPath))
                    }
                }
                Toggle("Bildschirm bleibt an", isOn: $kiosk.settings.keepScreenOn)
                Picker("Zurück zum Dashboard", selection: $kiosk.settings.returnHomeAfterMinutes) {
                    minuteOptions
                }
            } header: {
                Text("Bildschirm")
            } footer: {
                Text("Mit diesem Dashboard startet der Kiosk-Modus, und dorthin kehrt er nach der gewählten Zeit ohne Berührung zurück.")
            }
            Section {
                Picker("Abdunkeln", selection: $kiosk.settings.dimAfterMinutes) {
                    minuteOptions
                }
                if kiosk.settings.dimAfterMinutes > 0 {
                    Toggle("Nur nachts (22–6 Uhr)", isOn: $kiosk.settings.dimOnlyAtNight)
                }
                // Also without an idle time: Home Assistant can dim the screen as well.
                Picker("Darstellung", selection: $kiosk.settings.screensaverMode) {
                    Text("Uhr").tag(KioskSettings.ScreensaverMode.clock)
                    Text("Nur abgedunkelt").tag(KioskSettings.ScreensaverMode.dim)
                    Text("Schwarz").tag(KioskSettings.ScreensaverMode.blank)
                }
                if kiosk.settings.screensaverMode != .blank {
                    LabeledContent("Stärke") {
                        Slider(value: $kiosk.settings.dimLevel, in: 0.3...0.95)
                            .frame(maxWidth: 220)
                    }
                }
            } header: {
                Text("Abdunkeln")
            } footer: {
                Text("Nach der gewählten Zeit ohne Berührung wird der Bildschirm abgedunkelt. Eine Berührung weckt ihn, ohne etwas auszulösen.")
            }
            wakeSection
            Section {
                Toggle("Befehle von Home Assistant", isOn: $kiosk.settings.acceptsRemoteCommands)
            } footer: {
                Text("Home Assistant kann über notify.mobile_app_… die Helligkeit ändern, Dashboards öffnen und neu laden und den Bildschirm abdunkeln oder wecken, solange der Kiosk-Modus zu sehen ist.")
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
    private var wakeSection: some View {
        @Bindable var kiosk = kiosk
        Section {
            NavigationLink {
                KioskPresencePicker(client: client, selection: $kiosk.settings.presenceEntity)
            } label: {
                LabeledContent("Anwesenheit") { Text(presenceName) }
            }
            if KioskMotionCamera.isAvailable {
                Toggle("Bewegung vor der Kamera", isOn: Binding {
                    kiosk.settings.wakesOnCameraMotion
                } set: { isOn in
                    cameraDenied = false
                    guard isOn else { return kiosk.settings.wakesOnCameraMotion = false }
                    Task {
                        let allowed = await KioskMotionCamera.requestAccess()
                        kiosk.settings.wakesOnCameraMotion = allowed
                        cameraDenied = !allowed
                    }
                })
                if kiosk.settings.wakesOnCameraMotion {
                    Picker("Empfindlichkeit", selection: $kiosk.settings.cameraSensitivity) {
                        Text("Niedrig").tag(MotionDetector.Sensitivity.low)
                        Text("Mittel").tag(MotionDetector.Sensitivity.medium)
                        Text("Hoch").tag(MotionDetector.Sensitivity.high)
                    }
                }
                if cameraDenied, let settings = URL(string: UIApplication.openSettingsURLString) {
                    Link("Kamera in den iOS-Einstellungen erlauben", destination: settings)
                }
            }
        } header: {
            Text("Wecken bei Bewegung")
        } footer: {
            if KioskMotionCamera.isAvailable {
                Text("Solange jemand da ist, bleibt der Bildschirm hell. Kamerabilder werden nur auf diesem Gerät verglichen und weder gespeichert noch gesendet. iOS zeigt an, dass die Kamera läuft.")
            } else {
                Text("Solange jemand da ist, bleibt der Bildschirm hell.")
            }
        }
    }

    private var presenceName: String {
        guard let entity = kiosk.settings.presenceEntity.map(HAScopedID.init) else { return String(localized: "Keine") }
        guard entity.serverID == nil || entity.serverID == client.server.id else { return String(localized: "Anderes Zuhause") }
        return client.entities.state(entity.id)?.friendlyName ?? entity.id
    }

    @ViewBuilder
    private var minuteOptions: some View {
        ForEach(KioskSettings.minuteChoices, id: \.self) { minutes in
            Text(minutes == 0 ? String(localized: "Nie") : String(localized: "Nach \(minutes) Min.")).tag(minutes)
        }
    }
}

/// Chooses the entity that tells whether someone is there; motion and presence sensors first.
private struct KioskPresencePicker: View {
    private struct Candidate: Identifiable {
        let id: String
        let name: String
        let symbol: String
        let isSensor: Bool
    }

    let client: HomeAssistantClient
    @Binding var selection: String?
    @Environment(\.dismiss) private var dismiss
    @State private var candidates: [Candidate] = []
    @State private var query = ""

    private static let sensorClasses: Set<String> = ["motion", "moving", "occupancy", "presence"]

    private var matches: [Candidate] {
        guard !query.isEmpty else { return candidates }
        return candidates.filter { $0.name.localizedStandardContains(query) || $0.id.localizedStandardContains(query) }
    }

    var body: some View {
        List {
            if query.isEmpty {
                row(String(localized: "Keine"), detail: nil, symbol: "nosign", value: nil)
            }
            ForEach(matches) { entity in
                row(entity.name, detail: entity.id, symbol: entity.symbol, value: HAScopedID(entity.id, serverID: client.server.id).text)
            }
        }
        .searchable(text: $query)
        .navigationTitle("Anwesenheit")
        .task { candidates = load() }
    }

    private func row(_ name: String, detail: String?, symbol: String, value: String?) -> some View {
        Button {
            selection = value
            dismiss()
        } label: {
            HStack {
                Label {
                    VStack(alignment: .leading) {
                        Text(name).foregroundStyle(.primary)
                        if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                    }
                } icon: {
                    Image(systemName: symbol)
                }
                Spacer()
                if selection == value { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selection == value ? .isSelected : [])
    }

    /// Once when the list opens: states change all the time, names hardly ever.
    private func load() -> [Candidate] {
        client.entities.entityIDs
            .filter { KioskSettings.presenceDomains.contains(HAEntityID.domain(of: $0)) }
            .map { id in
                let state = client.entities.state(id)
                let deviceClass = state?.attributes["device_class"]?.stringValue
                return Candidate(id: id, name: state?.friendlyName ?? id,
                                 symbol: EntityIcon.symbol(icon: state?.attributes["icon"]?.stringValue, state: state, entityID: id),
                                 isSensor: deviceClass.map(Self.sensorClasses.contains) ?? false)
            }
            .sorted {
                $0.isSensor != $1.isSensor ? $0.isSensor : $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }
}
