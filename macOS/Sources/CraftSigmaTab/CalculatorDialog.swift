import SigmaCore
import SwiftUI

struct CalculatorDialog: View {
    let workspace: Workspace
    var columnFormula = false
    private var windowID: String { columnFormula ? "assign-column-formula" : "calculator" }
    private var usesFormula: Bool { columnFormula || assignFormula }
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var destination = ""
    @State private var expression = ""
    @State private var submitted = false
    @State private var assignFormula = false
    @FocusState private var destinationFocused: Bool

    private var running: Bool { workspace.sessionTask != nil }

    @State private var expressionField = NSTextField()
    @State private var category = "Статистика"

    private static let functions: [(category: String, templates: [String])] = [
        ("Статистика", ColumnStatistic.allCases.map { $0.rawValue + "(C1)" }
            + ["VARIANCE(C1)", "GMEAN(C1)", "NSCORES(C1)", "PERCENTILE(C1, 0.25)"]),
        ("Статистика строк", ColumnStatistic.allCases.map { $0.rowCommand + "(C1, C2)" }),
        ("Арифметика", ["ABS(C1)", "CEIL(C1)", "COMBINATIONS(C1, 2)", "FACTORIAL(C1)", "FLOOR(C1)", "FTC(C1)", "FTP(C1, C2)", "GAMMA(C1)", "IGAMMA(C1, 2)", "LNGAMMA(C1)", "MOD(C1, 2)", "PARP(C1)", "PARS(C1)", "PERMUTATIONS(C1, 2)", "ROUND(C1, 2)", "SIGN(C1)", "SQRT(C1)"]),
        ("Столбцы", ["DIFFERENCES(C1)", "LAG(C1, 1)", "RANK(C1)", "SORT(C1)"]),
        ("Дата и время", ["CTIME()", "DATE(C1)", "ELAPSED(C1)", "NETWORKDAYS(C1, C2)", "NOW()", "TIME(C1)", "TODAY()", "WDAYS(C1, 1)", "WHEN(C1)"]),
        ("Логарифмы", ["ANTILOG(C1)", "EXP(C1)", "LN(C1)", "LOGTEN(C1)"]),
        ("Логические", ["ANY(C1, 1, 2)", "IF(C1 > 0, 1, 0)"]),
        ("Текст", ["CLEAN(C1)", "CONCATENATE(C1, C2)", #"FIND("a", C1)"#, "FIXED(C1, 2)", "HTOD(C1)", "ITEM(C1, 1)", "LEFT(C1, 1)", "LEN(C1)", "LOWER(C1)", "MID(C1, 1, 2)", "PAD(C1, 8)", "PROPER(C1)", #"REPLACE(C1, 1, 1, "a")"#, "REPT(C1, 2)", "RIGHT(C1, 1)", #"SEARCH("a", C1)"#, #"SUBSTITUTE(C1, "a", "b")"#, "TEXT(C1)", "TRIM(C1)", "UPPER(C1)", "VALUE(C1)", "WORD(C1, 1)"]),
        ("Тригонометрия", ["ACOS", "ACSH", "ASIN", "ASNH", "ATAN", "ATNH", "COS", "COSH", "DEGREES", "RADIANS", "SIN", "SINH", "TAN", "TANH"].map { $0 + "(C1)" }),
        ("Константы", ["E()", "MISS()", "PI()"])
    ]

    private func insert(_ text: String, selectArgument: Bool = false) {
        let previous = expressionField.currentEditor()?.selectedRange
        guard let window = expressionField.window, window.makeFirstResponder(expressionField),
              let editor = expressionField.currentEditor() as? NSTextView else { return }
        let range = previous ?? NSRange(location: (editor.string as NSString).length, length: 0)
        editor.insertText(text, replacementRange: range)
        if selectArgument, let start = text.firstIndex(of: "(") {
            let argument = text[text.index(after: start)...].prefix { $0 != "," && $0 != ")" }
            editor.setSelectedRange(NSRange(location: range.location + text[...start].utf16.count, length: argument.utf16.count))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let sheet = workspace.activeSheet {
                Text(sheet.name).font(.headline)
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                GridRow {
                    Text("Куда сохранить")
                    TextField(columnFormula ? "Столбец, например C3" : "C3, C3[2] или K1", text: $destination)
                        .accessibilityLabel("Куда сохранить")
                        .focused($destinationFocused)
                }
                GridRow {
                    Text("Выражение")
                    CalculatorExpressionField(field: expressionField, text: $expression)
                }
                GridRow {
                    Text("Функции")
                    HStack {
                        Picker("Категория функций", selection: $category) {
                            ForEach(Self.functions, id: \.category) { Text($0.category).tag($0.category) }
                        }
                        .labelsHidden()
                        Menu("Вставить функцию") {
                            ForEach(Self.functions.first { $0.category == category }?.templates ?? [], id: \.self) { template in
                                Button(template) { insert(template, selectArgument: true) }
                            }
                        }
                    }
                }
                if let sheet = workspace.activeSheet {
                    GridRow {
                        Text("Переменные")
                        Menu("Вставить переменную") {
                            ForEach(sheet.displayVariables.filter { !$0.id.hasPrefix("M") }, id: \.id) { item in
                                Button(item.name == item.id ? item.id : item.id + " · " + item.name) { insert(item.id) }
                            }
                            ForEach(["K998", "K999", "K1000"].filter { id in !sheet.displayVariables.contains { $0.id == id } }, id: \.self) { id in
                                Button(id) { insert(id) }
                            }
                        }
                    }
                }
            }
            .disabled(running)
            if columnFormula {
                Text("Столбец будет пересчитываться при изменении входных данных.")
                    .foregroundStyle(.secondary)
            } else {
                Toggle("Назначить формулу", isOn: $assignFormula)
                    .help("Пересчитывать столбец или константу при изменении входных данных")
                    .disabled(running)
            }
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
                Button("Закрыть", role: .cancel) { dismissWindow(id: windowID) }
                Button(usesFormula ? "Назначить" : "Вычислить") {
                    submitted = true
                    let command = usesFormula ? "FORMULA" : "LET"
                    workspace.runSession("\(command) \(destination) = \(expression)", action: columnFormula ? "Назначить формулу столбцу" : "Калькулятор")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(running || workspace.loading || workspace.activeSheet == nil || !validDestination || !valid(expression))
            }
        }
        .padding(22)
        .frame(width: 520)
        .onAppear { destinationFocused = true }
        .onChange(of: workspace.projectID) { dismissWindow(id: windowID) }
    }

    private var validDestination: Bool {
        guard columnFormula else { return valid(destination) }
        let value = destination.trimmingCharacters(in: .whitespaces)
        return value.wholeMatch(of: /[Cc][1-9][0-9]*/) != nil
    }

    private func valid(_ input: String) -> Bool {
        !input.trimmingCharacters(in: .whitespaces).isEmpty && !input.contains(where: \.isNewline)
    }
}

private struct CalculatorExpressionField: NSViewRepresentable {
    let field: NSTextField
    @Binding var text: String
    @Environment(\.isEnabled) private var enabled

    init(field: NSTextField, text: Binding<String>) {
        self.field = field
        self._text = text
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSTextField {
        field.placeholderString = "Например, C1 - MEAN(C1)"
        field.setAccessibilityLabel("Выражение")
        field.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        field.toolTip = "Заключайте текст в двойные кавычки, а имена столбцов с пробелами — в одинарные"
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.lineBreakMode = .byClipping
        field.usesSingleLineMode = true
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        field.isEnabled = enabled
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        let text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { text.wrappedValue = field.stringValue }
        }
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

struct WorksheetVariablesDialog: View {
    let workspace: Workspace
    let erase: Bool
    private var windowID: String { erase ? "erase-variables" : "display-data" }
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
                Button("Закрыть", role: .cancel) { dismissWindow(id: windowID) }
                Button(erase ? "Удалить" : "Показать", role: erase ? .destructive : nil) {
                    submitted = true
                    workspace.runSession((erase ? "ERASE " : "PRINT ") + selections.joined(separator: " ") + ".", action: erase ? "Удалить переменные" : "Показать данные")
                }
                .disabled(selections.isEmpty || workspace.loading || workspace.sessionTask != nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear { selections = []; submitted = false }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: windowID) }
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: windowID) }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: windowID) }
    }
}
