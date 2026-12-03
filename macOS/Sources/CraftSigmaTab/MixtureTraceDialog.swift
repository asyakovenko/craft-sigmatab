import SigmaCore
import SwiftUI

struct MixtureTraceDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var response = ""
    @State private var piepel = false
    @State private var modelUnits = 0
    @State private var referenceMode = 0
    @State private var row = ""
    @State private var coordinates = ""
    @State private var processMode = 0
    @State private var levels = ""
    @State private var amount = ""
    @State private var issue: String?
    @State private var submitted = false

    private var models: [MixtureRegression.SavedModel] {
        guard let sheet = workspace.activeSheet else { return [] }
        return MixtureTrace.available(in: workspace.project?.runs ?? [], sheet: sheet)
    }

    private var current: MixtureRegression.SavedModel? {
        models.first { $0.model.responseColumnID == response } ?? models.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let current {
                Form {
                    Picker("Отклик", selection: $response) {
                        ForEach(models, id: \.model.responseColumnID) { item in
                            Text(item.model.response).tag(item.model.responseColumnID ?? "")
                        }
                    }
                    Picker("Направление", selection: $piepel) {
                        Text("Кокс · доли").tag(false)
                        Text("Пипел · псевдокомпоненты").tag(true)
                    }
                    Picker("Единицы модели", selection: $modelUnits) {
                        Text("Как в сохранённой модели").tag(0)
                        Text("Доли").tag(1)
                        Text("Псевдокомпоненты").tag(2)
                    }
                    Picker("Опорная смесь", selection: $referenceMode) {
                        Text("Центр вершин").tag(0)
                        Text("По строке листа").tag(1)
                        Text("По координатам").tag(2)
                    }
                    if referenceMode == 1 {
                        TextField("Номер строки", text: $row)
                    }
                    if referenceMode == 2 {
                        TextField("Координаты через пробел", text: $coordinates)
                            .accessibilityHint("В том же порядке, что компоненты модели.")
                    }
                    if !current.processIDs.isEmpty {
                        Picker("Процессные переменные", selection: $processMode) {
                            Text("Нижние уровни").tag(0)
                            Text("Средние уровни").tag(1)
                            Text("Верхние уровни").tag(2)
                            Text("Свои кодированные уровни").tag(3)
                        }
                        if processMode == 3 { TextField("Уровни от −1 до 1 через пробел", text: $levels) }
                    }
                    if current.amountID != nil { TextField("Фиксированное количество смеси", text: $amount) }
                }.formStyle(.grouped)
            } else {
                Text("Сначала выполните анализ смеси на этом листе.").padding()
            }
            if let message = issue ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) {
                Text(message).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Построить график", action: run).keyboardShortcut(.defaultAction)
                    .disabled(current == nil || workspace.loading || workspace.sessionTask != nil)
            }
        }
        .padding(18)
        .frame(width: 545, height: 435)
        .onAppear { response = current?.model.responseColumnID ?? "" }
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private func run() {
        guard workspace.commitEditing(), let model = current, let id = model.model.responseColumnID else { return }
        do {
            var lines = ["TRACE " + id]
            if piepel { lines.append("PIEPEL") }
            if modelUnits != 0 { lines.append(modelUnits == 1 ? "PROPORTIONS" : "PSEUDO") }
            if referenceMode == 1 {
                guard let number = Int(row.trimmingCharacters(in: .whitespaces)), number > 0 else {
                    throw SigmaError.invalid("Укажите положительный номер опорной строки.")
                }
                lines.append("REFERENCE \(number)")
            }
            if referenceMode == 2 {
                lines.append("REFERENCE " + (try numbers(coordinates, count: model.componentIDs.count)).joined(separator: " "))
            }
            if !model.processIDs.isEmpty {
                if processMode < 3 { lines.append(["FLOW", "FMIDDLE", "FHIGH"][processMode]) }
                else { lines.append("FHOLD " + (try numbers(levels, count: model.processIDs.count)).joined(separator: " ")) }
            }
            if model.amountID != nil, !amount.trimmingCharacters(in: .whitespaces).isEmpty {
                lines.append("AHOLD " + (try numbers(amount, count: 1)).joined())
            }
            issue = nil
            submitted = true
            workspace.runSession(lines.joined(separator: ";\n") + ".", action: MixtureTrace.title)
        } catch { issue = error.localizedDescription }
    }

    private func numbers(_ text: String, count: Int) throws -> [String] {
        let parts = text.split(whereSeparator: \.isWhitespace)
        let values = parts.compactMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
        guard parts.count == count, values.count == count, values.allSatisfy(\.isFinite) else {
            throw SigmaError.invalid("Укажите \(count) числовых значений.")
        }
        return values.map { String($0) }
    }
}
