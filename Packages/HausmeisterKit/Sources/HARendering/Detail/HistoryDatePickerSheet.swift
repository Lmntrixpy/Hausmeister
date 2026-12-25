import SwiftUI

/// Choosing the time span of a history view: one day (optionally only part of it) or a
/// span with start and end date and time. Nothing in the future can be chosen.
struct HistoryDatePickerSheet: View {
    enum Mode: String, CaseIterable, Identifiable {
        case day, span
        var id: String { rawValue }
        var title: String {
            switch self {
            case .day: String(localized: "Tag")
            case .span: String(localized: "Zeitraum")
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    /// Only dates (the energy period has no time of day).
    var showsTime = true
    let apply: (HistoryWindow) -> Void

    @State private var mode: Mode
    @State private var day: Date
    @State private var limitTime = false
    @State private var from: Date
    @State private var to: Date
    @State private var start: Date
    @State private var end: Date

    init(window: HistoryWindow, showsTime: Bool = true, apply: @escaping (HistoryWindow) -> Void) {
        self.showsTime = showsTime
        self.apply = apply
        let calendar = Calendar.current
        let isWholeDay = calendar.startOfDay(for: window.start) == window.start && window.duration >= 86399 && window.duration <= 86401
        _mode = State(initialValue: window.preset == nil && !isWholeDay ? .span : .day)
        _day = State(initialValue: window.preset == nil ? window.start : Date())
        _from = State(initialValue: calendar.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date())
        _to = State(initialValue: calendar.date(bySettingHour: 18, minute: 0, second: 0, of: Date()) ?? Date())
        _start = State(initialValue: window.start)
        _end = State(initialValue: window.end)
    }

    private var result: HistoryWindow {
        let calendar = Calendar.current
        switch mode {
        case .day:
            guard showsTime, limitTime else { return .day(day) }
            return .day(day, from: calendar.dateComponents([.hour, .minute], from: from), to: calendar.dateComponents([.hour, .minute], from: to))
        case .span:
            guard !showsTime else { return HistoryWindow(start: start, end: min(end, Date())) }
            let first = calendar.startOfDay(for: start)
            let last = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end)) ?? end
            return HistoryWindow(start: first, end: min(last, Date()))
        }
    }

    private var isValid: Bool { result.duration > 0 }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Art", selection: $mode) {
                        ForEach(Mode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                switch mode {
                case .day:
                    Section {
                        DatePicker("Tag", selection: $day, in: ...Date(), displayedComponents: .date)
                            .datePickerStyle(.graphical)
                    }
                    if showsTime {
                        Section {
                            Toggle("Nur eine Uhrzeit", isOn: $limitTime.animation())
                            if limitTime {
                                DatePicker("Von", selection: $from, displayedComponents: .hourAndMinute)
                                DatePicker("Bis", selection: $to, displayedComponents: .hourAndMinute)
                            }
                        } footer: {
                            if limitTime {
                                Text("Liegt „Bis“ vor „Von“, reicht der Zeitraum bis Mitternacht.")
                            }
                        }
                    }
                case .span:
                    Section {
                        DatePicker("Beginn", selection: $start, in: ...Date(),
                                   displayedComponents: showsTime ? [.date, .hourAndMinute] : .date)
                        DatePicker("Ende", selection: $end, in: start...Date(),
                                   displayedComponents: showsTime ? [.date, .hourAndMinute] : .date)
                    } footer: {
                        if !isValid { Text("Das Ende muss nach dem Beginn liegen.") }
                    }
                    Section("Schnellauswahl") {
                        quickSpan(String(localized: "Gestern"), days: 1, offset: 1)
                        quickSpan(String(localized: "Letzte 7 Tage"), days: 7, offset: 0)
                        quickSpan(String(localized: "Letzte 30 Tage"), days: 30, offset: 0)
                        quickSpan(String(localized: "Letzte 365 Tage"), days: 365, offset: 0)
                    }
                }
            }
            .navigationTitle("Datum wählen")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Anzeigen") {
                        apply(result)
                        dismiss()
                    }
                    .disabled(!isValid)
                }
            }
        }
        .presentationDetents([.large])
    }

    /// Fills start and end with whole days ending `offset` days ago (0 = up to now).
    private func quickSpan(_ title: String, days: Int, offset: Int) -> some View {
        Button(title) {
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: Date())
            if offset == 0 {
                end = Date()
                start = calendar.date(byAdding: .day, value: -days, to: end) ?? end
            } else {
                end = calendar.date(byAdding: .day, value: 1 - offset, to: today) ?? today
                start = calendar.date(byAdding: .day, value: -days, to: end) ?? end
                if !showsTime { end = end.addingTimeInterval(-1) }
            }
        }
    }
}
