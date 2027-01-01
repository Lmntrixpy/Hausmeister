import HACore
import SwiftUI

/// The input fields of a script with its run button, for a `Form` or `List` inside a
/// navigation stack. Shows nothing for scripts without fields.
struct ScriptInputSection: View {
    let client: HomeAssistantClient
    let entityID: String
    var onRun: () -> Void = {}

    @State private var input = HAScriptInput(fields: [])
    @State private var running = false
    @State private var error: String?
    @State private var succeeded = 0

    var body: some View {
        let fields = client.fields(ofScript: entityID)
        let canRun = client.entities.state(entityID)?.scriptCanRun ?? false
        if !fields.isEmpty {
            Section {
                ForEach(input.fields) { field in
                    ScriptFieldRow(client: client, field: field, value: $input.values[field.key])
                }
                Button(action: run) {
                    HStack {
                        Label("Ausführen", systemImage: "play.fill")
                        if running { Spacer(); ProgressView() }
                    }
                }
                .disabled(running || !canRun || !input.invalid.isEmpty || input.fields.isEmpty)
                .sensoryFeedback(.success, trigger: succeeded)
                // Also runs when coming back from a selection page, and when the script was changed:
                // what was entered stays.
                .onChange(of: fields, initial: true) { _, new in
                    if input.fields != new { input = HAScriptInput(fields: new, values: input.values) }
                }
            } header: {
                Text("Eingaben")
            } footer: {
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                } else if let missing = input.invalid.first {
                    Text("Es fehlt ein gültiger Wert für „\(missing.name)“.")
                }
            }
        }
    }

    private func run() {
        running = true
        error = nil
        Task {
            defer { running = false }
            do {
                try await client.callService(HARunnableKind.runScript(entityID, variables: input.variables))
                succeeded += 1
                onRun()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// The form on its own, for the run button in a list.
struct ScriptInputSheet: View {
    let client: HomeAssistantClient
    let entityID: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                ScriptInputSection(client: client, entityID: entityID) { dismiss() }
            }
            .navigationTitle(client.entities.state(entityID)?.friendlyName ?? entityID)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// One field: name, control and explanation.
private struct ScriptFieldRow: View {
    let client: HomeAssistantClient
    let field: HAScriptField
    @Binding var value: JSONValue?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            control
            if let description = field.description {
                Text(description).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var title: String { field.isRequired ? "\(field.name) *" : field.name }
    private var prompt: Text? { field.example.map { Text(verbatim: $0) } }

    private var text: Binding<String> {
        Binding(get: { value?.stringCoerced ?? (value.flatMap { try? $0.serializedString(sortedKeys: true) } ?? "") },
                set: { value = $0.isEmpty ? nil : .string($0) })
    }

    @ViewBuilder
    private var control: some View {
        switch field.selector {
        case .text(_, password: true):
            labeled { SecureField(title, text: text, prompt: prompt) }
        case .text(let multiline, _):
            labeled { TextField(title, text: text, prompt: prompt, axis: multiline ? .vertical : .horizontal) }
        case .raw:
            labeled {
                TextField(title, text: text, prompt: prompt ?? Text("Text oder JSON"), axis: .vertical)
                    .font(.callout.monospaced())
                    .autocorrectionDisabled()
            }
        case .number(let min, let max, let step, let unit):
            number(min: min, max: max, step: step, unit: unit)
        case .boolean:
            Toggle(title, isOn: Binding(get: { value?.boolValue ?? false }, set: { value = .bool($0) }))
        case .select(let options, multiple: false, let custom):
            if custom {
                HStack {
                    labeled { TextField(title, text: text, prompt: prompt) }
                    Menu {
                        ForEach(options) { option in Button(option.label) { value = .string(option.value) } }
                    } label: {
                        Image(systemName: "chevron.up.chevron.down")
                    }
                    .accessibilityLabel("Vorschläge")
                }
            } else {
                Picker(title, selection: Binding(get: { value?.stringCoerced ?? "" }, set: { value = $0.isEmpty ? nil : .string($0) })) {
                    Text("Keine Auswahl").tag("")
                    ForEach(options) { Text($0.label).tag($0.value) }
                }
            }
        case .select(let options, multiple: true, _):
            choice(options.map { ChoiceList.Item(id: $0.value, title: $0.label) }, multiple: true)
        case .entity(let rule, let multiple):
            choice(entities(rule), multiple: multiple)
        case .area(let multiple):
            choice(client.registry.orderedAreas.map { ChoiceList.Item(id: $0.id, title: $0.name) }, multiple: multiple)
        case .device(let multiple):
            choice(devices, multiple: multiple)
        case .date: DateFieldControl(title: title, kind: .date, value: $value)
        case .time: DateFieldControl(title: title, kind: .time, value: $value)
        case .dateTime: DateFieldControl(title: title, kind: .dateTime, value: $value)
        }
    }

    /// The name above the text field, so it stays visible once something is entered.
    private func labeled(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            content()
        }
    }

    private func number(min: Double?, max: Double?, step: Double, unit: String?) -> some View {
        let current = value?.doubleValue
        return Stepper {
            HStack {
                Text(title)
                Spacer()
                TextField(title, text: text, prompt: prompt ?? Text(verbatim: "–"))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    #if os(iOS)
                    .keyboardType((min ?? -1) < 0 ? .numbersAndPunctuation : .decimalPad)
                    #endif
                    .frame(maxWidth: 90)
                if let unit { Text(unit).foregroundStyle(.secondary) }
            }
        } onIncrement: {
            value = .number(Swift.min(max ?? .infinity, current.map { stepped($0, by: step) } ?? min ?? 0))
        } onDecrement: {
            value = .number(Swift.max(min ?? -.infinity, current.map { stepped($0, by: -step) } ?? min ?? 0))
        }
    }

    /// Without the rounding errors of adding 0.1 repeatedly.
    private func stepped(_ value: Double, by step: Double) -> Double { ((value + step) * 1e6).rounded() / 1e6 }

    private func choice(_ items: [ChoiceList.Item], multiple: Bool) -> some View {
        let selected = value?.arrayValue?.compactMap(\.stringCoerced) ?? value?.stringCoerced.map { [$0] } ?? []
        return NavigationLink {
            ChoiceList(title: field.name, items: items, multiple: multiple, selection: selected) { new in
                value = new.isEmpty ? nil : multiple ? .array(new.map(JSONValue.string)) : .string(new[0])
            }
        } label: {
            LabeledContent(title) {
                switch selected.count {
                case 0: Text("Keine Auswahl")
                case 1: Text(items.first { $0.id == selected[0] }?.title ?? selected[0])
                default: Text("\(selected.count) ausgewählt")
                }
            }
        }
    }

    private func entities(_ rule: HASelector.EntityRule) -> [ChoiceList.Item] {
        let registry = client.registry
        return client.entities.entityIDs.compactMap(client.entities.state)
            .filter { registry.entities[$0.entityID]?.isHidden != true && rule.matches($0, platform: registry.entities[$0.entityID]?.platform) }
            .map { ChoiceList.Item(id: $0.entityID, title: $0.friendlyName, detail: registry.areaName(of: $0.entityID) ?? $0.entityID,
                                   symbol: EntityIcon.symbol(icon: $0.icon, state: $0, entityID: $0.entityID)) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private var devices: [ChoiceList.Item] {
        let registry = client.registry
        return registry.devices.values.filter { !$0.isUnnamed }
            .map { ChoiceList.Item(id: $0.id, title: $0.name, detail: $0.areaID.flatMap { registry.areas[$0] }) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}

/// A searchable page to choose one or several entries.
private struct ChoiceList: View {
    struct Item: Identifiable {
        let id: String
        let title: String
        var detail: String?
        var symbol: String?
    }

    let title: String
    let items: [Item]
    let multiple: Bool
    @State var selection: [String]
    let onChange: ([String]) -> Void
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let shown = query.isEmpty ? items : items.filter {
            $0.title.localizedStandardContains(query) || $0.id.localizedStandardContains(query) || ($0.detail?.localizedStandardContains(query) ?? false)
        }
        List(shown) { item in
            let isSelected = selection.contains(item.id)
            Button { choose(item.id) } label: {
                HStack(spacing: 12) {
                    if let symbol = item.symbol { Image(systemName: symbol).frame(width: 26).foregroundStyle(.tint) }
                    VStack(alignment: .leading) {
                        Text(item.title).foregroundStyle(Color.primary)
                        if let detail = item.detail { Text(detail).font(.caption).foregroundStyle(Color.secondary) }
                    }
                    Spacer()
                    if isSelected { Image(systemName: "checkmark").foregroundStyle(.tint) }
                }
            }
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
        .overlay {
            if shown.isEmpty {
                if query.isEmpty {
                    ContentUnavailableView("Nichts zur Auswahl", systemImage: "tray")
                } else {
                    ContentUnavailableView.search(text: query)
                }
            }
        }
        .searchable(text: $query)
        .navigationTitle(title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func choose(_ id: String) {
        if let index = selection.firstIndex(of: id) {
            selection.remove(at: index)
        } else {
            selection = multiple ? selection + [id] : [id]
        }
        onChange(selection)
        if !multiple, !selection.isEmpty { dismiss() }
    }
}

/// A date, a time or both; nothing is set until the user asks for it.
private struct DateFieldControl: View {
    enum Kind {
        case date, time, dateTime

        /// The formats of the frontend's selectors.
        var format: String {
            switch self {
            case .date: "yyyy-MM-dd"
            case .time: "HH:mm:ss"
            case .dateTime: "yyyy-MM-dd HH:mm:ss"
            }
        }

        var components: DatePickerComponents {
            switch self {
            case .date: .date
            case .time: .hourAndMinute
            case .dateTime: [.date, .hourAndMinute]
            }
        }
    }

    let title: String
    let kind: Kind
    @Binding var value: JSONValue?

    private var formatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = kind.format
        return formatter
    }

    var body: some View {
        if let text = value?.stringValue {
            HStack {
                DatePicker(title, selection: Binding(
                    get: { formatter.date(from: text.replacingOccurrences(of: "T", with: " ")) ?? .now },
                    set: { value = .string(formatter.string(from: $0)) }
                ), displayedComponents: kind.components)
                Button { value = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Entfernen")
            }
        } else {
            LabeledContent(title) {
                Button("Festlegen") { value = .string(formatter.string(from: .now)) }.buttonStyle(.borderless)
            }
        }
    }
}
