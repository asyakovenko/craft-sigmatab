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

struct MatrixAnalysisDialog: View {
    let workspace: Workspace
    let eigen: Bool
    private var windowID: String { eigen ? "eigen-matrix" : "invert-matrix" }
    @State private var valueColumn = ""
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var source: Int?
    @State private var destination = ""
    @State private var submitted = false

    var body: some View {
        let ids = workspace.activeSheet?.storedMatrixIDs ?? []
        let target = destination.trimmingCharacters(in: .whitespaces).uppercased()
        let column = valueColumn.trimmingCharacters(in: .whitespaces).uppercased()
        let digits = target.dropFirst()
        let valid = target.first == "M" && digits.allSatisfy { $0.isASCII && $0.isNumber } && (Int(digits) ?? 0) > 0
        let columnValid = column.first == "C" && column.dropFirst().allSatisfy { $0.isASCII && $0.isNumber } && (Int(column.dropFirst()) ?? 0) > 0
        VStack(alignment: .leading, spacing: 14) {
            if let sheet = workspace.activeSheet { Text(sheet.name).font(.headline) }
            Picker("Исходная матрица", selection: $source) {
                ForEach(ids, id: \.self) { id in Text(["M\(id)", workspace.activeSheet?.matrixName(id)].compactMap { $0 }.joined(separator: " · ")).tag(Optional(id)) }
            }
            if eigen { TextField("Столбец собственных значений", text: $valueColumn) }
            TextField(eigen ? "Матрица векторов (необязательно)" : "Матрица назначения", text: $destination)
            if submitted, let issue = workspace.sessionIssue {
                Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(.red)
            } else if submitted, workspace.sessionTask == nil, let summary = workspace.sessionSummary {
                Text(summary).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: windowID) }
                Button(eigen ? "Вычислить" : "Обратить") {
                    guard let source else { return }
                    submitted = true
                    let instruction = eigen ? "EIGEN M\(source) " + column : "INVERT M\(source)"
                    workspace.runSession(instruction + (target.isEmpty ? "" : " " + target) + ".",
                                         action: eigen ? "Собственные значения и векторы" : "Обратить матрицу")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!(valid || (eigen && target.isEmpty)) || (eigen && !columnValid) || source.map(ids.contains) != true || workspace.loading || workspace.sessionTask != nil)
            }
        }
        .padding(22)
        .frame(width: 380)
        .onAppear {
            source = ids.first
            let columns = Set(workspace.activeSheet?.columns.map(\.id) ?? [])
            var free = 1
            while columns.contains("C\(free)") { free += 1 }
            valueColumn = "C\(free)"
            var next = 1
            for id in ids where id == next { next += 1 }
            destination = "M\(next)"
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: windowID) }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: windowID) }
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
