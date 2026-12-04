import SigmaCore
import SwiftUI

struct AssistantRegressionWindow: View {
    let workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var multiple = false
    @State private var response: String?
    @State private var predictor: String?
    @State private var factor: String?
    @State private var selected = Set<String>()
    @State private var choice = AssistantRegression.Choice.automatic
    @State private var alpha = 0.05
    @State private var quadraticTerms = false
    @State private var timeOrder = false
    @State private var submitted = false

    private var columns: [Column] { workspace.activeSheet?.columns ?? [] }
    private var numeric: [Column] { columns.filter { $0.kind == .numeric } }
    private var continuous: [Column] {
        numeric.filter { $0.id != response && $0.id != factor }
    }
    private var predictors: [String] { continuous.filter { selected.contains($0.id) }.map(\.id) }
    private var busy: Bool { workspace.loading || workspace.sessionTask != nil }
    private var canRun: Bool {
        guard workspace.activeSheet != nil, let response, !busy else { return false }
        return multiple ? (2...5).contains(predictors.count + (factor == nil ? 0 : 1)) : predictor.map { $0 != response } == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Picker("Анализ", selection: $multiple) {
                Text("Простая регрессия").tag(false)
                Text("Множественная регрессия").tag(true)
            }
            .disabled(busy)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    picker("Отклик Y", selection: $response, choices: numeric)
                    if multiple {
                        picker("Категориальный предиктор", selection: $factor,
                               choices: columns.filter { $0.id != response }, empty: "Без фактора")
                        Text("Непрерывные предикторы").font(.headline)
                        ForEach(continuous) { column in
                            Toggle("\(column.id) · \(column.name)", isOn: Binding(get: {
                                selected.contains(column.id)
                            }, set: { enabled in
                                if enabled { selected.insert(column.id) }
                                else { selected.remove(column.id) }
                            }))
                        }
                        Toggle("Включить квадраты и парные взаимодействия", isOn: $quadraticTerms)
                    } else {
                        picker("Предиктор X", selection: $predictor, choices: numeric.filter { $0.id != response })
                        Picker("Модель", selection: $choice) {
                            ForEach(AssistantRegression.Choice.allCases) { Text($0.title).tag($0) }
                        }
                        Picker("Уровень значимости", selection: $alpha) {
                            Text("0,01").tag(0.01)
                            Text("0,05").tag(0.05)
                            Text("0,10").tag(0.10)
                        }
                    }
                    Toggle("Данные записаны в порядке наблюдения", isOn: $timeOrder)
                }
                .disabled(busy)
            }

            if submitted, let issue = workspace.sessionIssue {
                Text(issue).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Рассчитать", action: run).keyboardShortcut(.defaultAction).disabled(!canRun)
            }
        }
        .padding(20)
        .frame(width: 630, height: 405)
        .onAppear(perform: reset)
        .onChange(of: workspace.projectID) { reset() }
        .onChange(of: workspace.activeSheetID) { reset() }
        .onChange(of: response) {
            if factor == response { factor = nil }
            if predictor == response { predictor = numeric.first { $0.id != response }?.id }
        }
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted, finished, workspace.sessionIssue == nil { dismiss() }
        }
    }

    private func picker(_ label: String, selection: Binding<String?>, choices: [Column],
                        empty: String = "Выберите столбец") -> some View {
        Picker(label, selection: selection) {
            Text(empty).tag(nil as String?)
            ForEach(choices) { Text("\($0.id) · \($0.name)").tag(Optional($0.id)) }
        }
    }

    private func reset() {
        response = numeric.first?.id
        predictor = numeric.dropFirst().first?.id
        factor = nil
        selected = Set(numeric.dropFirst().prefix(2).map(\.id))
        submitted = false
    }

    private func run() {
        guard canRun, let response else { return }
        var clauses = [multiple ? "XMRegression" : "XRegression", "Response " + response]
        if multiple {
            if !predictors.isEmpty { clauses.append("Continuous " + predictors.joined(separator: " ")) }
            if let factor { clauses.append("Categorical " + factor) }
            clauses.append(quadraticTerms ? "Order 2" : "Order 1")
        } else if let predictor {
            clauses.append("Continuous " + predictor)
            if choice != .automatic { clauses.append(choice.rawValue) }
            clauses.append("Alpha " + String(alpha))
        }
        if timeOrder { clauses.append("TimeOrder") }
        if workspace.paneMode == .dataOnly { workspace.paneMode = .dataAndOutput }
        submitted = true
        workspace.runSession(clauses.joined(separator: ";\n  ") + ".", action: AssistantRegression.title)
    }
}
