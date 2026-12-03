import SigmaCore
import SwiftUI

struct ModifyDesignDialog: View {
    private enum Operation: String, CaseIterable {
        case factors = "Имена и уровни факторов"
        case replicate = "Повторить план"
        case randomize = "Рандомизировать порядок опытов"
        case renumber = "Пронумеровать по порядку строк"
        case fold = "Свернуть план"
        case axial = "Добавить осевые точки"
        case includeSignal = "Добавить сигнальный фактор"
        case extendSignal = "Добавить уровни сигнала"
        case ignoreSignal = "Исключить сигнальный фактор"
    }

    @Bindable var workspace: Workspace
    let display: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var operation: Operation = .factors
    @State private var unit = ""
    @State private var mixtureUnit = ""
    @State private var order = ""
    @State private var excluded: Set<String> = []
    @State private var names: [String: String] = [:]
    @State private var levels: [String: String] = [:]
    @State private var copies = 2
    @State private var block = ""
    @State private var plot = ""
    @State private var seed = ""
    @State private var createCopy = false
    @State private var submitted = false
    @State private var signalName = "Signal"
    @State private var signalLevels = ""
    @State private var foldFactors: Set<String> = []
    @State private var alphaMode = ""
    @State private var alpha = ""
    @State private var axialCenters = ""

