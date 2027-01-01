import CoreTransferable
import HACore
import SwiftUI
import UniformTypeIdentifiers

/// An earlier span of the same length, drawn over the chosen one in the history.
enum HistoryComparison: Hashable, Sendable {
    /// The span right before.
    case previous
    case weekEarlier
    /// A start of the user's choice, kept as the distance so that it moves with the window.
    case earlier(by: TimeInterval)

    func window(for window: HistoryWindow, calendar: Calendar = .current) -> HistoryWindow {
        func daysEarlier(_ days: Int) -> Date { calendar.date(byAdding: .day, value: -days, to: window.start) ?? window.start.addingTimeInterval(-Double(days) * 86400) }
        let start: Date
        switch self {
        case .previous:
            // Whole days stay whole days when the clocks change.
            let days = (window.duration / 86400).rounded()
            start = days >= 1 && abs(window.duration - days * 86400) <= 3600 && calendar.startOfDay(for: window.start) == window.start
                ? daysEarlier(Int(days)) : window.start.addingTimeInterval(-window.duration)
        case .weekEarlier:
            start = daysEarlier(7)
        case .earlier(let distance):
            start = window.start.addingTimeInterval(-distance)
        }
        return HistoryWindow(start: start, end: start.addingTimeInterval(window.duration))
    }
}

/// What a history chart loaded for one span.
struct HistoryData: Equatable, Sendable {
    var history: [String: [HAHistoryPoint]] = [:]
    var statistics: [String: [HAStatisticPoint]] = [:]

    var isEmpty: Bool { history.values.allSatisfy(\.isEmpty) && statistics.values.allSatisfy(\.isEmpty) }

    /// The same values `distance` later, to lay them over another span.
    func shifted(by distance: TimeInterval) -> HistoryData {
        HistoryData(
            history: history.mapValues { $0.map { HAHistoryPoint(state: $0.state, lastChanged: $0.lastChanged + distance, attributes: $0.attributes) } },
            statistics: statistics.mapValues { $0.map {
                HAStatisticPoint(start: $0.start + distance, mean: $0.mean, min: $0.min, max: $0.max, sum: $0.sum, state: $0.state, change: $0.change)
            } })
    }
}

/// The loaded history as a CSV file, written when it is shared.
struct HistoryCSVFile: Transferable, Sendable {
    let entityIDs: [String]
    let data: HistoryData
    let start: Date
    let end: Date

    var name: String { HAHistoryExport.fileName(start: start, end: end) }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { file in
            // States aren't kept on the device: every export replaces the one before.
            let folder = FileManager.default.temporaryDirectory.appending(path: "history-export")
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appending(path: file.name)
            let csv = HAHistoryExport.csv(entityIDs: file.entityIDs, history: file.data.history, statistics: file.data.statistics, start: file.start, end: file.end)
            try Data(csv.utf8).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}

/// Menu with the span to compare with, and the export, below a history chart.
struct HistoryChartActions: View {
    let window: HistoryWindow
    @Binding var comparison: HistoryComparison?
    /// nil while there is nothing to share.
    let export: HistoryCSVFile?
    @State private var choosing = false

    var body: some View {
        HStack(spacing: 12) {
            Menu {
                Picker("Vergleichen mit", selection: $comparison) {
                    Text("Kein Vergleich").tag(HistoryComparison?.none)
                    Text("Vorheriger Zeitraum").tag(HistoryComparison?.some(.previous))
                    // The same as the previous one for a week.
                    if abs(window.duration - 7 * 86400) > 3600 { Text("Eine Woche früher").tag(HistoryComparison?.some(.weekEarlier)) }
                }
                Button("Eigener Zeitraum", systemImage: "calendar") { choosing = true }
            } label: {
                Label(comparison.map { HistoryRangeControls.label($0.window(for: window)) } ?? String(localized: "Vergleichen"),
                      systemImage: "arrow.left.arrow.right")
                    .lineLimit(1)
            }
            .accessibilityLabel("Vergleichen mit")
            .accessibilityValue(comparison.map { HistoryRangeControls.label($0.window(for: window)) } ?? "")
            Spacer(minLength: 0)
            if let export {
                ShareLink(item: export, preview: SharePreview(export.name, image: Image(systemName: "tablecells"))) {
                    Label("Als CSV teilen", systemImage: "square.and.arrow.up")
                }
                .labelStyle(.iconOnly)
            }
        }
        .font(.footnote)
        .buttonStyle(.borderless)
        .sheet(isPresented: $choosing) {
            ComparisonDateSheet(window: window, initial: (comparison ?? .previous).window(for: window).start) { start in
                comparison = .earlier(by: window.start.timeIntervalSince(start))
            }
        }
    }
}

/// Picks where the compared span starts; its length is the one of the chart.
private struct ComparisonDateSheet: View {
    @Environment(\.dismiss) private var dismiss
    let window: HistoryWindow
    @State var start: Date
    let apply: (Date) -> Void

    init(window: HistoryWindow, initial: Date, apply: @escaping (Date) -> Void) {
        self.window = window
        self.apply = apply
        _start = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Beginn", selection: $start, in: ...window.start)
                } footer: {
                    Text(HistoryRangeControls.label(HistoryWindow(start: start, end: start.addingTimeInterval(window.duration))))
                }
            }
            .navigationTitle("Vergleichszeitraum")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Übernehmen") {
                        apply(start)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
