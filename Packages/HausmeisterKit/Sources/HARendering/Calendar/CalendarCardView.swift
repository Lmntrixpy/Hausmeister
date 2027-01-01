import HACore
import HADashboard
import SwiftUI

/// `type: calendar` – native agenda list. `initial_view` list views show their range
/// (listWeek = current week, else 7 days); grid views (dayGridMonth, …) show the agenda of
/// the next 30 days, since a month grid does not fit a phone card.
struct CalendarCardView: View {
    let card: CardConfig

    var body: some View {
        CalendarAgenda(entityIDs: (card["entities"]?.arrayValue ?? []).compactMap { $0.stringValue ?? $0["entity"]?.stringValue },
                       initialView: card["initial_view"]?.stringValue, title: card["title"]?.stringValue)
            .cardSurface(padding: 14)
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

/// The events of some calendars by day. A tap opens an event; where a calendar supports it,
/// events can be added, changed and deleted. Used by the card and the entity details.
struct CalendarAgenda: View {
    @Environment(DashboardContext.self) private var context
    let entityIDs: [String]
    let initialView: String?
    var title: String?
    /// False inside a scrolling form, which shows all events.
    var scrolls = true

    @State private var events: [HACalendarEvent] = []
    @State private var error: String?
    @State private var loaded = false
    @State private var target: CalendarEventTarget?
    /// Incremented after the user changed something.
    @State private var changes = 0

    var body: some View {
        let creatable = entityIDs.first { HACalendarFeatures(context.entities.state($0)).contains(.create) }
        VStack(alignment: .leading, spacing: 8) {
            if title != nil || creatable != nil {
                HStack {
                    if let title { Text(title).font(.headline) }
                    Spacer()
                    if let creatable {
                        Button { target = .new(HACalendarEventDraft(calendar: creatable)) } label: { Image(systemName: "plus") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Termin hinzufügen")
                    }
                }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.red)
            } else if loaded && events.isEmpty {
                Text("Keine Termine").font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !loaded {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if scrolls {
                ScrollView { days }.scrollIndicators(.hidden)
            } else {
                days
            }
        }
        .task(id: "\(entityIDs)|\(context.client.connectionEpoch)|\(changes)") {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(900))
            }
        }
        .sheet(item: $target) { target in
            CalendarEventSheet(target: target) { changes += 1 }
        }
    }

    private var days: some View {
        let days = Dictionary(grouping: events) { Calendar.current.startOfDay(for: $0.start) }
        return LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(days.keys.sorted(), id: \.self) { day in
                VStack(alignment: .leading, spacing: 4) {
                    Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(days[day] ?? []) { event in
                        Button { target = .event(event) } label: {
                            CalendarEventRow(event: event, color: CalendarCardView.color(for: event.calendar, in: entityIDs))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func load() async {
        let (start, end) = CalendarCardView.range(view: initialView)
        do {
            let result = try await context.client.calendarEvents(entityIDs: entityIDs, start: start, end: end)
            guard !Task.isCancelled else { return }
            events = result
            error = nil
        } catch {
            guard !Task.isCancelled else { return }
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        loaded = true
    }
}

private struct CalendarEventRow: View {
    let event: HACalendarEvent
    let color: Color

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 4)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(event.summary).font(.subheadline.weight(.medium))
                    if event.isRecurring {
                        Image(systemName: "repeat").font(.caption2).foregroundStyle(.secondary).accessibilityLabel("Wiederkehrend")
                    }
                }
                Text(event.isAllDay ? "Ganztägig" : "\(event.start.formatted(date: .omitted, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
                if let location = event.location, !location.isEmpty {
                    Label(location, systemImage: "mappin").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}
