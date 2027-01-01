import SwiftUI

/// Fixed addresses of the project. The privacy policy URL is the one given in App Store
/// Connect; the same text is shown in the app (`PrivacyPolicyView`).
enum AppLinks {
    static let repository = URL(string: "https://github.com/Lmntrixpy/Hausmeister")!
    static let issues = URL(string: "https://github.com/Lmntrixpy/Hausmeister/issues")!
    static let privacyPolicy = URL(string: "https://github.com/Lmntrixpy/Hausmeister/blob/main/PRIVACY.md")!
}

/// The "About" section at the end of the settings.
struct AboutSection: View {
    var body: some View {
        Section {
            NavigationLink {
                AboutView()
            } label: {
                Label("Über Hausmeister", systemImage: "info.circle")
            }
            NavigationLink {
                PrivacyPolicyView()
            } label: {
                Label("Datenschutzerklärung", systemImage: "hand.raised")
            }
            Link(destination: AppLinks.repository) {
                Label("Quellcode auf GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
            }
        } header: {
            Text("Info")
        }
    }
}

struct AboutView: View {
    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    Image("WelcomeIcon")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 88, height: 88)
                        .accessibilityHidden(true)
                    Text(verbatim: "Hausmeister")
                        .font(.title2.bold())
                    Text("Version \(AppInfo.version) (\(AppInfo.build))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text("Deine Home-Assistant-Dashboards als echte iOS-App.")
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

            Section {
                Link(destination: AppLinks.repository) {
                    Label("Quellcode auf GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                }
                Link(destination: AppLinks.issues) {
                    Label("Fehler melden oder Idee vorschlagen", systemImage: "exclamationmark.bubble")
                }
                NavigationLink {
                    PrivacyPolicyView()
                } label: {
                    Label("Datenschutzerklärung", systemImage: "hand.raised")
                }
            }

            Section {
                Text("Hausmeister ist ein inoffizielles Community-Projekt und nicht mit Home Assistant, der Open Home Foundation oder Nabu Casa verbunden. „Home Assistant“ ist eine Marke der Open Home Foundation.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("Benutzerdefinierte Karten werden mit dem Home-Assistant-Frontend deines eigenen Servers dargestellt.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("Kameras in Echtzeit zeigt WebRTC (BSD, The WebRTC project authors). Der Lizenztext steht im GitHub-Repository unter „Third-party notices“.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("Die SSH-Shell nutzt Open-Source-Bibliotheken: SwiftTerm (MIT, Miguel de Icaza), Citadel (MIT, Orlandos), BigInt (MIT, Károly Lőrentey), SwiftNIO, SwiftNIO SSH, Swift Crypto, Swift Log, Swift Collections, Swift Atomics, Swift System und Swift ASN.1 (Apache 2.0, Apple und Mitwirkende) sowie bcrypt_pbkdf und Blowfish aus OpenBSD (BSD/ISC). This product includes software developed by Niels Provos.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Hinweise")
            }
        }
        .navigationTitle("Über Hausmeister")
        .navigationBarTitleDisplayMode(.inline)
    }
}

enum AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–" }
}
