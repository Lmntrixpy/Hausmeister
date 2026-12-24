import HACore
import SwiftUI

/// Round tinted icon as used by tile cards and entity rows.
struct EntityIconBadge: View {
    let symbol: String
    let color: Color
    let isActive: Bool
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .medium))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(isActive ? color : .secondary)
            .frame(width: size, height: size)
            .background((isActive ? color : Color.secondary).opacity(isActive ? 0.2 : 0.12), in: Circle())
            .contentTransition(.symbolEffect(.replace))
    }
}
