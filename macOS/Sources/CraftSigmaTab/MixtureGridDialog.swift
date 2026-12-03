import SigmaCore
import SwiftUI

struct MixtureGridDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var response = ""
    @State private var kind = MixtureGrid.Kind.contour
    @State private var mode = 0
    @State private var axes = ["", "", ""]
    @State private var allLevels = false
    @State private var panel = true
    @State private var pseudo = false
    @State private var processHold = 0
    @State private var processValues = ""
    @State private var componentHold = 0
    @State private var componentValues = ""
    @State private var amount = ""
    @State private var levels = ""
    @State private var wireframe = false
    @State private var issues: String?
    @State private var submitted = false

    private var sheet: Worksheet? { workspace.activeSheet }

    private var models: [MixtureRegression.SavedModel] {
        guard let sheet else { return [] }
        return MixtureTrace.available(in: workspace.project?.runs ?? [], sheet: sheet)
    }

    private var current: MixtureRegression.SavedModel? {
        models.first { $0.model.responseColumnID == response } ?? models.first
    }

    private var choices: [String] {
        guard let current else { return [] }
        if mode < 2 { return current.componentIDs }
        return current.processIDs.filter { id in sheet?.columns.first { $0.id == id }?.kind == .numeric }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let current {
                Form {
                    Picker("График", selection: $kind) {
                        ForEach(MixtureGrid.Kind.allCases, id: \.self) { item in Text(item.title).tag(item) }
                    }
                    .accessibilityLabel("Тип графика")
                    Picker("Отклик", selection: $response) {
                        ForEach(models, id: \.model.responseColumnID) { item in
                            Text(item.model.response).tag(item.model.responseColumnID ?? "")
                        }
                    }
                    Picker("Оси", selection: $mode) {
                        Text("Три компонента").tag(0)
                        Text("Все тройки компонентов").tag(1)
                        Text("Две процессные переменные").tag(2)
                        Text("Все пары процессных переменных").tag(3)
                    }
                    if mode == 0 || mode == 2 {
                        ForEach(0..<(mode == 0 ? 3 : 2), id: \.self) { index in
                            Picker("Ось " + ["X", "Y", "Z"][index], selection: $axes[index]) {
                                ForEach(choices, id: \.self) { id in Text(columnName(id)).tag(id) }
                            }
                        }
                    }
                    if mode < 2 {
                        Picker("Единицы осей", selection: $pseudo) {
                            Text("Доли").tag(false)
                            Text("Псевдокомпоненты").tag(true)
                        }
                        if current.componentIDs.count > 3 {
                            Picker("Остальные компоненты", selection: $componentHold) {
                                Text("Нижние границы").tag(0)
                                Text("Средние значения").tag(1)
                                Text("Верхние границы").tag(2)
                                Text("Свои значения").tag(3)
                            }
                            if componentHold == 3 { TextField("Значения компонентов через пробел", text: $componentValues) }
                        }
                    }
                    if !current.processIDs.isEmpty {
                        Toggle("Показать все сочетания уровней", isOn: $allLevels)
                            .accessibilityLabel("Показать все сочетания уровней")
                        if !allLevels {
                            Picker("Фиксированные уровни процесса", selection: $processHold) {
                                Text("Нижние").tag(0)
                                Text("Средние").tag(1)
                                Text("Верхние").tag(2)
                                Text("Свои кодированные уровни").tag(3)
                            }
                            if processHold == 3 { TextField("Уровни от −1 до 1 через пробел", text: $processValues) }
                        }
                    }
                    if current.amountID != nil {
                        TextField("Фиксированное количество смеси", text: $amount)
                    }
                    if allLevels || mode == 1 || mode == 3 {
                        Toggle("Графики рядом в отчёте", isOn: $panel)
                    }
                    if kind == .contour {
                        TextField("Уровни контуров через пробел", text: $levels)
                    } else {
                        Toggle("Каркас", isOn: $wireframe)
                    }
                }.formStyle(.grouped)
            } else {
                Text("Сначала выполните анализ смеси на этом листе.").padding()
            }
            if let text = issues ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) {
                Text(text).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Построить график", action: run).keyboardShortcut(.defaultAction)
                    .disabled(current == nil || workspace.loading || workspace.sessionTask != nil
                              || choices.count < (mode < 2 ? 3 : 2) || (mode == 1 && choices.count > 5))
            }
        }
        .padding(18)
        .frame(width: 580, height: 520)
        .onAppear {
            response = current?.model.responseColumnID ?? ""
            if choices.count < 3 { mode = 2 }
            configureAxes()
        }
        .onChange(of: response) { _, _ in configureAxes() }
        .onChange(of: mode) { _, _ in configureAxes() }
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private func configureAxes() {
        axes = (0..<3).map { choices.indices.contains($0) ? choices[$0] : "" }
    }

    private func columnName(_ id: String) -> String {
        sheet?.columns.first { $0.id == id }?.name ?? id
    }

    private func run() {
        guard workspace.commitEditing(), let current, let id = current.model.responseColumnID else { return }
        do {
            var lines = [kind.rawValue + " " + id]
            if mode == 1 { lines.append("ALLTRIPLETS") }
            else if mode == 3 { lines.append("ALLPAIRS") }
            else {
                let selected = Array(axes.prefix(mode == 0 ? 3 : 2))
                guard Set(selected).count == selected.count, selected.allSatisfy(choices.contains) else {
                    throw SigmaError.invalid("Выберите разные столбцы для осей.")
                }
                lines.append("SINGLE " + selected.joined(separator: " "))
            }
            if mode < 2 && pseudo { lines.append("PSEUDO") }
            if mode < 2 && current.componentIDs.count > 3 {
                if componentHold == 3 { lines.append("CHOLD " + (try numbers(componentValues))) }
                else { lines.append(["CLOW", "CMIDDLE", "CHIGH"][componentHold]) }
            }
            if !current.processIDs.isEmpty {
                if allLevels { lines.append("ALLLEVELS") }
                else if processHold == 3 { lines.append("FHOLD " + (try numbers(processValues))) }
                else { lines.append(["FLOW", "FMIDDLE", "FHIGH"][processHold]) }
            }
            if panel && (allLevels || mode == 1 || mode == 3) { lines.append("PANEL") }
            if current.amountID != nil && !amount.trimmingCharacters(in: .whitespaces).isEmpty {
                lines.append("AHOLD " + (try numbers(amount)))
            }
            if kind == .contour && !levels.trimmingCharacters(in: .whitespaces).isEmpty {
                lines.append("LEVELS " + (try numbers(levels)))
            }
            if kind == .surface && wireframe { lines.append("WIREFRAME") }
            issues = nil
            submitted = true
            workspace.runSession(lines.joined(separator: ";\n") + ".", action: kind.title)
        } catch { issues = error.localizedDescription }
    }

    private func numbers(_ text: String) throws -> String {
        let parts = text.split(whereSeparator: \.isWhitespace)
        let values = parts.compactMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
        guard !values.isEmpty, parts.count == values.count, values.allSatisfy(\.isFinite) else {
            throw SigmaError.invalid("Введите значения через пробел.")
        }
        return values.map { String($0) }.joined(separator: " ")
    }
}
