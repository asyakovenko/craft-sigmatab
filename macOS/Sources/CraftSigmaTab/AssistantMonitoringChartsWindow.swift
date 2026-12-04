import SigmaCore
import SwiftUI

struct AssistantMonitoringChartsWindow: View {
    let workspace: Workspace
    @Environment(\.dismiss) private var dismiss

    @State private var kind = AssistantControlComparison.Kind.individuals
    @State private var response: String?
    @State private var groupingColumn: String?
    @State private var useColumn = false
    @State private var acrossRows = false
    @State private var selected = Set<String>()
    @State private var size = "4"
    @State private var known = false
    @State private var limits = Array(repeating: "", count: 6)
    @State private var excluded = ""
    @State private var laney = false
    @State private var boxCox = false
    @State private var lambda = ""
    @State private var submitted = false
    @State private var inputError: String?

    private var columns: [Column] { workspace.activeSheet?.columns ?? [] }
    private var numeric: [Column] { columns.filter { $0.kind == .numeric } }
    private var isGroupedMeasurement: Bool { kind == .meanRange || kind == .meanDeviation }
    private var takesRows: Bool { isGroupedMeasurement && acrossRows }
    private var busy: Bool { workspace.loading || workspace.sessionTask != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Контрольная карта", selection: $kind) {
                ForEach(AssistantControlComparison.Kind.allCases) { Text($0.rawValue).tag($0) }
            }
            .disabled(busy)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if isGroupedMeasurement {
                        Picker("Измерения", selection: $acrossRows) {
                            Text("В одном столбце").tag(false)
                            Text("Подгруппы по строкам").tag(true)
                        }
                    }
                    if takesRows {
                        ForEach(numeric) { column in
                            Toggle(label(column), isOn: Binding(get: { selected.contains(column.id) }, set: { on in
                                if on { selected.insert(column.id) }
                                else { selected.remove(column.id) }
                            }))
                        }
                    } else {
                        let field = kind == .proportion ? "Дефектные изделия" : kind == .defects ? "Число дефектов" : "Столбец измерений"
                        columnPicker(field, selection: $response, candidates: numeric)
                        if kind.needsSize {
                            Picker("Подгруппы", selection: $useColumn) {
                                Text("Постоянный размер").tag(false)
                                Text(kind.usesCounts ? "Столбец размеров" : "Столбец идентификаторов").tag(true)
                            }
                            if useColumn {
                                columnPicker("Столбец подгрупп", selection: $groupingColumn,
                                             candidates: (kind.usesCounts ? numeric : columns).filter { $0.id != response })
                            } else {
                                TextField("Размер подгруппы", text: $size)
                            }
                        }
                    }
                    Divider()
                    Picker("Контрольные границы", selection: $known) {
                        Text("Оценить по данным").tag(false)
                        Text("Задать известные значения").tag(true)
                    }
                    if known {
                        let names = switch kind {
                        case .individuals: ["I", "MR"]
                        case .meanRange: ["X̄", "R"]
                        case .meanDeviation: ["X̄", "S"]
                        case .proportion: ["P"]
                        case .defects: ["U"]
                        }
                        Grid(alignment: .leading, horizontalSpacing: 12) {
                            GridRow {
                                Text("Карта")
                                Text("Нижняя граница")
                                Text("Центральная линия")
                                Text("Верхняя граница")
                            }
                            ForEach(names.indices, id: \.self) { index in
                                GridRow {
                                    Text(names[index])
                                    ForEach(0..<3) { position in
                                        let field = ["Нижняя граница", "Центральная линия", "Верхняя граница"][position]
                                        TextField("", text: $limits[index * 3 + position])
                                            .accessibilityLabel(names[index] + " · " + field)
                                    }
                                }
                            }
                        }
                        if kind == .proportion { Text("Границы карты P задаются в долях от 0 до 1.").foregroundStyle(.secondary) }
                    } else {
                        TextField("Исключить из оценки (например, 3 8:10)", text: $excluded)
                        if kind.usesCounts { Toggle("Использовать карту Лейни", isOn: $laney) }
                    }
                    if kind == .individuals {
                        Toggle("Преобразование Бокса — Кокса", isOn: $boxCox)
                        if boxCox { TextField("λ (пусто для автоматической оценки)", text: $lambda) }
                    }
                }
                .disabled(busy)
            }
            if let issue = inputError ?? (submitted ? workspace.sessionIssue : nil) {
                Text(issue).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Рассчитать", action: run).keyboardShortcut(.defaultAction)
                    .disabled(busy || (takesRows ? selected.count < 2 : response == nil))
            }
        }
        .padding(20)
        .frame(width: 695, height: 412)
        .onAppear(perform: reset)
        .onChange(of: workspace.activeSheetID) { reset() }
        .onChange(of: workspace.projectID) { reset() }
        .onChange(of: kind) {
            size = kind.usesCounts ? "100" : "4"
            limits = Array(repeating: "", count: 6)
            inputError = nil
        }
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted, finished, workspace.sessionIssue == nil { dismiss() }
        }
    }

    private func label(_ column: Column) -> String { "\(column.id) · \(column.name)" }

    private func columnPicker(_ title: String, selection: Binding<String?>, candidates: [Column]) -> some View {
        Picker(title, selection: selection) {
            Text("Выберите столбец").tag(nil as String?)
            ForEach(candidates) { Text(label($0)).tag(Optional($0.id)) }
        }
    }

    private func reset() {
        response = numeric.first?.id
        groupingColumn = nil
        selected = Set(numeric.prefix(2).map(\.id))
        inputError = nil
    }

    private func number(_ text: String) -> Double? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard let number = Double(input), number.isFinite else { return nil }
        return number
    }

    private func run() {
        inputError = nil
        let command = AssistantMonitoringCharts.command(kind)
        var clauses = [command]
        if takesRows {
            clauses.append("RSubgroups " + numeric.filter { selected.contains($0.id) }.map(\.id).joined(separator: " "))
        } else if let response {
            if kind.needsSize {
                let grouping = useColumn ? groupingColumn : number(size).map { String($0) }
                guard let grouping else { inputError = "Укажите размер или столбец подгрупп."; return }
                if kind.usesCounts { clauses[0] += " \(response) \(grouping)" }
                else { clauses.append("OneColumn \(response) \(grouping)") }
            } else {
                clauses[0] += " " + response
            }
        }
        if known {
            let count = kind.usesCounts ? 3 : 6
            let bounds = limits.prefix(count).compactMap(number)
            guard bounds.count == count else { inputError = "Заполните границы и центральные линии."; return }
            clauses.append("FCLimits " + bounds.map { String($0) }.joined(separator: " "))
        } else {
            let parts = excluded.split(whereSeparator: { $0.isWhitespace || $0 == "," })
            guard parts.allSatisfy({ $0.wholeMatch(of: #/[0-9]+([:-][0-9]+)?/#) != nil }) else {
                inputError = "Укажите номера или диапазоны подгрупп, например 3 8:10."
                return
            }
            if !parts.isEmpty {
                clauses.append("Omit " + parts.map { $0.replacingOccurrences(of: "-", with: ":") }.joined(separator: " "))
            }
            if kind.usesCounts && laney { clauses.append("Laney") }
        }
        if kind == .individuals && boxCox {
            if lambda.trimmingCharacters(in: .whitespaces).isEmpty { clauses.append("BoxCox") }
            else if let value = number(lambda) { clauses.append("BoxCox " + String(value)) }
            else { inputError = "Введите числовое значение λ."; return }
        }
        if workspace.paneMode == .dataOnly { workspace.paneMode = .dataAndOutput }
        submitted = true
        workspace.runSession(clauses.joined(separator: ";\n  ") + ".", action: AssistantMonitoringCharts.title)
    }
}
