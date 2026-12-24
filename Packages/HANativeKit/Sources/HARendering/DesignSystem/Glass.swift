import SwiftUI

/// Liquid Glass with a fallback. On iOS / macOS 26 and later these use the system glass
/// material; earlier systems get the closest classic material.
///
/// Following the Human Interface Guidelines, glass is only used for the navigation and
/// control layer that floats above content (view switcher, status and error capsules) –
/// never for the cards themselves, which are content.
extension View {
    /// A glass surface in `shape`. `tint` marks the selected or most important control;
    /// `interactive` lets the glass react to touches.
    @ViewBuilder
    public func glassSurface(in shape: some Shape = Capsule(), tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            glassEffect(Self.glass(tint: tint, interactive: interactive), in: shape)
        } else if let tint {
            background(tint.opacity(0.85), in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }

    @available(iOS 26.0, macOS 26.0, *)
    private static func glass(tint: Color?, interactive: Bool) -> Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }

    /// Ties the glass of this view to an identity, so it morphs when the identity moves to
    /// another view inside the same `GlassGroup`.
    @ViewBuilder
    public func glassID(_ id: some Hashable & Sendable, in namespace: Namespace.ID) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            glassEffectID(id, in: namespace)
        } else {
            self
        }
    }
}

/// Groups glass shapes so they blend and morph together (`GlassEffectContainer`).
public struct GlassGroup<Content: View>: View {
    let spacing: CGFloat?
    let content: Content

    public init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

/// `.glass` / `.glassProminent` button styles with bordered fallbacks.
public struct GlassButtonStyleModifier: ViewModifier {
    let prominent: Bool

    public func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            if prominent { content.buttonStyle(.glassProminent) } else { content.buttonStyle(.glass) }
        } else {
            if prominent { content.buttonStyle(.borderedProminent) } else { content.buttonStyle(.bordered) }
        }
    }
}

extension View {
    public func glassButtonStyle(prominent: Bool = false) -> some View {
        modifier(GlassButtonStyleModifier(prominent: prominent))
    }
}
