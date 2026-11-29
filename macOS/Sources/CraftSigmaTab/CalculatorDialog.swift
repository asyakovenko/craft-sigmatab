import SigmaCore
import SwiftUI

struct CalculatorDialog: View {
    let workspace: Workspace
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var destination = ""
    @State private var expression = ""
    @State private var submitted = false
    @State private var assignFormula = false
    @FocusState private var destinationFocused: Bool

    private var running: Bool { workspace.sessionTask != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let sheet = workspace.activeSheet {
                Text(sheet.name).font(.headline)
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                GridRow {
                    Text("Куда сохранить")
                    TextField("C3, C3[2] или K1", text: $destination)
                        .accessibilityLabel("Куда сохранить")
                        .focused($destinationFocused)
                }
                GridRow {
                    Text("Выражение")
                    TextField("Например, C1 - MEAN(C1)", text: $expression)
                        .accessibilityLabel("Выражение")
                        .help("Заключайте текст в двойные кавычки, а имена столбцов с пробелами — в одинарные")
                        .font(.body.monospaced())
                }
            }
            .disabled(running)
            Toggle("Назначить формулу", isOn: $assignFormula)
                .help("Пересчитывать столбец или константу при изменении входных данных")
                .disabled(running)
            if running {
                ProgressView("Вычисление…").controlSize(.small)
            } else if submitted, let issue = workspace.sessionIssue {
                Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(.red)
            } else if submitted, let summary = workspace.sessionSummary {
                Text(summary)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: "calculator") }
                Button(assignFormula ? "Назначить" : "Вычислить") {
                    submitted = true
                    let command = assignFormula ? "FORMULA" : "LET"
                    workspace.runSession("\(command) \(destination) = \(expression)", action: "Калькулятор")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(running || workspace.loading || workspace.activeSheet == nil || !valid(destination) || !valid(expression))
            }
        }
        .padding(22)
        .frame(width: 520)
        .onAppear { destinationFocused = true }
        .onChange(of: workspace.projectID) { dismissWindow(id: "calculator") }
    }

    private func valid(_ input: String) -> Bool {
        !input.trimmingCharacters(in: .whitespaces).isEmpty && !input.contains(where: \.isNewline)
    }
}

struct WorksheetStatisticsDialog: View {
    let workspace: Workspace
    let byRow: Bool
    private var windowID: String { byRow ? "row-statistics" : "column-statistics" }
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var statistic = ColumnStatistic.mean
    @State private var input = ""
    @State private var rowInputs = Set<String>()
    @State private var destination = ""
    @State private var submitted = false

    private var columns: [Column] { workspace.activeSheet?.columns.filter { $0.kind == .numeric } ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Показатель", selection: $statistic) {
                ForEach(ColumnStatistic.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if byRow {
                Text("Исходные столбцы")
                List(columns, selection: $rowInputs) { column in Text(column.name).tag(column.id) }
                    .frame(height: 140)
                    .accessibilityLabel("Исходные столбцы")
                TextField("Сохранить в столбец", text: $destination, prompt: Text("Номер или имя столбца"))
            } else {
                Picker("Переменная", selection: $input) {
                    ForEach(columns) { Text($0.name).tag($0.id) }
                }
                TextField("Сохранить в константу", text: $destination, prompt: Text("Необязательно, например K1"))
            }
            if submitted, let issue = workspace.sessionIssue {
                Text(issue).foregroundStyle(.red)
            } else if submitted, let summary = workspace.sessionSummary {
                Text(summary).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: windowID) }
                Button("Вычислить") {
                    let text = destination.trimmingCharacters(in: .whitespaces)
                    let isID = text.uppercased().hasPrefix(byRow ? "C" : "K") && text.count > 1 && text.dropFirst().allSatisfy(\.isNumber)
                    let target = text.isEmpty ? "" : " " + (isID ? text : "'" + text + "'")
                    submitted = true
                    let inputs = byRow ? columns.filter { rowInputs.contains($0.id) }.map(\.id).joined(separator: " ") : input
                    let command = byRow ? statistic.rowCommand : statistic.rawValue
                    workspace.runSession(command + " " + inputs + target + ".", action: byRow ? "Статистика строк" : "Статистика столбца")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(workspace.sessionTask != nil || workspace.loading || columns.isEmpty
                          || (byRow && (rowInputs.isEmpty || destination.trimmingCharacters(in: .whitespaces).isEmpty))
                          || destination.contains("'") || destination.contains(where: \.isNewline))
            }
        }
        .padding(22)
        .frame(width: 430)
        .onChange(of: columns.map(\.id), initial: true) {
            rowInputs.formIntersection(columns.map(\.id))
            if !columns.contains(where: { $0.id == input }) { input = columns.first?.id ?? "" }
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: windowID) }
    }
}

