import HACore
import SwiftUI

/// Settings → Zuhause: the signed-in homes, switching, adding and signing out.
struct HomesSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var isAdding = false
    @State private var leaving: HAServerConfiguration?

    var body: some View {
        Form {
            Section {
                ForEach(app.homes) { home in
                    Button { app.open(home: home.id) } label: {
                        HStack {
                            HomeLabel(home: home)
                            Spacer()
                            if home.id == app.openHomeID {
                                Image(systemName: "checkmark").foregroundStyle(.tint).fontWeight(.semibold)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(home.id == app.openHomeID ? .isSelected : [])
                    .swipeActions {
                        Button("Abmelden", role: .destructive) { leaving = home }
                            .tint(.red)
                    }
                    .contextMenu {
                        Button("Abmelden", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { leaving = home }
                    }
                }
                Button("Zuhause hinzufügen", systemImage: "plus.circle.fill") { isAdding = true }
            } footer: {
                Text("Tippe auf ein Zuhause, um es zu öffnen. Widgets, Kurzbefehle und Mitteilungen funktionieren für alle, auch wenn gerade ein anderes geöffnet ist. Dashboards, Seitenleiste, Schnellaktionen und Watch-Favoriten hat jedes für sich.")
            }
            Section {
                ForEach(app.homes) { home in
                    NavigationLink { ServerAccessView(home: home) } label: {
                        LabeledContent { ServerAccessSummary(access: app.access(of: home)) } label: { Text(home.name) }
                    }
                }
            } header: {
                Text("Geschützter Zugang")
            } footer: {
                Text("Nur nötig, wenn dein Server ein Client-Zertifikat verlangt oder hinter einem Zugriffsproxy steht.")
            }
        }
        .navigationTitle("Zuhause")
        .sheet(isPresented: $isAdding) { OnboardingView(existingServer: nil, isAdding: true) }
        .signOutDialog(for: leaving, isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }))
    }
}

/// Name and address: two homes are often both called "Home".
struct HomeLabel: View {
    let home: HAServerConfiguration

    var body: some View {
        VStack(alignment: .leading) {
            Text(home.name)
            if let address = home.addressText, address != home.name {
                Text(address).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Sidebar row that names the open home and switches to another one. Only shown with several.
struct HomeSwitcher: View {
    @Environment(AppModel.self) private var app
    let current: UUID
    @State private var isAdding = false

    var body: some View {
        Menu {
            // Toggles instead of a picker: a menu shows their second text as a subtitle.
            ForEach(app.homes) { home in
                Toggle(isOn: Binding(get: { home.id == current }, set: { _ in app.open(home: home.id) })) {
                    Text(home.name)
                    if let address = home.addressText, address != home.name { Text(address) }
                }
            }
            Divider()
            Button("Zuhause hinzufügen", systemImage: "plus") { isAdding = true }
        } label: {
            HStack {
                Label {
                    if let home = app.homes.first(where: { $0.id == current }) { HomeLabel(home: home) }
                } icon: {
                    Image(systemName: "house")
                }
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Zuhause wechseln")
        .accessibilityValue(app.homes.first { $0.id == current }?.name ?? "")
        .sheet(isPresented: $isAdding) { OnboardingView(existingServer: nil, isAdding: true) }
    }
}

extension View {
    /// Asks before signing out of a home, and whether that is meant for all devices when the
    /// sign-in is shared through iCloud.
    func signOutDialog(for home: HAServerConfiguration?, isPresented: Binding<Bool>) -> some View {
        modifier(SignOutDialog(home: home, isPresented: isPresented))
    }
}

private struct SignOutDialog: ViewModifier {
    @Environment(AppModel.self) private var app
    let home: HAServerConfiguration?
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content.confirmationDialog(title, isPresented: $isPresented, titleVisibility: .visible, presenting: home) { home in
            if CloudSync.shared.isLoginShared(home) {
                Button("Nur auf diesem Gerät abmelden") { Task { await app.signOut(home, everywhere: false) } }
                Button("Auf allen Geräten abmelden", role: .destructive) { Task { await app.signOut(home) } }
            } else {
                Button("Abmelden", role: .destructive) { Task { await app.signOut(home) } }
            }
        } message: { home in
            if CloudSync.shared.isLoginShared(home) {
                Text("Diese Anmeldung liegt in iCloud und wird eventuell von deinen anderen Geräten genutzt. „Auf allen Geräten“ widerruft den Zugriffstoken auf dem Server.")
            } else {
                Text("Der Zugriffstoken wird auf dem Server widerrufen.")
            }
        }
    }

    private var title: Text {
        if app.homes.count > 1, let home { Text("Von „\(home.name)“ abmelden?") } else { Text("Von Home Assistant abmelden?") }
    }
}
