import HACore
import SwiftUI

@main
struct HausmeisterWatchApp: App {
    @State private var model = WatchModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                .task { model.activate() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.requestContextIfNeeded() }
        }
    }
}

/// Navigation targets of the watch app.
enum WatchRoute: Hashable {
    case entity(String)
    case list(title: String, ids: [String])
    case areas
    case search
    case assist
}

struct ContentView: View {
    @Environment(WatchModel.self) private var model
    @State private var path: [WatchRoute] = []

    private func open(_ url: URL) {
        if case .entity(let id) = HADeepLink(url: url), model.isSignedIn {
            if let home = HADeepLink.home(of: url), home != model.server?.id {
                // A complication of a home that is gone must not open another one's entity.
                guard model.homes.contains(where: { $0.id == home }) else { return }
                model.open(home: home)
            }
            path = [.entity(id)]
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if model.isSignedIn {
                    HomeView(path: $path)
                } else {
                    SetupView()
                }
            }
            .navigationDestination(for: WatchRoute.self) { route in
                switch route {
                case .entity(let id): EntityDetailView(entityID: id)
                case .list(let title, let ids): EntityListView(title: title, ids: ids, path: $path)
                case .areas: AreasView()
                case .search: SearchView(path: $path)
                case .assist: AssistView()
                }
            }
        }
        // hausmeister://entity/<id> from complications (and the simulator) opens the details.
        .onOpenURL(perform: open)
        #if DEBUG
        // Simulator testing (watchOS simulators cannot open URLs):
        // xcrun simctl launch <watch> <bundle id> -HausmeisterOpenURL hausmeister://entity/<id>
        .task {
            if let link = UserDefaults.standard.string(forKey: "HausmeisterOpenURL"), let url = URL(string: link) { open(url) }
        }
        #endif
        .alert("Aktion fehlgeschlagen", isPresented: Binding(
            get: { model.actionError != nil },
            set: { if !$0 { model.actionError = nil } }
        )) {
            Button("OK") { model.actionError = nil }
        } message: {
            Text(model.actionError ?? "")
        }
    }
}

/// Before the iPhone has sent a server: explains where to sign in.
struct SetupView: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: "iphone.and.arrow.forward")
                    .font(.system(size: 36))
                    .foregroundStyle(.tint)
                Text(model.server == nil ? "Mit dem iPhone verbinden" : "Erneut anmelden")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text(model.server == nil
                     ? "Öffne Hausmeister auf dem iPhone und melde dich bei Home Assistant an. Die Watch übernimmt Server und Anmeldung automatisch."
                     : "Die Anmeldung ist abgelaufen. Öffne Hausmeister auf dem iPhone und melde dich neu an.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal)
        }
        .navigationTitle("Hausmeister")
    }
}
