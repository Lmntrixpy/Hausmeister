import HACore
import SwiftUI

/// What the event sheet shows: an existing event, or a new one to fill in.
enum CalendarEventTarget: Identifiable {
    case event(HACalendarEvent)
    case new(HACalendarEventDraft)

    var id: String {
        switch self {
        case .event(let event): event.id
        case .new: "new"
        }
    }
}

struct CalendarEventSheet: View {
    @Environment(\.dismiss) private var dismiss
    let target: CalendarEventTarget
    /// Called after every successful change.
    let onChange: () -> Void

    var body: some View {
        NavigationStack {
            Group {
                switch target {
                case .event(let event): CalendarEventDetails(event: event, onChange: finish)
                case .new(let draft): CalendarEventEditor(event: nil, draft: draft, onSaved: finish)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if case .new = target { Button("Abbrechen") { dismiss() } } else { Button("Fertig") { dismiss() } }
                }
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
    }

    private func finish() {
        onChange()
        dismiss()
    }
}

private struct CalendarEventDetails: View {
    @Environment(DashboardContext.self) private var context
    let event: HACalendarEvent
    let onChange: () -> Void
    @State private var confirmsDelete = false
    @State private var deleting = false
    @State private var error: String?

    var body: some View {
        // Without a uid Home Assistant cannot tell which event is meant.
        let features = event.uid == nil ? [] : HACalendarFeatures(context.entities.state(event.calendar))
        let draft = HACalendarEventDraft(event, timeZone: context.client.serverTimeZone)
        Form {
            Section {
                Text(event.summary).font(.title3.weight(.semibold)).textSelection(.enabled)
                Label(Self.dateText(draft), systemImage: "calendar")
                if let rule = draft.recurrence {
                    Label(RecurrenceText.summary(rule), systemImage: "repeat")
                } else if event.isRecurring || draft.customRule != nil {
                    Label("Wiederkehrend", systemImage: "repeat")
                }
                if let location = event.location, !location.isEmpty {
                    Label(location, systemImage: "mappin").textSelection(.enabled)
                }
                Label(context.name(nil, entityID: event.calendar), systemImage: "tray")
            } footer: {
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            }
            if let description = event.description, !description.isEmpty {
                Section("Beschreibung") { Text(description).textSelection(.enabled) }
            }
            if features.contains(.delete) {
                Section {
                    Button("Termin löschen", role: .destructive) { confirmsDelete = true }
                        .disabled(deleting)
                        .confirmationDialog(event.isRecurring ? "Dieser Termin gehört zu einer Serie." : "Termin löschen?",
                                            isPresented: $confirmsDelete, titleVisibility: .visible) {
                            if event.isRecurring {
                                Button("Nur diesen Termin löschen", role: .destructive) { delete(.thisEvent) }
                                Button("Diesen und alle folgenden löschen", role: .destructive) { delete(.thisAndFuture) }
                            } else {
                                Button("Löschen", role: .destructive) { delete(.thisEvent) }
                            }
                        }
                }
            }
        }
        .navigationTitle("Termin")
        .toolbar {
            if features.contains(.update) {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink("Bearbeiten") { CalendarEventEditor(event: event, draft: draft, onSaved: onChange) }
                }
            }
        }
    }

    private static func dateText(_ draft: HACalendarEventDraft) -> String {
        let sameDay = Calendar.current.isDate(draft.start, inSameDayAs: draft.end)
        let first = draft.start.formatted(date: .complete, time: draft.isAllDay ? .omitted : .shortened)
        if draft.isAllDay, sameDay { return first }
        return "\(first) – \(draft.end.formatted(date: sameDay ? .omitted : .complete, time: draft.isAllDay ? .omitted : .shortened))"
    }

    private func delete(_ range: HARecurrenceRange) {
        deleting = true
        error = nil
        Task {
            defer { deleting = false }
            do {
                try await context.client.deleteCalendarEvent(event, range: range)
                onChange()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// Creates or changes an event.
private struct CalendarEventEditor: View {
    @Environment(DashboardContext.self) private var context
    /// Nil creates an event.
    let event: HACalendarEvent?
    @State var draft: HACalendarEventDraft
    let onSaved: () -> Void
    @State private var saving = false
    @State private var error: String?
    @State private var asksRange = false

    var body: some View {
        Form {
            Section {
                TextField("Titel", text: $draft.summary)
                TextField("Ort", text: $draft.location)
            } footer: {
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            }
            Section {
                Toggle("Ganztägig", isOn: $draft.isAllDay)
                let parts: DatePickerComponents = draft.isAllDay ? .date : [.date, .hourAndMinute]
                DatePicker("Beginn", selection: Binding(get: { draft.start }, set: { draft.moveStart(to: $0) }), displayedComponents: parts)
                DatePicker("Ende", selection: $draft.end, displayedComponents: parts)
            } footer: {
                if !draft.hasValidDates { Text("Das Ende muss nach dem Beginn liegen.").foregroundStyle(.red) }
            }
            if draft.customRule != nil {
                Section { LabeledContent("Wiederholen", value: String(localized: "Benutzerdefiniert")) }
            } else {
                // Home Assistant keeps the rule of an event when none is sent, so an existing
                // series cannot be turned into a single event.
                RecurrenceEditor(rule: $draft.recurrence, start: draft.start, canBeNever: (event?.rrule ?? "").isEmpty)
            }
            Section("Beschreibung") {
                TextField("Beschreibung", text: $draft.description, axis: .vertical).lineLimit(3...)
            }
            if event == nil {
                Section {
                    Picker("Kalender", selection: $draft.calendar) {
                        ForEach(calendars, id: \.self) { Text(context.name(nil, entityID: $0)).tag($0) }
                    }
                }
            }
        }
        .disabled(saving)
        .navigationTitle(event == nil ? "Neuer Termin" : "Termin bearbeiten")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Sichern") {
                    if event?.isRecurring == true { asksRange = true } else { save(.thisEvent) }
                }
                .disabled(saving || !draft.isValid)
                .confirmationDialog("Dieser Termin gehört zu einer Serie.", isPresented: $asksRange, titleVisibility: .visible) {
                    Button("Nur diesen Termin ändern") { save(.thisEvent) }
                    Button("Diesen und alle folgenden ändern") { save(.thisAndFuture) }
                }
            }
        }
    }

    private var calendars: [String] {
        context.entities.entityIDs.filter {
            HAEntityID.domain(of: $0) == "calendar" && context.client.registry.entities[$0]?.isHidden != true
                && HACalendarFeatures(context.entities.state($0)).contains(.create) || $0 == draft.calendar
        }
    }

    private func save(_ range: HARecurrenceRange) {
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do {
                if let event {
                    try await context.client.updateCalendarEvent(event, to: draft, range: range)
                } else {
                    try await context.client.createCalendarEvent(draft)
                }
                onSaved()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

private struct RecurrenceEditor: View {
    private enum EndKind { case never, after, on }

    @Binding var rule: HARecurrenceRule?
    let start: Date
    let canBeNever: Bool

    var body: some View {
        Section {
            Picker("Wiederholen", selection: Binding(get: { rule?.frequency }, set: { new in
                rule = new.map { HARecurrenceRule(frequency: $0, end: rule?.end ?? .never) }
            })) {
                if canBeNever { Text("Nie").tag(HARecurrenceRule.Frequency?.none) }
                ForEach(HARecurrenceRule.Frequency.allCases) { Text(RecurrenceText.title($0)).tag(Optional($0)) }
            }
            if let current = rule {
                Stepper(RecurrenceText.interval(current), value: Binding(get: { current.interval }, set: { rule?.interval = $0 }), in: 1...99)
                if current.frequency == .weekly { weekdays(current) }
                endControls(current)
            }
        }
    }

    private func weekdays(_ current: HARecurrenceRule) -> some View {
        let calendar = Calendar.current
        let chosen = current.weekdays.isEmpty ? [calendar.component(.weekday, from: start)] : current.weekdays
        return HStack(spacing: 6) {
            ForEach(0..<7, id: \.self) { offset in
                let day = (calendar.firstWeekday - 1 + offset) % 7 + 1
                let isOn = chosen.contains(day)
                Button {
                    var new = chosen
                    if isOn { new.remove(day) } else { new.insert(day) }
                    // At least one day; none means the day of the start.
                    rule?.weekdays = new
                } label: {
                    Text(calendar.veryShortStandaloneWeekdaySymbols[day - 1])
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isOn ? Color.white : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary.opacity(0.15)), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(calendar.standaloneWeekdaySymbols[day - 1])
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    @ViewBuilder
    private func endControls(_ current: HARecurrenceRule) -> some View {
        let kind: EndKind = switch current.end {
        case .never: .never
        case .after: .after
        case .on: .on
        }
        Picker("Endet", selection: Binding(get: { kind }, set: { new in
            switch new {
            case .never: rule?.end = .never
            case .after: rule?.end = .after(10)
            case .on: rule?.end = .on(Calendar.current.date(byAdding: .month, value: 3, to: start) ?? start)
            }
        })) {
            Text("Nie").tag(EndKind.never)
            Text("Nach Anzahl").tag(EndKind.after)
            Text("An einem Tag").tag(EndKind.on)
        }
        switch current.end {
        case .never: EmptyView()
        case .after(let count):
            Stepper("\(count) Termine", value: Binding(get: { count }, set: { rule?.end = .after($0) }), in: 1...999)
        case .on(let date):
            DatePicker("Letzter Tag", selection: Binding(get: { date }, set: { rule?.end = .on($0) }), displayedComponents: .date)
        }
    }
}

/// Recurrence rules in words.
enum RecurrenceText {
    static func title(_ frequency: HARecurrenceRule.Frequency) -> String {
        switch frequency {
        case .daily: String(localized: "Täglich")
        case .weekly: String(localized: "Wöchentlich")
        case .monthly: String(localized: "Monatlich")
        case .yearly: String(localized: "Jährlich")
        }
    }

    static func interval(_ rule: HARecurrenceRule) -> String {
        guard rule.interval > 1 else { return title(rule.frequency) }
        return switch rule.frequency {
        case .daily: String(localized: "Alle \(rule.interval) Tage")
        case .weekly: String(localized: "Alle \(rule.interval) Wochen")
        case .monthly: String(localized: "Alle \(rule.interval) Monate")
        case .yearly: String(localized: "Alle \(rule.interval) Jahre")
        }
    }

    /// "Alle 2 Wochen · Mo., Do. · bis 31. März 2027"
    static func summary(_ rule: HARecurrenceRule) -> String {
        var parts = [interval(rule)]
        if !rule.weekdays.isEmpty {
            let symbols = Calendar.current.shortStandaloneWeekdaySymbols
            parts.append(rule.weekdays.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }.map { symbols[$0 - 1] }.joined(separator: ", "))
        }
        switch rule.end {
        case .never: break
        case .after(let count): parts.append(String(localized: "\(count) Termine"))
        case .on(let date): parts.append(String(localized: "bis \(date.formatted(date: .long, time: .omitted))"))
        }
        return parts.joined(separator: " · ")
    }
}
