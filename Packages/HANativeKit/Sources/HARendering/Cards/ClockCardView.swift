import HACore
import HADashboard
import SwiftUI

/// `type: clock` – digital or analog clock (`clock_size`, `show_seconds`, `time_format`, `time_zone`).
struct ClockCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let seconds = card["show_seconds"]?.boolValue ?? false
        let analog = card["clock_style"]?.stringValue == "analog"
        let size = card["clock_size"]?.stringValue ?? "small"
        let timeZone = card["time_zone"]?.stringValue.flatMap(TimeZone.init(identifier:)) ?? .current
        TimelineView(.periodic(from: .now, by: seconds || analog ? 1 : 15)) { timeline in
            VStack(spacing: 4) {
                if let title = card["title"]?.stringValue {
                    Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                }
                if analog {
                    AnalogClock(date: timeline.date, timeZone: timeZone, showSeconds: seconds)
                } else {
                    Text(Self.text(timeline.date, seconds: seconds, timeZone: timeZone, format: card["time_format"]?.stringValue))
                        .font(.system(size: size == "large" ? 64 : size == "medium" ? 44 : 28, weight: .semibold, design: .rounded).monospacedDigit())
                        .minimumScaleFactor(0.4)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .cardSurface(padding: 12)
        .accessibilityElement(children: .combine)
    }

    static func text(_ date: Date, seconds: Bool, timeZone: TimeZone, format: String?) -> String {
        var style = Date.FormatStyle(date: .omitted, time: seconds ? .standard : .shortened)
        style.timeZone = timeZone
        switch format {
        case "24": style = style.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        case "12": style = style.hour(.defaultDigits(amPM: .abbreviated)).minute(.twoDigits)
        default: break
        }
        if seconds, format != nil { style = style.second(.twoDigits) }
        return date.formatted(style)
    }
}

private struct AnalogClock: View {
    let date: Date
    let timeZone: TimeZone
    let showSeconds: Bool

    var body: some View {
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.hour, .minute, .second], from: date)
        let minutes = Double(c.minute ?? 0) + Double(c.second ?? 0) / 60
        let hours = Double((c.hour ?? 0) % 12) + minutes / 60
        return Canvas { context, size in
            let r = min(size.width, size.height) / 2 - 2
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            context.stroke(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)), with: .color(.secondary.opacity(0.4)), lineWidth: 2)
            for tick in 0..<12 {
                let a = Double(tick) / 12 * 2 * .pi
                var p = Path()
                p.move(to: CGPoint(x: center.x + sin(a) * r * 0.85, y: center.y - cos(a) * r * 0.85))
                p.addLine(to: CGPoint(x: center.x + sin(a) * r * 0.95, y: center.y - cos(a) * r * 0.95))
                context.stroke(p, with: .color(.secondary), lineWidth: 2)
            }
            func hand(_ fraction: Double, _ length: Double, _ width: Double, _ color: Color) {
                let a = fraction * 2 * .pi
                var p = Path()
                p.move(to: center)
                p.addLine(to: CGPoint(x: center.x + sin(a) * r * length, y: center.y - cos(a) * r * length))
                context.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
            hand(hours / 12, 0.5, 4, .primary)
            hand(minutes / 60, 0.75, 3, .primary)
            if showSeconds { hand(Double(c.second ?? 0) / 60, 0.85, 1.5, .red) }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
