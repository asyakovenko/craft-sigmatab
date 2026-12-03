import SigmaCore
import SwiftUI

struct MixtureGridDialog: View {
    @Bindable var workspace: Workspace
    var isOverlay = false
    @Environment(\.dismiss) private var dismiss
    @State private var response = ""
    @State private var selectedResponses: Set<String> = []
    @State private var low: [String: String] = [:]
    @State private var high: [String: String] = [:]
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

    private var overlayResponses: [String] {
        models.compactMap(\.model.responseColumnID).filter(selectedResponses.contains)
    }

    private var current: MixtureRegression.SavedModel? {
        let id = isOverlay ? overlayResponses.first : response
        return models.first { $0.model.responseColumnID == id } ?? models.first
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
                    if isOverlay {
                        Section("Отклики и допустимые интервалы") {
                            ForEach(models, id: \.model.responseColumnID) { model in
                                if let id = model.model.responseColumnID {
                                    HStack {
                                        Toggle(model.model.response, isOn: selection(for: id))
                                            .disabled(!selectedResponses.contains(id) && selectedResponses.count >= 10)
                                        Spacer()
                                        if selectedResponses.contains(id) {
                                            TextField("Нижний", text: limit($low, id: id), prompt: Text("Нижний"))
                                                .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 80)
                                                .accessibilityLabel(model.model.response + " · нижний предел")
                                            TextField("Верхний", text: limit($high, id: id), prompt: Text("Верхний"))
                                                .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 80)
                                                .accessibilityLabel(model.model.response + " · верхний предел")
                                        }
                                    }
                                }
                            }
                        }
                    } else {
                        Picker("График", selection: $kind) {
                            ForEach([MixtureGrid.Kind.contour, .surface], id: \.self) { item in Text(item.title).tag(item) }
                        }
                        .accessibilityLabel("Тип графика")
                        Picker("Отклик", selection: $response) {
                            ForEach(models, id: \.model.responseColumnID) { item in
                                Text(item.model.response).tag(item.model.responseColumnID ?? "")
                            }
                        }
                    }
                    Picker("Оси", selection: $mode) {
                        Text("Три компонента").tag(0)
                        if !isOverlay { Text("Все тройки компонентов").tag(1) }
                        Text("Две процессные переменные").tag(2)
                        if !isOverlay { Text("Все пары процессных переменных").tag(3) }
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
                        if !isOverlay {
                            Toggle("Показать все сочетания уровней", isOn: $allLevels)
                                .accessibilityLabel("Показать все сочетания уровней")
                        }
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
                    if !isOverlay && kind == .contour {
                        TextField("Уровни контуров через пробел", text: $levels)
                    } else if !isOverlay && kind == .surface {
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
                              || (isOverlay && selectedResponses.isEmpty)
                              || choices.count < (mode < 2 ? 3 : 2) || (mode == 1 && choices.count > 5))
            }
        }
        .padding(18)
        .frame(width: 580, height: isOverlay ? 610 : 520)
        .onAppear {
            response = current?.model.responseColumnID ?? ""
            if isOverlay {
                selectedResponses = Set(models.compactMap(\.model.responseColumnID).prefix(10))
            }
            if choices.count < 3 { mode = 2 }
            configureAxes()
        }
        .onChange(of: response) { _, _ in configureAxes() }
        .onChange(of: mode) { _, _ in configureAxes() }
        .onChange(of: overlayResponses.first) { _, _ in configureAxes() }
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private func selection(for id: String) -> Binding<Bool> {
        Binding(get: { selectedResponses.contains(id) }, set: { selected in
            if selected { selectedResponses.insert(id) }
            else { selectedResponses.remove(id) }
        })
    }

    private func limit(_ values: Binding<[String: String]>, id: String) -> Binding<String> {
        Binding(get: { values.wrappedValue[id, default: ""] }, set: { values.wrappedValue[id] = $0 })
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
            let selectedKind = isOverlay ? MixtureGrid.Kind.overlay : kind
            var lines = [selectedKind.rawValue + (isOverlay ? "" : " " + id)]
            if isOverlay {
                let bounds = try overlayResponses.flatMap { id in
                    let first = try numbers(low[id, default: ""])
                    let last = try numbers(high[id, default: ""])
                    guard let a = Double(first), let b = Double(last), a < b else {
                        throw SigmaError.invalid("Для каждого отклика задайте нижний предел меньше верхнего.")
                    }
                    return [first, last]
                }
                lines += ["RESPONSE " + overlayResponses.joined(separator: " "), "LEVELS " + bounds.joined(separator: " ")]
            }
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
            if !isOverlay && kind == .contour && !levels.trimmingCharacters(in: .whitespaces).isEmpty {
                lines.append("LEVELS " + (try numbers(levels)))
            }
            if kind == .surface && wireframe { lines.append("WIREFRAME") }
            issues = nil
            submitted = true
            workspace.runSession(lines.joined(separator: ";\n") + ".", action: selectedKind.title)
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