    private var sheet: Worksheet? { workspace.activeSheet }
    private var factorial: FactorialAnalysis.Layout? { sheet?.responseSurfacePlan?.columns ?? sheet?.factorialLayout }
    private var mixture: MixtureDesign.Layout? { sheet?.mixturePlan }
    private var runOrder: String? { factorial?.runOrder ?? mixture?.runOrder }
    private var standardOrder: String? { factorial?.standardOrder ?? mixture?.standardOrder }
    private var blockID: String? { factorial?.block ?? mixture?.block }
    private var title: String { display ? ModifyDesign.displayTitle : ModifyDesign.title }
    private var factorIDs: [String] {
        if let mixture { return mixture.components + mixture.process }
        return factorial?.factors ?? sheet?.taguchiPlan?.factors ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let sheet, !factorIDs.isEmpty {
                Form {
                    if display {
                        displayControls(for: sheet)
                    } else {
                        Picker("Изменение", selection: $operation) {
                            ForEach(Operation.allCases.filter { choice in
                                switch choice {
                                case .factors: true
                                case .replicate: runOrder != nil && standardOrder != nil && blockID != nil
                                case .randomize, .renumber: runOrder != nil
                                case .fold: sheet.factorialLayout?.isGeneralFull != true
                                    && sheet.factorialLayout != nil && sheet.factorialLayout?.center != nil
                                case .axial:
                                    sheet.factorialLayout?.isGeneralFull != true && sheet.factorialLayout?.center != nil
                                        && sheet.factorialLayout?.splitPlot == nil
                                        && factorIDs.allSatisfy { id in
                                            if let levels = sheet.factorialLayout?.levels[id] { return levels.first?.number != nil }
                                            return sheet.columns.first(where: { $0.id == id })?.kind == .numeric
                                        }
                                case .includeSignal: sheet.taguchiPlan != nil && sheet.taguchiPlan?.signal == nil
                                case .extendSignal, .ignoreSignal: sheet.taguchiPlan?.signal != nil
                                }
                            }, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        modificationControls(for: sheet)
                    }
                    Toggle("Поместить план на новый лист", isOn: $createCopy)
                }.formStyle(.grouped)
            } else {
                Text("Откройте лист с определённым планом эксперимента.")
                    .foregroundStyle(.secondary)
            }
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismiss() }
                Button("Применить") {
                    let lines = ["MDESIGN"] + clauses + (createCopy ? ["NEWWS"] : [])
                    submitted = true
                    workspace.runSession(lines.joined(separator: ";\n") + ".", action: title)
                }.keyboardShortcut(.defaultAction)
                    .disabled(factorIDs.isEmpty || clauses.isEmpty || workspace.loading || workspace.sessionTask != nil)
            }
        }
        .padding(16)
        .frame(width: 570, height: display ? 395 : 530)
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted, finished, workspace.sessionIssue == nil, workspace.error == nil { dismiss() }
        }
    }

    @ViewBuilder private func displayControls(for sheet: Worksheet) -> some View {
        if let runOrder, let standardOrder {
            Picker("Порядок строк", selection: $order) {
                Text("Текущий").tag("")
                Text("Порядок опытов").tag(runOrder)
                Text("Стандартный").tag(standardOrder)
            }
            if !order.isEmpty { exclusions(for: sheet) }
        }
        if mixture == nil || mixture?.process.isEmpty == false {
            Picker("Уровни факторов", selection: $unit) {
                Text("Текущие единицы").tag("")
                Text("Кодированные").tag("CODED")
                Text("Естественные").tag("UNCODED")
            }
        }
        if mixture != nil {
            Picker("Единицы компонентов", selection: $mixtureUnit) {
                Text("Текущие единицы").tag("")
                Text("Количество").tag("AMOUNT")
                Text("Доли").tag("PROPORTION")
                Text("Псевдокомпоненты").tag("PSEUDO")
            }
        }
    }

    @ViewBuilder private func modificationControls(for sheet: Worksheet) -> some View {
        switch operation {
        case .factors:
            ForEach(sheet.columns.filter { factorIDs.contains($0.id) }) { column in
                Section(column.id + " · " + column.name) {
                    TextField("Новое имя", text: field($names, for: column.id), prompt: Text(column.name))
                    if mixture?.components.contains(column.id) != true {
                        TextField("Новые уровни", text: field($levels, for: column.id),
                                  prompt: Text(levelPrompt(for: column.id)))
                    }
                }
            }
        case .replicate:
            Stepper("Добавить повторов: \(copies - 1)", value: $copies, in: 2...11)
        case .randomize:
            TextField("База генератора", text: $seed, prompt: Text("Выбрать автоматически"))
            if let blockID { groupPicker("Блок", selection: $block, columnID: blockID, sheet: sheet) }
            if let plotID = factorial?.splitPlot?.wholePlots {
                groupPicker("Целый участок", selection: $plot, columnID: plotID, sheet: sheet)
            }
            if let runOrder {
                Toggle("Переставить строки по порядку опытов", isOn: Binding(
                    get: { order == runOrder }, set: { order = $0 ? runOrder : "" }))
                if !order.isEmpty { exclusions(for: sheet) }
            }
        case .fold:
            Section("Факторы свёртки. Пустой выбор сворачивает все факторы") {
                ForEach(sheet.columns.filter { factorIDs.contains($0.id) }) { column in
                    Toggle(column.name, isOn: Binding(get: { foldFactors.contains(column.id) }, set: {
                        if $0 { foldFactors.insert(column.id) } else { foldFactors.remove(column.id) }
                    }))
                }
            }
        case .axial:
            Picker("Расстояние α", selection: $alphaMode) {
                Text("Автоматически").tag("")
                Text("На гранях (α = 1)").tag("FACE")
                Text("Задать значение").tag("ALPHA")
            }
            if alphaMode == "ALPHA" { TextField("Значение α", text: $alpha) }
            TextField("Центральные точки", text: $axialCenters, prompt: Text("Автоматически"))
        case .includeSignal, .extendSignal:
            if operation == .includeSignal { TextField("Имя сигнального фактора", text: $signalName) }
            TextField("Уровни сигнала", text: $signalLevels, prompt: Text("Числа через пробел"))
        case .renumber, .ignoreSignal:
            EmptyView()
        }
    }

    private func groupPicker(_ label: String, selection: Binding<String>, columnID: String, sheet: Worksheet) -> some View {
        let groups = Set(sheet.columns.first { $0.id == columnID }?.values.compactMap {
            $0.number.flatMap(Int.init(exactly:))
        } ?? []).sorted()
        return Picker(label, selection: selection) {
            Text("Все").tag("")
            ForEach(groups, id: \.self) { Text(String($0)).tag(String($0)) }
        }
    }

    private func exclusions(for sheet: Worksheet) -> some View {
        let design = ModifyDesign.designColumns(in: sheet)
        return Section("Столбцы, которые сохранят порядок") {
            ForEach(sheet.visibleColumns.filter { !design.contains($0.id) && $0.dataRowCount > 0 }) { column in
                Toggle(column.id + " · " + column.name, isOn: Binding(
                    get: { excluded.contains(column.id) },
                    set: { if $0 { excluded.insert(column.id) } else { excluded.remove(column.id) } }
                ))
            }
        }
    }

    private func field(_ values: Binding<[String: String]>, for id: String) -> Binding<String> {
        Binding(get: { values.wrappedValue[id, default: ""] }, set: { values.wrappedValue[id] = $0 })
    }

    private func levelPrompt(for id: String) -> String {
        let current: [Cell]?
        if let mixture, let index = mixture.process.firstIndex(of: id) { current = mixture.processLevels[index] }
        else if let taguchi = sheet?.taguchiPlan, let index = taguchi.factors.firstIndex(of: id) { current = taguchi.levels[index] }
        else { current = factorial?.levels[id] }
        return current?.map { cell in
            if case .text(let value) = cell { return quote(value) }
            return cell.editingText
        }.joined(separator: " ") ?? "Уровни через пробел"
    }

    private var clauses: [String] {
        func sorting() -> [String] {
            guard !order.isEmpty else { return [] }
            return ["SORT " + order] + (excluded.isEmpty ? [] : ["EXCLUDE " + excluded.sorted().joined(separator: " ")])
        }
        if display { return [unit, mixtureUnit].filter { !$0.isEmpty } + sorting() }
        switch operation {
        case .factors:
            return factorIDs.flatMap { id -> [String] in
                let name = names[id, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
                let values = levels[id, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty || !values.isEmpty else { return [] }
                return ["VAR " + id] + (name.isEmpty ? [] : ["NAME " + quote(name)])
                    + (values.isEmpty ? [] : ["LEVELS " + values])
            }
        case .replicate: return ["REPLICATE \(copies)"]
        case .renumber: return ["RENUMBER"]
        case .ignoreSignal: return ["SIGNAL", "IGNORE"]
        case .fold:
            return foldFactors.isEmpty ? ["FOLD"] : factorIDs.filter(foldFactors.contains).map { "FOLD " + $0 }
        case .axial:
            let centers = axialCenters.trimmingCharacters(in: .whitespacesAndNewlines)
            let distance = alpha.trimmingCharacters(in: .whitespacesAndNewlines)
            guard alphaMode != "ALPHA" || !distance.isEmpty else { return [] }
            let mode = alphaMode == "ALPHA" ? ["ALPHA " + distance] : alphaMode.isEmpty ? [] : [alphaMode]
            return ["AXIAL"] + mode + (centers.isEmpty ? [] : ["CENTER " + centers])
        case .includeSignal, .extendSignal:
            let values = signalLevels.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !values.isEmpty else { return [] }
            let add = operation == .includeSignal ? ["INCLUDE", "SNAME " + quote(signalName)] : []
            return ["SIGNAL"] + add + ["SLEVEL " + values]
        case .randomize:
            let base = seed.trimmingCharacters(in: .whitespacesAndNewlines)
            return ["RANDOMIZE"] + (base.isEmpty ? [] : ["BASE " + base])
                + (block.isEmpty ? [] : ["BLOCKS " + block])
                + (plot.isEmpty ? [] : ["WP " + plot]) + sorting()
        }
    }

    private func quote(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
