import HACore
import SwiftUI

/// App lock: after a cold launch, or after the chosen time in the background, the app is
/// covered until Face ID / Touch ID / the device code succeeds. While it is not active it is
/// covered as well, so the app switcher shows no dashboards.
@MainActor
@Observable
final class AppLockController {
    var settings: AppLockSettings {
        didSet { settings.save() }
    }
    private(set) var isLocked: Bool
    private(set) var isAuthenticating = false
    @ObservationIgnored private var backgroundedAt: Date?

    init() {
        let settings = AppLockSettings.load()
        self.settings = settings
        isLocked = settings.requiresUnlock(backgroundedAt: nil, now: .now)
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .background:
            if !isLocked { backgroundedAt = .now }
        case .active:
            if let backgroundedAt, settings.requiresUnlock(backgroundedAt: backgroundedAt, now: .now) { isLocked = true }
            backgroundedAt = nil
            if isLocked { Task { await unlock() } }
        default:
            break
        }
    }

    func unlock() async {
        guard isLocked, !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }
        if await DeviceAuthentication.authenticate(reason: String(localized: "Hausmeister entsperren")) {
            isLocked = false
        }
    }

    /// Turning the lock on needs one successful check, so nobody locks themselves out.
    func setEnabled(_ enabled: Bool) async {
        if enabled {
            guard await DeviceAuthentication.authenticate(reason: String(localized: "App-Sperre einschalten")) else { return }
        }
        settings.isEnabled = enabled
    }
}

/// Covers the app while it is locked or in the app switcher.
struct AppLockCover: ViewModifier {
    @Environment(AppLockController.self) private var lock
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content.overlay {
            if lock.isLocked || (lock.settings.isEnabled && scenePhase != .active) {
                AppLockScreen()
                    .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.2), value: lock.isLocked)
    }
}

private struct AppLockScreen: View {
    @Environment(AppLockController.self) private var lock

    var body: some View {
        VStack(spacing: 20) {
            Image("WelcomeIcon")
                .resizable()
                .frame(width: 88, height: 88)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .accessibilityHidden(true)
            Text("Hausmeister ist gesperrt")
                .font(.title3.weight(.semibold))
            if lock.isLocked {
                Button {
                    Task { await lock.unlock() }
                } label: {
                    Label("Entsperren", systemImage: DeviceAuthentication.symbol)
                        .frame(minWidth: 160)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(lock.isAuthenticating)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThickMaterial)
    }
}

extension View {
    func appLockCover() -> some View { modifier(AppLockCover()) }
}

struct AppLockSettingsView: View {
    @Environment(AppLockController.self) private var lock

    var body: some View {
        @Bindable var lock = lock
        Form {
            Section {
                Toggle(isOn: Binding(get: { lock.settings.isEnabled }, set: { value in Task { await lock.setEnabled(value) } })) {
                    Label("Mit \(DeviceAuthentication.methodName) schützen", systemImage: DeviceAuthentication.symbol)
                }
                .disabled(!DeviceAuthentication.isAvailable && !lock.settings.isEnabled)
                if lock.settings.isEnabled {
                    Picker("Sperren", selection: $lock.settings.graceMinutes) {
                        ForEach(AppLockSettings.graceChoices, id: \.self) { minutes in
                            Text(minutes == 0 ? String(localized: "Sofort") : String(localized: "Nach \(minutes) Min.")).tag(minutes)
                        }
                    }
                }
            } footer: {
                if DeviceAuthentication.isAvailable {
                    Text("Beim Öffnen fragt die App nach \(DeviceAuthentication.methodName) oder dem Gerätecode. Widgets, Steuerelemente und Kurzbefehle funktionieren weiterhin ohne Entsperren.")
                } else {
                    Text("Richte zuerst in den iOS-Einstellungen einen Gerätecode ein.")
                }
            }
        }
        .navigationTitle("App-Sperre")
    }
}
