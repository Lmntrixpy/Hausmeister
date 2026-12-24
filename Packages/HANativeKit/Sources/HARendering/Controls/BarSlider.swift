import SwiftUI

/// Thick rounded slider as used by Mushroom and Bubble cards.
///
/// `value` always comes from Home Assistant. While dragging, the local value is shown;
/// after release, `onCommit` runs the service call and the slider keeps showing the
/// committed value until the server state changes (at most 4 s) – visual feedback only.
struct BarSlider: View {
    let value: Double
    var range: ClosedRange<Double> = 0...100
    var step: Double = 1
    var tint: Color = .accentColor
    var height: CGFloat = 42
    var cornerRadius: CGFloat = 12
    var isEnabled = true
    /// Optional custom track fill (e.g. colour temperature gradient).
    var track: AnyShapeStyle?
    var label: String = ""
    let onCommit: (Double) -> Void

    @State private var dragValue: Double?
    @State private var committed: Double?
    @State private var committedAt: Date?

    private var shown: Double { dragValue ?? committed ?? value }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let fraction = range.upperBound > range.lowerBound ? (shown - range.lowerBound) / (range.upperBound - range.lowerBound) : 0
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(track ?? AnyShapeStyle(tint.opacity(0.2)))
                if track == nil {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(tint)
                        .frame(width: max(0, min(width, width * fraction)))
                } else {
                    Capsule()
                        .fill(.white)
                        .shadow(radius: 1)
                        .frame(width: 6, height: height * 0.6)
                        .offset(x: max(0, min(width - 6, width * fraction - 3)))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        guard isEnabled else { return }
                        dragValue = snapped(gesture.location.x / max(width, 1))
                    }
                    .onEnded { gesture in
                        guard isEnabled else { return }
                        let final = snapped(gesture.location.x / max(width, 1))
                        dragValue = nil
                        committed = final
                        committedAt = .now
                        onCommit(final)
                    }
            )
        }
        .frame(height: height)
        .opacity(isEnabled ? 1 : 0.45)
        .animation(.snappy(duration: 0.2), value: committed)
        .onChange(of: value) { committed = nil }
        .task(id: committedAt) {
            guard committedAt != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            committed = nil
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(Int(shown.rounded()))")
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }
            let delta = max(step, (range.upperBound - range.lowerBound) / 10)
            let next = min(max(shown + (direction == .increment ? delta : -delta), range.lowerBound), range.upperBound)
            committed = next
            committedAt = .now
            onCommit(next)
        }
    }

    private func snapped(_ fraction: Double) -> Double {
        let clamped = min(max(fraction, 0), 1)
        let raw = range.lowerBound + clamped * (range.upperBound - range.lowerBound)
        return min(max((raw / step).rounded() * step, range.lowerBound), range.upperBound)
    }
}