enum MatrixOperation: String, CaseIterable {
    case importFile = "import-matrix"
    case arithmetic = "matrix-arithmetic"
    case transpose = "transpose-matrix"
    case invert = "invert-matrix"
    case define = "define-matrix"
    case diagonal = "diagonal-matrix"
    case eigen = "eigen-matrix"

    var title: String {
        switch self {
        case .importFile: "Импортировать матрицу"
        case .arithmetic: "Арифметика"
        case .transpose: "Транспонировать матрицу"
        case .invert: "Обратить матрицу"
        case .define: "Задать постоянную матрицу"
        case .diagonal: "Диагональ матрицы"
        case .eigen: "Собственные значения и векторы"
        }
    }

    func available(in sheet: Worksheet?) -> Bool {
        guard let sheet else { return false }
        return self == .importFile || self == .arithmetic || self == .define || !sheet.storedMatrixIDs.isEmpty
            || (self == .diagonal && sheet.columns.contains { $0.kind == .numeric })
    }
}

struct MatrixAnalysisDialog: View {
    let workspace: Workspace
    let operation: MatrixOperation
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var source: Int?
    @State private var inputColumn = ""
    @State private var valueColumn = ""
    @State private var destination = ""
    @State private var fillValue = ""
    @State private var rows = ""
    @State private var columns = ""
    @State private var arithmetic = "ADD"
    @State private var left = ""
    @State private var right = ""
    @State private var extract = false
    @State private var submitted = false

    private func operand(_ input: String, prefix: Character, sheet: Worksheet) -> String? {
        let text = input.trimmingCharacters(in: .whitespaces)
        let digits = text.dropFirst()
        if text.uppercased().first == prefix, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
           let n = Int(digits), n > 0, prefix != "C" || n <= 2048 { return "\(prefix)\(n)" }
        guard !text.isEmpty else { return nil }
        let matches = sheet.displayVariables.filter { $0.id.first == prefix && $0.name.caseInsensitiveCompare(text) == .orderedSame }
        return matches.count == 1 ? matches[0].id : nil
    }

