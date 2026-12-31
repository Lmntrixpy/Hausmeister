import SwiftUI

/// Shown once, before the very first connection: what the app does, in the style of the
/// system welcome screens (icon, title, three features, one button).
struct WelcomeView: View {
    static let seenKey = "Hausmeister.welcomeSeen"
    let onDemo: () -> Void
    let onContinue: () -> Void
    @State private var appeared = false

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 40)
                    Image("WelcomeIcon")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 112, height: 112)
                        .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
                        .scaleEffect(appeared ? 1 : 0.85)
                        .opacity(appeared ? 1 : 0)
                        .accessibilityHidden(true)
                    Text("Willkommen bei Hausmeister")
                        .font(.largeTitle.bold())
                        .multilineTextAlignment(.center)
                        .padding(.top, 28)
                    Text("Deine Home-Assistant-Dashboards als echte iOS-App.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 8)
                    VStack(alignment: .leading, spacing: 26) {
                        feature("square.grid.2x2.fill", color: .blue,
                                title: "Deine Dashboards, nativ",
                                text: "Ansichten, Bereiche und Karten kommen direkt aus Home Assistant, mit Layout und Reihenfolge.")
                        feature("bolt.fill", color: .orange,
                                title: "Live und echt",
                                text: "Zustände aktualisieren sich sofort. Schalten, Dimmen und Szenen laufen über Home Assistant.")
                        feature("lock.shield.fill", color: .green,
                                title: "Dein Server, deine Daten",
                                text: "Die App verbindet sich nur mit deinem Home Assistant. Zugangsdaten liegen im Schlüsselbund.")
                    }
                    .padding(.top, 44)
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? 0 : 12)
                    Spacer(minLength: 40)
                }
                .padding(.horizontal, 32)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height - 120)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 6) {
                    Button(action: onContinue) {
                        Text("Weiter")
                            .font(.headline)
                            .frame(maxWidth: 420)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    Button(action: onDemo) {
                        Text("Demo ohne Server ausprobieren")
                            .font(.subheadline)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                    }
                }
                .padding(.horizontal, 32)
                .padding(.bottom, 16)
            }
        }
        .onAppear {
            withAnimation(.spring(duration: 0.7, bounce: 0.25).delay(0.1)) { appeared = true }
        }
    }

    private func feature(_ symbol: String, color: Color, title: LocalizedStringKey, text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 18) {
            Image(systemName: symbol)
                .font(.title)
                .foregroundStyle(color.gradient)
                .frame(width: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
