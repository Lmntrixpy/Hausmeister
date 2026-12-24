import HACore
import HADashboard
import SwiftUI

/// `type: calendar` – native agenda list. `initial_view` list views show their range
/// (listWeek = current week, else 7 days); grid views (dayGridMonth, …) show the agenda of
/// the next 30 days, since a month grid does not fit a phone card.
struct CalendarCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var events: [HACalendarEvent] = []
    @State private var error: String?
    @State private var loaded = false

    var body: some View {
        let entityIDs = (card["entities"]?.arrayValue ?? []).compactMap { $0.stringValue ?? $0["entity"]?.stringValue }
        let days = Dictionary(grouping: events) { Calendar.current.startOfDay(for: $0.start) }
        VStack(alignment: .leading, spacing: 8) {
            if let title = card["title"]?.stringValue {
                Text(title).font(.headline)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.red)
            } else if loaded && events.isEmpty {
                Text("Keine Termine").font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !loaded {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(days.keys.sorted(), id: \.self) { day in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            ForEach(days[day] ?? []) { event in
                                CalendarEventRow(event: event, color: Self.color(for: event.calendar, in: entityIDs))
                            }
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .cardSurface(padding: 14)
        .task(id: "\(entityIDs)|\(context.client.connectionEpoch)") {
            while !Task.isCancelled {
                await load(entityIDs)
                try? await Task.sleep(for: .seconds(900))
            }
        }
    }

    private func load(_ ids: [String]) async {
        let (start, end) = Self.range(view: card["initial_view"]?.stringValue)
        do {
            events = try await context.client.calendarEvents(entityIDs: ids, start: start, end: end)
            error = nil
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        loaded = true
    }

    static func range(view: String?, now: Date = .now, calendar: Calendar = .current) -> (Date, Date) {
        let today = calendar.startOfDay(for: now)
        switch view {
        case "listWeek":
            let week = calendar.dateInterval(of: .weekOfYear, for: now)
            return (today, week?.end ?? today.addingTimeInterval(7 * 86400))
        case "listDay":
            return (today, calendar.date(byAdding: .day, value: 1, to: today)!)
        case "listMonth", "dayGridMonth", nil:
            return (today, calendar.date(byAdding: .day, value: 30, to: today)!)
        default:
            return (today, calendar.date(byAdding: .day, value: 7, to: today)!)
        }
    }

    static let palette: [Color] = [Color(hex: 0x44739E), Color(hex: 0x984EA3), Color(hex: 0x00D2D5), Color(hex: 0xFF7F00), Color(hex: 0xAF8D00)]

    static func color(for calendar: String, in ids: [String]) -> Color {
        palette[(ids.firstIndex(of: calendar) ?? 0) % palette.count]
    }
}

private struct CalendarEventRow: View {
    let event: HACalendarEvent
    let color: Color

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.summary).font(.subheadline.weight(.medium))
                Text(event.isAllDay ? "Ganztägig" : "\(event.start.formatted(date: .omitted, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
                if let location = event.location, !location.isEmpty {
                    Label(location, systemImage: "mappin").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}
