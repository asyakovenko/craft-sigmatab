import SigmaCore
import SwiftUI

struct ResamplingDialog: View {
    let workspace: Workspace
    let method: ResamplingMethod
    @Environment(\.dismiss) private var dismiss
    @State private var statistic = ResamplingMethod.Statistic.mean
    @State private var stacked = true
    @State private var summarized = false
    @State private var first = ""
    @State private var second = ""
    @State private var event = ""
    @State private var events = ""
    @State private var trials = ""
    @State private var resamples = "1000"
    @State private var nullValue = ""
    @State private var direction = 0
    @State private var confidence = "95"
    @State private var base = ""
    @State private var store = false
    @State private var submitting = false

    private var proportion: Bool {
        method == .randomProportion || method == .bootstrapFunction && statistic == .proportion
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(method.title).font(.headline)
            Form {
                if method == .bootstrapFunction {
                    Picker("Статистика", selection: $statistic) {
                        ForEach(ResamplingMethod.Statistic.allCases) { option in Text(option.title).tag(option) }
                    }
                }
                if method.usesTwoSamples {
                    Picker("Расположение выборок", selection: $stacked) {
                        Text("Общий столбец с группами").tag(true)
                        Text("Отдельные столбцы").tag(false)
                    }
                    columnField(stacked ? "Измерения" : "Первая выборка", selection: $first, numeric: true)
                    columnField(stacked ? "Группы" : "Вторая выборка", selection: $second, numeric: !stacked)
                } else {
                    if proportion {
                        Picker("Входные данные", selection: $summarized) {
                            Text("Столбец наблюдений").tag(false)
                            Text("Число событий и испытаний").tag(true)
                        }
                    }
                    if proportion && summarized {
                        TextField("Число событий", text: $events)
                        TextField("Число испытаний", text: $trials)
                    } else {
                        columnField("Столбец выборки", selection: $first, numeric: !proportion)
                        if proportion {
                            TextField("Значение события", text: $event)
                        }
                    }
                }
                TextField("Число повторов", text: $resamples)
                if method == .randomMean || method == .randomProportion {
                    TextField("Значение при H₀", text: $nullValue)
                }
                if method.isBootstrap {
                    Picker("Доверительный интервал", selection: $direction) {
                        Text("Двусторонний").tag(0)
                        Text("Только нижняя граница").tag(-1)
                        Text("Только верхняя граница").tag(1)
                    }
                    TextField("Доверительный уровень, %", text: $confidence)
                } else {
                    Picker("Альтернативная гипотеза", selection: $direction) {
                        Text("Меньше H₀").tag(-1)
                        Text("Отличается от H₀").tag(0)
                        Text("Больше H₀").tag(1)
                    }
                }
                TextField("Начальное число", text: $base, prompt: Text("Необязательно"))
                Toggle("Сохранить статистики повторов на листе", isOn: $store)
            }
            if submitting, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Отменить", role: .cancel) { dismiss() }
                Button("Выполнить") {
                    guard let command, workspace.sessionTask == nil else { return }
                    submitting = true
                    workspace.runSession(command, action: method.title)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(command == nil || workspace.loading || workspace.sessionTask != nil)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onChange(of: workspace.sessionTask == nil) {
            if submitting, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismiss() }
        }
    }

    private func columnField(_ title: String, selection: Binding<String>, numeric: Bool) -> some View {
        HStack {
            TextField(title, text: selection, prompt: Text("C1"))
            Menu("Выбрать") {
                ForEach(workspace.activeSheet?.visibleColumns.filter { !numeric || $0.kind == .numeric } ?? []) { column in
                    Button(column.name == column.id ? column.id : "\(column.id) · \(column.name)") {
                        selection.wrappedValue = column.id
                    }
                }
            }
            .accessibilityLabel(title + " · выбрать столбец")
        }
    }

    private var command: String? {
        guard let count = integer(resamples), (1...10_000).contains(count) else { return nil }
        var parts: [String] = []
        var clauses: [String] = []
        let verb = proportion && method.isBootstrap ? "BTPR" : method.rawValue
        if proportion && summarized {
            guard let events = integer(events), let trials = integer(trials), events > 0, events < trials else { return nil }
            parts += [String(events), String(trials)]
        } else {
            guard let first = reference(first) else { return nil }
            parts.append(first)
            if method.usesTwoSamples {
                guard let second = reference(second) else { return nil }
                parts.append(second)
                if !stacked { clauses.append("UNSTACKED") }
            } else if proportion {
                let value = event.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty, !value.contains(where: \.isNewline) else { return nil }
                let selection = self.first.trimmingCharacters(in: .whitespacesAndNewlines)
                let isText = workspace.activeSheet?.visibleColumns.first {
                    $0.id == selection.uppercased() || $0.name == selection
                }?.kind == .text
                clauses.append("EVENT " + (isText ? quoted(value) : decimal(value).map { String($0) } ?? quoted(value)))
            }
        }
        parts.append(String(count))
        if method == .randomMean || method == .randomProportion {
            guard let value = decimal(nullValue), !proportion || (0...1).contains(value) else { return nil }
            parts.append(String(value))
        }
        if method == .bootstrapFunction && !proportion { clauses.append(statistic.rawValue) }
        if method.isBootstrap {
            guard let level = decimal(confidence), level > 0, level < 100 else { return nil }
            clauses += ["ITYPE \(direction)", "CONFIDENCE \(level / 100)"]
        } else {
            clauses.append("ALTERNATIVE \(direction)")
        }
        if !base.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let seed = integer(base) else { return nil }
            clauses.append("BASE \(seed)")
        }
        if store {
            let next = (workspace.activeSheet?.columns.compactMap { Int($0.id.dropFirst()) }.max() ?? 0) + 1
            let storage = method.usesTwoSamples ? "SDIFFERENCES" : method == .randomMean ? "SMEAN"
                : method == .randomProportion ? "SPROPORTION" : "SSAMPLE"
            clauses.append("\(storage) C\(next)")
        }
        return ([verb + " " + parts.joined(separator: " ")] + clauses).joined(separator: ";\n  ") + "."
    }

    private func reference(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.contains(where: \.isNewline) else { return nil }
        return value.uppercased().first == "C" && Int(value.dropFirst()) != nil ? value : quoted(value)
    }

    private func quoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
    }

    private func decimal(_ value: String) -> Double? {
        guard let number = Double(value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")),
              number.isFinite else { return nil }
        return number
    }

    private func integer(_ value: String) -> Int? {
        Int(value.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
