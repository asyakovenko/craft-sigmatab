import SigmaCore
import SwiftUI

struct SimplexDesignPlotDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var components: Set<String> = []
    @State private var axes = ["", "", "", ""]
    @State private var mode = 0
    @State private var unit = "AMOUNTS"
    @State private var label = 0
    @State private var processes = 1
    @State private var amounts = 1
    @State private var panels = true
    @State private var grid = false
    @State private var componentHold = 0
    @State private var componentValues = ""
    @State private var processValues = ""
    @State private var selectedAmount = ""
    @State private var scaleMinima = ""
    @State private var issue: String?
    @State private var submitted = false

    private var sheet: Worksheet? { workspace.activeSheet }
    private var layout: MixtureDesign.Layout? { sheet?.mixturePlan }
    private var numeric: [Column] { sheet?.columns.filter { $0.kind == .numeric } ?? [] }
    private var chosen: [Column] {
        let preferred = layout?.components ?? []
        let other = numeric.filter { !preferred.contains($0.id) }
        return (preferred.compactMap { id in numeric.first { $0.id == id } } + other).filter { components.contains($0.id) }
    }
    private var axisCount: Int { mode == 2 ? 4 : 3 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form {
                DisclosureGroup("Столбцы компонентов") {
                    ForEach(numeric, id: \.id) { column in
                        Toggle(column.id + " · " + column.name, isOn: Binding(
                            get: { components.contains(column.id) },
                            set: { value in
                                if value { components.insert(column.id) }
                                else { components.remove(column.id) }
                            }
                        ))
                    }
                }
                Picker("Построение", selection: $mode) {
                    Text("Три компонента").tag(0)
                    Text("Все тройки компонентов").tag(1)
                    Text("Матрица четырёх компонентов").tag(2)
                }
                if mode != 1 {
                    ForEach(0..<axisCount, id: \.self) { index in
                        Picker("Компонент " + String(index + 1), selection: $axes[index]) {
                            ForEach(chosen, id: \.id) { column in Text(column.name).tag(column.id) }
                        }
                    }
                }
                Picker("Единицы осей", selection: $unit) {
                    Text("Количества").tag("AMOUNTS")
                    Text("Доли").tag("PROPORTION")
                    Text("Псевдокомпоненты").tag("PSEUDO")
                }
                Picker("Подписи точек", selection: $label) {
                    Text("Без подписей").tag(0)
                    Text("Число повторов").tag(1)
                    if layout != nil {
                        Text("Порядок опытов").tag(2)
                        Text("Тип точки").tag(3)
                    }
                }
                if layout?.process.isEmpty == false {
                    Picker("Процессные переменные", selection: $processes) {
                        Text("Сгруппировать вместе").tag(0)
                        Text("Нижние уровни").tag(1)
                        Text("Верхние уровни").tag(2)
                        Text("Все сочетания уровней").tag(3)
                        Text("Задать уровни").tag(4)
                    }
                    if processes == 4 { TextField("Кодированные уровни через пробел", text: $processValues) }
                }
                if layout?.amount != nil {
                    Picker("Количество смеси", selection: $amounts) {
                        Text("Сгруппировать вместе").tag(0)
                        Text("Первое количество").tag(1)
                        Text("Все количества").tag(2)
                        Text("Задать количество").tag(3)
                    }
                    if amounts == 3 { TextField("Фиксированное количество", text: $selectedAmount) }
                }
                if chosen.count > 3 {
                    Picker("Компоненты вне среза", selection: $componentHold) {
                        Text("Нижние границы").tag(0)
                        Text("Средние значения").tag(1)
                        Text("Верхние границы").tag(2)
                        Text("Задать значения").tag(3)
                    }
                    if componentHold == 3 { TextField("Значения через пробел", text: $componentValues) }
                }
                DisclosureGroup("Оси и панели") {
                    TextField("Минимумы осей через пробел", text: $scaleMinima)
                    Toggle("Линии сетки", isOn: $grid)
                    Toggle("Собрать диаграммы в одном отчёте", isOn: $panels)
                }
            }.formStyle(.grouped)
            if let error = issue ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) {
                Text(error).foregroundStyle(.red).font(.callout)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Построить диаграмму", action: run).keyboardShortcut(.defaultAction)
                    .disabled(chosen.count < axisCount || (mode == 1 && chosen.count > 5) || workspace.sessionTask != nil)
            }
        }
        .padding(18)
        .frame(width: 560, height: 610)
        .onAppear {
            components = Set(layout?.components ?? Array(numeric.prefix(3).map(\.id)))
            configureAxes()
        }
        .onChange(of: components) { _, _ in configureAxes() }
        .onChange(of: workspace.sessionTask == nil) { _, done in
            if done && submitted && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private func configureAxes() {
        axes = (0..<4).map { chosen.indices.contains($0) ? chosen[$0].id : "" }
    }

    private func run() {
        guard workspace.commitEditing() else { return }
        do {
            let ids = chosen.map(\.id)
            var lines = [(mode == 2 ? "SPSIMP " : "SIMPLEX ") + ids.joined(separator: " ")]
            if mode == 2 { lines.append("TYPE 1") }
            if mode == 1 { lines.append("ALLTRIPLETS") }
            else {
                let selected = Array(axes.prefix(axisCount))
                guard Set(selected).count == axisCount, selected.allSatisfy(ids.contains) else {
                    throw SigmaError.invalid("Выберите разные компоненты.")
                }
                lines.append("SINGLE " + selected.joined(separator: " "))
            }
            lines += [unit, panels ? "PANEL" : "SEPARATE"]
            if label == 1 { lines.append("LABEL") }
            if label == 2, let id = layout?.runOrder { lines.append("LABEL " + id) }
            if label == 3, let id = layout?.pointType { lines.append("LABEL " + id) }
            if layout?.process.isEmpty == false {
                switch processes {
                case 0: lines.append("NOPROCESS")
                case 2: lines.append("FHIGH")
                case 3: lines.append("ALLLEVELS")
                case 4: lines.append("FHOLD " + (try numbers(processValues)))
                default: break
                }
            }
            if layout?.amount != nil {
                if amounts == 0 { lines.append("NOAMOUNT") }
                if amounts == 2 { lines.append("ALLAMOUNTS") }
                if amounts == 3 { lines.append("AHOLD " + (try numbers(selectedAmount))) }
            }
            if chosen.count > 3 {
                if componentHold == 3 { lines.append("CHOLD " + (try numbers(componentValues))) }
                else { lines.append(["CLOW", "CMIDDLE", "CHIGH"][componentHold]) }
            }
            if !scaleMinima.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append("CMIN " + (try numbers(scaleMinima)))
            }
            if grid { lines.append("SGRID") }
            issue = nil
            submitted = true
            workspace.runSession(lines.joined(separator: ";\n") + ".", action: MixtureGrid.Kind.simplex.title)
        } catch { issue = error.localizedDescription }
    }

    private func numbers(_ input: String) throws -> String {
        let entries = input.split(whereSeparator: \.isWhitespace)
        let values = entries.compactMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
        guard !values.isEmpty, values.count == entries.count, values.allSatisfy(\.isFinite) else {
            throw SigmaError.invalid("Укажите числовые значения через пробел.")
        }
        return values.map { String($0) }.joined(separator: " ")
    }
}