    private func command(_ sheet: Worksheet) -> String? {
        let target = operand(destination, prefix: "M", sheet: sheet)
        let column = operand(valueColumn, prefix: "C", sheet: sheet)
        if operation == .arithmetic {
            func variable(_ input: String, literal: Bool) -> String? {
                let text = input.trimmingCharacters(in: .whitespaces)
                if literal, let n = Double(text.replacingOccurrences(of: ",", with: ".")), n.isFinite { return String(n) }
                if let type = text.uppercased().first, "MCK".contains(type),
                   text.dropFirst().allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(text.dropFirst()), n > 0 {
                    return "\(type)\(n)"
                }
                let matches = sheet.displayVariables.filter { $0.name.caseInsensitiveCompare(text) == .orderedSame }
                return matches.count == 1 ? matches[0].id : nil
            }
            guard let a = variable(left, literal: true), let b = variable(right, literal: true),
                  let output = variable(destination, literal: false) else { return nil }
            return "\(arithmetic) \(a) \(b) \(output)."
        }
        if operation == .importFile {
            guard let r = Int(rows), r > 0, let c = Int(columns), c > 0, let target else { return nil }
            return "READ \(r) \(c) \(target);"
        }
        if operation == .define {
            let literal = fillValue.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            guard let value = Double(literal), value.isFinite, let r = Int(rows), r > 0,
                  let c = Int(columns), c > 0, let target else { return nil }
            return "DEFINE \(value) \(r) \(c) \(target)."
        }
        if operation == .diagonal && !extract {
            guard let target, sheet.columns.contains(where: { $0.id == inputColumn && $0.kind == .numeric }) else { return nil }
            return "DIAGONAL \(inputColumn) \(target)."
        }
        guard let source, sheet.storedMatrixIDs.contains(source) else { return nil }
        switch operation {
        case .transpose: return target.map { "TRANSPOSE M\(source) \($0)." }
        case .invert: return target.map { "INVERT M\(source) \($0)." }
        case .diagonal: return column.map { "DIAGONAL M\(source) \($0)." }
        case .eigen:
            guard let column, target != nil || destination.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return "EIGEN M\(source) " + column + (target.map { " " + $0 } ?? "") + "."
        case .define, .arithmetic, .importFile: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let sheet = workspace.activeSheet {
                Text(sheet.name).font(.headline)
                if operation == .diagonal {
                    Picker("Операция", selection: $extract) {
                        Text("Создать матрицу из столбца").tag(false)
                        Text("Записать диагональ в столбец").tag(true)
                    }
                }
                if operation == .arithmetic {
                    Picker("Операция", selection: $arithmetic) {
                        Text("Сложить").tag("ADD")
                        Text("Вычесть").tag("SUBTRACT")
                        Text("Умножить").tag("MULTIPLY")
                    }
                    TextField("Первый операнд", text: $left, prompt: Text("Матрица, столбец, константа или число"))
                    TextField("Второй операнд", text: $right, prompt: Text("Матрица, столбец, константа или число"))
                } else if operation == .define || operation == .importFile {
                    if operation == .define { TextField("Значение", text: $fillValue) }
                    TextField("Число строк", text: $rows)
                    TextField("Число столбцов", text: $columns)
                } else if operation == .diagonal && !extract {
                    Picker("Исходный столбец", selection: $inputColumn) {
                        ForEach(sheet.columns.filter { $0.kind == .numeric }) { col in
                            Text(col.name == col.id ? col.id : col.id + " · " + col.name).tag(col.id)
                        }
                    }
                } else {
                    Picker("Исходная матрица", selection: $source) {
                        ForEach(sheet.storedMatrixIDs, id: \.self) { id in
                            Text(["M\(id)", sheet.matrixName(id)].compactMap { $0 }.joined(separator: " · ")).tag(Optional(id))
                        }
                    }
                }
                if operation == .eigen || (operation == .diagonal && extract) {
                    TextField(operation == .eigen ? "Столбец собственных значений" : "Столбец назначения", text: $valueColumn)
                }
                if operation != .diagonal || !extract {
                    TextField(operation == .eigen ? "Матрица векторов (необязательно)" : operation == .arithmetic ? "Сохранить результат в" : "Матрица назначения", text: $destination)
                }
                if submitted, let issue = workspace.sessionIssue {
                    Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                } else if submitted, workspace.sessionTask == nil, let summary = workspace.sessionSummary {
                    Text(summary).foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    Button("Закрыть", role: .cancel) { dismissWindow(id: operation.rawValue) }
                    Button(operation == .importFile ? "Выбрать файл…" : operation == .invert ? "Обратить" : "Вычислить") {
                        guard var instruction = command(sheet) else { return }
                        if operation == .importFile {
                            let panel = NSOpenPanel()
                            panel.title = "Выберите текстовый файл матрицы"
                            panel.canChooseDirectories = false
                            guard panel.runModal() == .OK, let path = panel.url?.path else { return }
                            guard !path.contains(where: \.isNewline) else { workspace.error = "Путь содержит перевод строки."; return }
                            instruction += "\nFILE '" + path.replacingOccurrences(of: "'", with: "''") + "'."
                        }
                        submitted = true
                        workspace.runSession(instruction, action: operation.title)
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(command(sheet) == nil || workspace.loading || workspace.sessionTask != nil)
                }
            }
        }
        .padding(22)
        .frame(width: 400)
        .onAppear {
            guard let sheet = workspace.activeSheet else { return }
            let ids = sheet.storedMatrixIDs
            source = ids.first
            if operation == .arithmetic {
                left = ids.first.map { "M\($0)" } ?? ""
                right = ids.dropFirst().first.map { "M\($0)" } ?? ""
            }
            inputColumn = sheet.columns.first { $0.kind == .numeric }?.id ?? ""
            extract = inputColumn.isEmpty && !ids.isEmpty
            let used = Set(sheet.columns.map(\.id))
            valueColumn = (1...2048).first { !used.contains("C\($0)") }.map { "C\($0)" } ?? ""
            var next = 1
            for id in ids where id == next { next += 1 }
            destination = "M\(next)"
            submitted = false
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: operation.rawValue) }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: operation.rawValue) }
    }
}

struct DisplayDataDialog: View {
    let workspace: Workspace
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var selections: [String] = []
    @State private var submitted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let sheet = workspace.activeSheet {
                Text(sheet.name).font(.headline)
                List(sheet.displayVariables, id: \.id) { item in
                    Toggle(item.name == item.id ? item.id : item.id + " · " + item.name, isOn: Binding(
                        get: { selections.contains(item.id) },
                        set: { enabled in
                            if enabled { selections.append(item.id) } else { selections.removeAll { $0 == item.id } }
                        }
                    ))
                }
                .frame(height: 220)
            }
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: "display-data") }
                Button("Показать") {
                    submitted = true
                    workspace.runSession("PRINT " + selections.joined(separator: " ") + ".", action: "Показать данные")
                }
                .disabled(selections.isEmpty || workspace.loading || workspace.sessionTask != nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear { selections = []; submitted = false }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: "display-data") }
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: "display-data") }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: "display-data") }
    }
}
