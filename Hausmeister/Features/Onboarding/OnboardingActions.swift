import SwiftUI

/// The bottom of an onboarding step: one prominent primary button and an optional quiet
/// secondary action below it. Drawn without row background or separators so it reads as
/// the step's call to action rather than another form row.
struct OnboardingActions: View {
    let title: LocalizedStringKey
    let isEnabled: Bool
    let action: () -> Void
    var secondaryTitle: LocalizedStringKey?
    var secondaryAction: (() -> Void)?

    var body: some View {
        Section {
            VStack(spacing: 14) {
                Button(action: action) {
                    Text(title)
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .disabled(!isEnabled)

                if let secondaryTitle, let secondaryAction {
                    Button(secondaryTitle, action: secondaryAction)
                        .font(.subheadline)
                        .buttonStyle(.borderless)
                        .disabled(!isEnabled)
                }
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
        }
    }
}

extension View {
    /// Keeps a form at a readable width on wide screens (iPad) by centring it. On narrow
    /// screens it leaves the system margins alone: a zero content margin would remove the
    /// inset of the grouped form and push its rows to the screen edges.
    func readableFormWidth(_ width: CGFloat, maxWidth: CGFloat = 600) -> some View {
        modifier(ReadableFormWidth(inset: width > maxWidth + 80 ? (width - maxWidth) / 2 : nil))
    }
}

private struct ReadableFormWidth: ViewModifier {
    let inset: CGFloat?

    func body(content: Content) -> some View {
        if let inset {
            content.contentMargins(.horizontal, inset, for: .scrollContent)
        } else {
            content
        }
    }
}
