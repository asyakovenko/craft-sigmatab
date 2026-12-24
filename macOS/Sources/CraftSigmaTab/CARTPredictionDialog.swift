import SigmaCore
import SwiftUI

struct CARTPredictionDialog: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case columns = "Столбцы листа"
        case values = "Отдельные значения"
        var id: Self { self }
    }

    let title: String
    let inputs: [CARTRegression.PredictionInput]
    let sheets: [Worksheet]
    let submit: (Int, [String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var sheetID: Int
    @State private var mode: Mode = .columns
    @State private var columns: [Int: String] = [:]
    @State private var entries: [[String]]
    @State private var count = 1

    init(title: String, inputs: [CARTRegression.PredictionInput], sheets: [Worksheet], activeSheetID: Int,
         submit: @escaping (Int, [String]) -> Void) {
        self.title = title
        self.inputs = inputs
        self.sheets = sheets
        self.submit = submit
        _sheetID = State(initialValue: activeSheetID)
        _mode = State(initialValue: inputs.isEmpty ? .values : .columns)
        _entries = State(initialValue: Array(repeating: Array(repeating: "", count: inputs.count), count: 3))
    }

    private var selectedSheet: Worksheet? { sheets.first { $0.id == sheetID } }

    var body: some View {
        let prediction = predictionRequest
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            if !inputs.isEmpty {
                Picker("Исходные значения", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            Picker("Лист прогноза", selection: $sheetID) {
                ForEach(sheets) { Text($0.name).tag($0.id) }
            }
            .onChange(of: sheetID) { columns.removeAll() }
            if mode == .values, !inputs.isEmpty {
                Stepper("Наборов значений: \(count)", value: $count, in: 1...3)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 9) {
                    ForEach(inputs.indices, id: \.self) { index in
                        if mode == .columns { columnPicker(index) }
                        else {
                            HStack {
                                Text(inputs[index].name).frame(width: 160, alignment: .leading)
                                ForEach(0..<count, id: \.self) { row in
                                    TextField("Пропуск", text: $entries[row][index])
                                        .accessibilityLabel("\(inputs[index].name), набор \(row + 1)")
                                }
                            }
                        }
                    }
                }
                .padding(.trailing, 8)
            }
            .frame(idealHeight: 250, maxHeight: 340)
            if let issue = prediction.issue {
                Text(issue).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Рассчитать") {
                    guard let clauses = prediction.clauses else { return }
                    dismiss()
                    submit(sheetID, clauses)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(prediction.clauses == nil)
            }
        }
        .padding(20)
        .frame(width: 540)
    }

    private func choices(_ index: Int) -> [Column] {
        (selectedSheet?.columns ?? []).filter { column in
            column.kind != .dateSerial && (inputs[index].kind == nil || column.kind == inputs[index].kind)
        }
    }

    nonisolated static func defaultColumn(named name: String, among choices: [Column]) -> String {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        let matches = choices.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        return matches.count == 1 ? matches[0].id : ""
    }

    private func selectedColumn(_ index: Int, among candidates: [Column]) -> String {
        columns[index] ?? Self.defaultColumn(named: inputs[index].name, among: candidates)
    }

    private func columnPicker(_ index: Int) -> some View {
        let candidates = choices(index)
        return Picker(inputs[index].name, selection: Binding(get: { selectedColumn(index, among: candidates) },
                                                             set: { columns[index] = $0 })) {
            Text("Выберите столбец").tag("")
            ForEach(candidates) { column in
                Text(column.id == column.name ? column.id : "\(column.id) · \(column.name)").tag(column.id)
            }
        }
    }

    nonisolated static func columnRequest(_ columns: [Column]) -> (clauses: [String]?, issue: String?) {
        guard let first = columns.first else { return (nil, nil) }
        let count = first.dataRowCount
        for column in columns.dropFirst() {
            let other = column.dataRowCount
            if other != count {
                return (nil, "Выберите столбцы одинаковой длины. Число строк в \(first.id) — \(count), в \(column.id) — \(other).")
            }
        }
        guard count > 0 else { return (nil, "В выбранных столбцах нет строк для прогноза.") }
        return (["CPREDICTORS " + columns.map(\.id).joined(separator: " ")], nil)
    }

    private var predictionRequest: (clauses: [String]?, issue: String?) {
        guard selectedSheet != nil else { return (nil, nil) }
        if mode == .columns {
            var selected: [Column] = []
            for index in inputs.indices {
                let candidates = choices(index)
                let id = selectedColumn(index, among: candidates)
                guard let column = candidates.first(where: { $0.id == id }) else { return (nil, nil) }
                selected.append(column)
            }
            return Self.columnRequest(selected)
        }
        var result: [String] = []
        for row in entries.prefix(count) {
            let tokens = zip(row, inputs).compactMap { token($0.0, kind: $0.1.kind) }
            guard tokens.count == inputs.count else { return (nil, nil) }
            result.append("KPREDICTORS " + tokens.joined(separator: " "))
        }
        return (result, nil)
    }

    private func token(_ input: String, kind: Column.Kind?) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return "*" }
        if kind != .text, let number = Double(value.replacingOccurrences(of: ",", with: ".")), number.isFinite {
            return String(number)
        }
        guard kind != .numeric, !value.contains(where: \.isNewline) else { return nil }
        return "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
    }
}
