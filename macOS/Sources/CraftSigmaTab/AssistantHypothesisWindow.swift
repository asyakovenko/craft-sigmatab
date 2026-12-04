import SigmaCore
import SwiftUI

struct AssistantHypothesisWindow: View {
    let workspace: Workspace
    @Environment(\.dismiss) private var dismiss

    @State private var kind = AssistantHypothesis.Kind.oneT
    @State private var response: String?
    @State private var second: String?
    @State private var factor: String?
    @State private var selected = Set<String>()
    @State private var stacked = false
    @State private var alpha = 0.05
    @State private var alternative = Alternative.twoSided
    @State private var target = ""
    @State private var effect = ""
    @State private var count = 3
    @State private var categories = 2
    @State private var fromSheet = false
    @State private var observationsAsPercent = false
    @State private var orientationRows = false
    @State private var rowNames = (1...12).map { "Группа \($0)" }
    @State private var outcomeNames = (1...6).map { "Исход \($0)" }
    @State private var matrix = Array(repeating: Array(repeating: "", count: 6), count: 12)
    @State private var total = ""
    @State private var submitted = false
    @State private var inputError: String?

    private var columns: [Column] { workspace.activeSheet?.columns ?? [] }
    private var numeric: [Column] { columns.filter { $0.kind == .numeric } }
    private var busy: Bool { workspace.loading || workspace.sessionTask != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Проверка", selection: $kind) {
                ForEach(AssistantHypothesis.Kind.allCases) { Text($0.title).tag($0) }
            }
            .disabled(busy)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if kind == .association {
                        associationFields
                    } else if kind.usesSummary {
                        summaryFields
                    } else {
                        measurementFields
                    }
                    Divider()
                    if kind.needsTarget {
                        TextField(kind == .oneProportion ? "Целевая доля дефектных изделий, %" : "Целевое значение", text: $target)
                    }
                    if kind.hasAlternative {
                        Picker("Альтернативная гипотеза", selection: $alternative) {
                            Text("Отличается").tag(Alternative.twoSided)
                            Text("Меньше").tag(Alternative.less)
                            Text("Больше").tag(Alternative.greater)
                        }
                    }
                    Picker("Уровень значимости", selection: $alpha) {
                        Text("0,10").tag(0.10)
                        Text("0,05").tag(0.05)
                        Text("0,01").tag(0.01)
                    }
                    if kind.takesEffect {
                        TextField(kind.usesProportions ? "Практически значимая разность, п.п." : "Практически значимая разность",
                                  text: $effect)
                    }
                }
                .disabled(busy)
            }
            if let error = inputError ?? (submitted ? workspace.sessionIssue : nil) {
                Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Рассчитать", action: run).keyboardShortcut(.defaultAction).disabled(busy || workspace.activeSheet == nil)
            }
        }
        .padding(20)
        .frame(width: 755, height: 450)
        .onAppear(perform: resetColumns)
        .onChange(of: workspace.activeSheetID) { resetColumns() }
        .onChange(of: workspace.projectID) { resetColumns() }
        .onChange(of: kind) {
            target = ""
            effect = ""
            stacked = false
            count = kind == .oneProportion ? 1 : kind == .twoProportions || kind == .association ? 2 : 3
            matrix = Array(repeating: Array(repeating: "", count: 6), count: 12)
            resetColumns()
        }
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted, finished, workspace.sessionIssue == nil { dismiss() }
        }
    }

    @ViewBuilder private var measurementFields: some View {
        if kind.canStack {
            Picker("Выборки", selection: $stacked) {
                Text("Отдельные столбцы").tag(false)
                Text("Общий столбец с метками").tag(true)
            }
        }
        if kind.multipleSamples && !stacked {
            choices("Столбцы выборок")
        } else {
            picker(stacked ? "Наблюдения" : "Первая выборка", selection: $response, candidates: numeric)
            if stacked {
                picker("Метки выборок", selection: $factor, candidates: columns.filter { $0.id != response })
            } else if !kind.needsTarget {
                picker("Вторая выборка", selection: $second, candidates: numeric.filter { $0.id != response })
            }
        }
    }

    @ViewBuilder private var summaryFields: some View {
        if kind == .goodness || kind == .manyProportions {
            Stepper(kind == .goodness ? "Категорий: \(count)" : "Выборок: \(count)", value: $count,
                    in: (kind == .goodness ? 2 : 3)...12)
        }
        if kind == .goodness {
            Toggle("Ввести наблюдаемые проценты", isOn: $observationsAsPercent)
            if observationsAsPercent { TextField("Всего наблюдений", text: $total) }
        }
        let rows = count
        let secondLabel = kind == .goodness ? (observationsAsPercent ? "Наблюдаемый процент" : "Наблюдаемая частота") : "Проверено"
        let thirdLabel = kind == .goodness ? "Целевой процент" : "Дефектных"
        Grid(alignment: .leading, horizontalSpacing: 12) {
            GridRow {
                Text(kind == .goodness ? "Категория" : "Выборка")
                Text(secondLabel)
                Text(thirdLabel)
            }
            ForEach(0..<rows, id: \.self) { index in
                GridRow {
                    TextField("Название \(index + 1)", text: $rowNames[index])
                        .accessibilityLabel("Название \(index + 1)")
                    TextField("", text: $matrix[index][0])
                        .accessibilityLabel("\(secondLabel) \(index + 1)")
                    TextField("", text: $matrix[index][1])
                        .accessibilityLabel("\(thirdLabel) \(index + 1)")
                }
            }
        }
    }

    @ViewBuilder private var associationFields: some View {
        Picker("Таблица частот", selection: $fromSheet) {
            Text("Ввести вручную").tag(false)
            Text("Из листа").tag(true)
        }
        Toggle("Исходы в строках", isOn: $orientationRows)
            .onChange(of: orientationRows) {
                if !fromSheet {
                    let entered = matrix
                    for row in 0..<6 {
                        for column in 0..<6 { matrix[row][column] = entered[column][row] }
                    }
                }
            }
        if fromSheet {
            choices("Числовые столбцы частот")
            picker("Подписи строк (необязательно)", selection: $factor, candidates: columns.filter { !selected.contains($0.id) })
        } else {
            Stepper("Групп: \(count)", value: $count, in: 2...6)
            Stepper("Исходов: \(categories)", value: $categories, in: 2...6)
            let rows = orientationRows ? categories : count
            let width = orientationRows ? count : categories
            Grid(alignment: .leading, horizontalSpacing: 8) {
                GridRow {
                    Text(orientationRows ? "Исход" : "Группа")
                    ForEach(0..<width, id: \.self) { index in
                        TextField("Столбец \(index + 1)", text: orientationRows ? $rowNames[index] : $outcomeNames[index])
                    }
                }
                ForEach(0..<rows, id: \.self) { row in
                    GridRow {
                        TextField("Строка \(row + 1)", text: orientationRows ? $outcomeNames[row] : $rowNames[row])
                        ForEach(0..<width, id: \.self) { column in
                            TextField("", text: $matrix[row][column])
                                .accessibilityLabel("Строка \(row + 1), столбец \(column + 1)")
                        }
                    }
                }
            }
        }
    }

    private func picker(_ title: String, selection: Binding<String?>, candidates: [Column]) -> some View {
        Picker(title, selection: selection) {
            Text("Выберите столбец").tag(nil as String?)
            ForEach(candidates) { Text("\($0.id) · \($0.name)").tag(Optional($0.id)) }
        }
    }

    private func choices(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            ForEach(numeric) { column in
                Toggle("\(column.id) · \(column.name)", isOn: Binding(get: { selected.contains(column.id) }, set: { chosen in
                    if chosen { selected.insert(column.id) }
                    else { selected.remove(column.id) }
                }))
            }
        }
    }

    private func resetColumns() {
        response = numeric.first?.id
        second = numeric.dropFirst().first?.id
        factor = kind == .association ? nil : columns.first { $0.kind == .text }?.id
        selected = Set(numeric.prefix(kind == .association ? 2 : 3).map(\.id))
        inputError = nil
        submitted = false
    }

    private func number(_ text: String, named name: String) throws -> String {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard let n = Double(value), n.isFinite else { throw SigmaError.invalid("Проверьте поле «\(name)».") }
        return String(n)
    }

    private func quoted(_ value: String, fallback: String) -> String {
        let line = value.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let text = line.isEmpty ? fallback : line
        return "'" + text.replacingOccurrences(of: "'", with: "''") + "'"
    }

    private func inputs() throws -> [String] {
        let ids = numeric.filter { selected.contains($0.id) }.map(\.id)
        if kind == .association {
            if fromSheet {
                guard ids.count >= 2 else { throw SigmaError.invalid("Укажите не менее двух столбцов частот.") }
                var clauses = [kind.rawValue, "Columns " + ids.joined(separator: " ")]
                if let factor { clauses.append("RowLabels " + factor) }
                if orientationRows { clauses.append("Transpose") }
                return clauses
            }
            let tokens = try (0..<categories).flatMap { column in
                try (0..<count).map { row in
                    try number(orientationRows ? matrix[column][row] : matrix[row][column], named: "Частота")
                }
            }
            return [kind.rawValue + " " + tokens.joined(separator: " "), "NXValues \(count)", "NYValues \(categories)",
                    "XLabels " + rowNames.prefix(count).map { quoted($0, fallback: "Группа") }.joined(separator: " "),
                    "YLabels " + outcomeNames.prefix(categories).map { quoted($0, fallback: "Исход") }.joined(separator: " ")]
        }
        if kind.usesSummary {
            let rows = kind == .oneProportion ? 1 : kind == .twoProportions ? 2 : count
            let labels = rowNames.prefix(rows).map { quoted($0, fallback: "Выборка") }.joined(separator: " ")
            if kind == .goodness {
                let observed = try (0..<rows).map { try number(matrix[$0][0], named: "Наблюдаемая частота") }
                let expected = try (0..<rows).map { try number(matrix[$0][1], named: "Целевой процент") }
                var clauses = [kind.rawValue, "ONames " + labels, "Expected " + expected.joined(separator: " "),
                               (observationsAsPercent ? "PObserved " : "CObserved ") + observed.joined(separator: " ")]
                if observationsAsPercent { clauses.append("Total " + (try number(total, named: "Всего наблюдений"))) }
                return clauses
            }
            let counts = try (0..<rows).flatMap { row in
                [try number(matrix[row][0], named: "Проверено"), try number(matrix[row][1], named: "Дефектных")]
            }
            let labelKey = kind == .oneProportion ? "YName" : kind == .twoProportions ? "YNames" : "SNames"
            return [kind.rawValue + " " + counts.joined(separator: " "), labelKey + " " + labels]
        }
        if kind.multipleSamples {
            if stacked, let response, let factor { return [kind.rawValue, "Response " + response, "Categorical " + factor] }
            if !stacked && ids.count >= 3 { return [kind.rawValue, "Response " + ids.joined(separator: " ")] }
        } else if let response {
            if kind.needsTarget { return [kind.rawValue + " " + response] }
            if stacked, let factor { return [kind.rawValue, "Stacked " + response + " " + factor] }
            if !stacked, let second, second != response {
                if kind == .pairedT { return [kind.rawValue + " " + response + " " + second] }
                return [kind.rawValue, "Unstacked " + response + " " + second]
            }
        }
        throw SigmaError.invalid("Выберите столбцы данных для всех выборок.")
    }

    private func run() {
        inputError = nil
        do {
            var clauses = try inputs()
            clauses.append("Alpha " + String(alpha))
            if kind.needsTarget { clauses.append("Test " + (try number(target, named: "Целевое значение"))) }
            if kind.hasAlternative {
                let code = alternative == .twoSided ? 0 : alternative == .less ? -1 : 1
                clauses.append("Alternative " + String(code))
            }
            if kind.takesEffect && !effect.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let name = kind == .manyProportions ? "PDifference " : "Difference "
                clauses.append(name + (try number(effect, named: "Практически значимая разность")))
            }
            if workspace.paneMode == .dataOnly { workspace.paneMode = .dataAndOutput }
            submitted = true
            workspace.runSession(clauses.joined(separator: ";\n  ") + ".", action: AssistantHypothesis.title)
        } catch {
            inputError = error.localizedDescription
        }
    }
}
