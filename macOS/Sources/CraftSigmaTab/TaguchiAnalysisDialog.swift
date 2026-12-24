import Charts
import SigmaCore
import SwiftUI

struct TaguchiAnalysisDialog: View {
    enum Mode { case define, analyze, predict }
    let mode: Mode
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var factors = Set<String>()
    @State private var keepDesign = true
    @State private var savedDesign: [String]?
    @State private var responses = Set<String>()
    @State private var signal = ""
    @State private var goal = TaguchiAnalysis.Goal.nominal
    @State private var reference = 0
    @State private var conflictingReference = false
    @State private var conflictingReferenceDetails = ""
    @State private var signalValue = "0"
    @State private var responseValue = "0"
    @State private var adjusted = false
    @State private var logDeviation = false
    @State private var model = true
    @State private var graphs = false
    @State private var signalPlots = false
    @State private var tableSelection: Set<TaguchiAnalysis.Characteristic> = [.sn, .mean, .slope]
    @State private var modelSelection: Set<TaguchiAnalysis.Characteristic>?
    @State private var graphSelection: Set<TaguchiAnalysis.Characteristic>?
    @State private var storage = Set<TaguchiAnalysis.Storage>()
    @State private var residualFourPack = false
    @State private var residualPlots = Set<MovingAverage.ResidualPlot>()
    @State private var residualVariables = Set<String>()
    @State private var importedResidualVariableOrder: [String] = []
    @State private var residualType = 1
    @State private var residualOrder = ""
    @State private var interactions = ""
    @State private var separateInteractions = false
    @State private var matrixRows: [String] = []
    @State private var matrixColumns: [String] = []
    @State private var levels: [String: Cell] = [:]
    @State private var issue: String?
    @State private var submitted = false

    private var sheet: Worksheet? { workspace.activeSheet }

    nonisolated static func orderedSelection(_ selected: Set<String>, preferred: [String], columns: [String]) -> [String] {
        var remaining = selected.intersection(columns)
        return (preferred + columns).filter { remaining.remove($0) != nil }
    }

    // ROBUST groups runs by DESIGN even when only some main effects enter the model.
    nonisolated static func designClause(plan: [String], factors: Set<String>, responses: Set<String>,
                                         signal: String) -> String? {
        guard factors.count >= 2, factors.isStrictSubset(of: plan),
              responses.isDisjoint(with: plan), !plan.contains(signal) else { return nil }
        return "DESIGN " + plan.joined(separator: " ")
    }

    private func designClause(in sheet: Worksheet) -> String? {
        if let savedDesign, let clause = Self.designClause(plan: savedDesign, factors: factors, responses: responses, signal: signal) {
            return clause
        }
        return Self.designClause(plan: sheet.taguchiPlan?.factors ?? [], factors: factors, responses: responses, signal: signal)
    }

    private var saved: [TaguchiAnalysis.SavedModel] {
        guard let sheet else { return [] }
        return workspace.project?.runs.last {
            $0.worksheetID == sheet.id && $0.worksheetRevision == sheet.dataRevision && $0.taguchiModels?.isEmpty == false
        }?.taguchiModels ?? []
    }


    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form {
                if mode == .predict {
                    ForEach(TaguchiAnalysis.predictors(in: saved)) { predictor in
                        Picker(predictor.name, selection: Binding(get: {
                            levels[predictor.id] ?? predictor.levels.first ?? .missing
                        }, set: { levels[predictor.id] = $0 })) {
                            ForEach(predictor.levels, id: \.self) { Text($0.text).tag($0) }
                        }
                    }
                    if saved.isEmpty { Text("Сначала выполните анализ Тагути с линейными моделями.") }
                } else if let sheet {
                    Section("Управляемые факторы") {
                        columns(sheet.columns.filter { $0.kind != .dateSerial && $0.id != signal && !responses.contains($0.id) },
                                selected: $factors)
                        if mode == .analyze, let clause = designClause(in: sheet) {
                            Toggle("Различать опыты по факторам \(clause.dropFirst("DESIGN ".count))", isOn: $keepDesign)
                            Text("В модель войдут только отмеченные факторы. Если снять флажок, опыты с одинаковыми значениями отмеченных факторов объединятся.")
                                .font(.caption)
                        }
                    }
                    Picker("Сигнальный фактор", selection: $signal) {
                        Text("Без сигнала").tag("")
                        ForEach(sheet.columns.filter { $0.kind == .numeric && !factors.contains($0.id) && !responses.contains($0.id) }) {
                            Text($0.name).tag($0.id)
                        }
                    }
                    if mode == .analyze {
                        Section("Отклики при разных условиях шума") {
                            columns(sheet.columns.filter { $0.kind == .numeric && !factors.contains($0.id) && $0.id != signal },
                                    selected: $responses)
                        }
                        if signal.isEmpty {
                            Picker("Цель отношения сигнал/шум", selection: $goal) {
                                ForEach(TaguchiAnalysis.Goal.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                        } else {
                            Picker("Опорная точка", selection: $reference) {
                                Text("Фиксированная").tag(0)
                                Text("Средний отклик на уровне сигнала").tag(1)
                                Text("Свободный интерсепт").tag(2)
                            }
                            if conflictingReference {
                                Text("В проекте одновременно сохранены два режима опорной точки. Проверьте выбранный режим и значения перед расчётом.")
                                    .font(.caption)
                                if !conflictingReferenceDetails.isEmpty {
                                    Text(conflictingReferenceDetails).font(.caption)
                                }
                            }
                            if reference < 2 { TextField("Опорный уровень сигнала", text: $signalValue) }
                            if reference == 0 { TextField("Опорный отклик", text: $responseValue) }
                        }
                        if !signal.isEmpty || goal == .nominal { Toggle("Скорректированное отношение сигнал/шум", isOn: $adjusted) }
                        Toggle("Логарифм стандартного отклонения", isOn: $logDeviation)
                        DisclosureGroup("Таблицы откликов") {
                            ForEach(responseTableCharacteristics, id: \.self) { characteristic in
                                Toggle(characteristic.title, isOn: Binding(
                                    get: { tableSelection.contains(characteristic) },
                                    set: { enabled in
                                        if enabled { tableSelection.insert(characteristic) }
                                        else { tableSelection.remove(characteristic) }
                                    }
                                ))
                            }
                        }
                        Toggle("Линейные модели и ANOVA", isOn: $model)
                        if model { outputChoices("Показатели для моделей", selection: $modelSelection) }
                        Toggle("Графики главных эффектов", isOn: $graphs)
                        if graphs { outputChoices("Показатели для графиков", selection: $graphSelection) }
                        DisclosureGroup("Сохранение результатов") {
                            ForEach(TaguchiAnalysis.Storage.allCases.filter {
                                $0.isAvailable(dynamic: !signal.isEmpty, model: true)
                            }, id: \.self) { output in
                                Toggle(output.title, isOn: Binding(
                                    get: { storage.contains(output) },
                                    set: { enabled in
                                        if enabled { storage.insert(output) }
                                        else { storage.remove(output) }
                                    }
                                ))
                                .disabled(!output.isAvailable(dynamic: !signal.isEmpty, model: model))
                            }
                        }
                        if !signal.isEmpty {
                            Toggle("Отклик от сигнала с линией подгонки", isOn: $signalPlots)
                        }
                        if model || graphs {
                            TextField("Взаимодействия, например C1*C2", text: $interactions)
                        }
                        if graphs && !interactions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Picker("Графики взаимодействий", selection: $separateInteractions) {
                                Text("Матрица").tag(false)
                                Text("Отдельные графики").tag(true)
                            }
                            if !separateInteractions {
                                let axes = sheet.columns.filter { factors.contains($0.id) && interactionFactorIDs.contains($0.id) }
                                DisclosureGroup("Строки и столбцы матрицы") {
                                    Text("Без выбора используются все факторы взаимодействий.").font(.caption)
                                    Text("Строки").font(.subheadline)
                                    columns(axes, selected: axisSelection($matrixRows, columns: axes))
                                    Text("Столбцы").font(.subheadline)
                                    columns(axes, selected: axisSelection($matrixColumns, columns: axes))
                                }
                            }
                        }
                        if model {
                            SeriesResidualFields(sheet: sheet, plots: $residualPlots, columns: $residualVariables,
                                                 fourPack: $residualFourPack)
                            if residualFourPack || !residualPlots.isEmpty || !residualVariables.isEmpty {
                                Picker("Тип остатков", selection: $residualType) {
                                    Text("Обычные").tag(1)
                                    Text("Стандартизованные").tag(2)
                                    Text("Удалённые студентизированные").tag(3)
                                }
                            }
                            if residualFourPack || residualPlots.contains(.order) {
                                Picker("Порядок наблюдений", selection: $residualOrder) {
                                    Text("По строкам листа").tag("")
                                    ForEach(sheet.columns.filter { $0.kind != .text }) { column in
                                        Text(column.name).tag(column.id)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            if let message = issue ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) {
                Text(message).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(mode == .define ? "Определить план" : "Выполнить", action: run)
                    .keyboardShortcut(.defaultAction)
                    .disabled(workspace.loading || workspace.sessionTask != nil || sheet == nil
                              || (mode == .predict ? saved.isEmpty : factors.count < 2 || (mode == .analyze && responses.isEmpty)))
            }
        }
        .padding(18)
        .frame(width: 550, height: mode == .analyze ? 620 : 430)
        .onAppear {
            if let design = sheet?.taguchiPlan {
                factors = Set(design.factors)
                signal = design.signal ?? ""
                interactions = design.interactions.compactMap { pair -> String? in
                    guard design.factors.indices.contains(pair.first), design.factors.indices.contains(pair.second) else { return nil }
                    return design.factors[pair.first] + "*" + design.factors[pair.second]
                }.joined(separator: " ")
            }
            if mode == .analyze, let sheet, let inputs = TaguchiAnalysis.importedInputs(in: sheet) {
                factors = Set(inputs.factorIDs)
                keepDesign = inputs.groupingIDs.map { Set($0) != Set(inputs.factorIDs) } ?? true
                savedDesign = keepDesign ? inputs.groupingIDs : nil
                responses = Set(inputs.responseIDs)
                signal = inputs.signalID ?? ""
                interactions = inputs.interactionTerms.joined(separator: " ")
                residualOrder = inputs.residualOrderID ?? ""
                restoreOptions(inputs.settings)
            }
        }
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private func columns(_ columns: [Column], selected: Binding<Set<String>>) -> some View {
        ScrollView {
            VStack(alignment: .leading) {
                ForEach(columns) { column in
                    Toggle("\(column.id)  \(column.name)", isOn: Binding(get: {
                        selected.wrappedValue.contains(column.id)
                    }, set: { enabled in
                        if enabled { selected.wrappedValue.insert(column.id) }
                        else { selected.wrappedValue.remove(column.id) }
                    }))
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.frame(maxHeight: 110)
    }

    private func run() {
        guard workspace.commitEditing(), let sheet else { return }
        do {
            let ids = sheet.columns.map(\.id)
            let selected = Self.orderedSelection(factors, preferred: sheet.taguchiPlan?.factors ?? [], columns: ids)
            switch mode {
            case .define:
                let design = try TaguchiAnalysis.define(in: sheet, factorIDs: selected, signalID: signal.isEmpty ? nil : signal)
                workspace.changeWorkbook(TaguchiAnalysis.customTitle) { book in
                    try book.replaceSheet(design)
                    return design.id
                }
                if workspace.error == nil { dismiss() }
            case .analyze:
                let modelTerms = model || graphs ? try Self.interactionTerms(interactions, selected: selected) : []
                let responseOrder = TaguchiAnalysis.importedInputs(in: sheet)?.responseIDs ?? []
                let inputs = Self.orderedSelection(responses, preferred: responseOrder, columns: ids)
                var lines = ["ROBUST " + inputs.joined(separator: " ") + " = " + (selected + modelTerms).joined(separator: " ")]
                if keepDesign, let clause = designClause(in: sheet) { lines.append(clause) }
                if signal.isEmpty {
                    lines.append(goal.rawValue)
                } else {
                    lines.append("DYNAMIC " + signal)
                    switch reference {
                    case 0: lines += ["SREF \(try number(signalValue))", "YREF \(try number(responseValue))"]
                    case 1: lines.append("SREF \(try number(signalValue))")
                    default: lines.append("NOREF")
                    }
                }
                if adjusted && (!signal.isEmpty || goal == .nominal) { lines.append("ADJUST") }
                if logDeviation { lines.append("LOGSTD") }
                lines += responseTableCharacteristics.filter(tableSelection.contains).map(\.tableOption)
                if model {
                    lines += ["DOE"] + outputCommands(modelSelection, prefix: "A")
                    let numericIDs = sheet.columns.filter { $0.kind != .text }.map(\.id)
                    let variables = Self.orderedSelection(residualVariables, preferred: importedResidualVariableOrder,
                                                          columns: numericIDs)
                    if residualFourPack || !residualPlots.isEmpty || !variables.isEmpty {
                        lines.append("RTYPE " + String(residualType))
                        let order = numericIDs.contains(residualOrder) ? " " + residualOrder : ""
                        if residualFourPack {
                            lines.append("GFOURPACK" + order)
                        } else {
                            lines += MovingAverage.ResidualPlot.allCases.filter(residualPlots.contains).map {
                                $0.rawValue + ($0 == .order ? order : "")
                            }
                        }
                        if !variables.isEmpty { lines.append("GVARIABLE " + variables.joined(separator: " ")) }
                    }
                }
                if graphs {
                    lines += outputCommands(graphSelection, prefix: "G")
                    if !modelTerms.isEmpty {
                        if separateInteractions { lines.append("INTSEP") }
                        else {
                            let axes = selected.filter(interactionFactorIDs.contains)
                            let rows = matrixRows.filter(axes.contains)
                            let columns = matrixColumns.filter(axes.contains)
                            if !rows.isEmpty { lines.append("INTROWS " + rows.joined(separator: " ")) }
                            if !columns.isEmpty { lines.append("INTCOLS " + columns.joined(separator: " ")) }
                        }
                    }
                }
                if !signal.isEmpty && signalPlots { lines.append("GSCATTER") }
                let stored = try TaguchiAnalysis.storageCommands(storage, in: sheet, dynamic: !signal.isEmpty,
                                                                  models: model ? Set(Self.selectedOutputs(modelSelection, dynamic: !signal.isEmpty)) : [])
                lines += stored.options
                let command = lines.joined(separator: ";\n") + "." + (stored.followup.map { "\n" + $0 } ?? "")
                issue = nil
                submitted = true
                workspace.runSession(command, action: TaguchiAnalysis.title)
            case .predict:
                workspace.addResult(try TaguchiAnalysis.predict(saved, levels: levels, in: sheet))
                dismiss()
            }
        } catch { issue = error.localizedDescription }
    }

    private func restoreOptions(_ settings: TaguchiAnalysis.ImportedSettings) {
        conflictingReference = settings.hasConflictingReference
        if case .fixed(let input, let output) = settings.conflictingFixedReference {
            conflictingReferenceDetails = "Сохранённая фиксированная точка: сигнал \(input), отклик \(output)."
        }
        if let value = settings.goal { goal = value }
        switch settings.reference {
        case .fixed(let input, let output):
            reference = 0
            signalValue = String(input)
            responseValue = String(output)
        case .average(let input):
            reference = 1
            signalValue = String(input)
        case .free: reference = 2
        case nil: break
        }
        if let value = settings.adjusted { adjusted = value }
        if let value = settings.logDeviation { logDeviation = value }
        if let tables = settings.tables { tableSelection = tables }
        modelSelection = settings.models
        graphSelection = settings.graphs
        storage = settings.storage
        signalPlots = settings.plotLayout.signalScatter
        separateInteractions = settings.plotLayout.separateInteractions
        matrixRows = settings.plotLayout.rowIDs
        matrixColumns = settings.plotLayout.columnIDs
        residualFourPack = settings.residuals.fourPack
        residualPlots = settings.residuals.plots
        residualVariables = Set(settings.residuals.variableIDs)
        importedResidualVariableOrder = settings.residuals.variableIDs
        if let value = settings.residuals.type { residualType = value }
        if let values = modelSelection { model = !values.isEmpty }
        if let values = graphSelection { graphs = !values.isEmpty }
    }

    private func axisSelection(_ ordered: Binding<[String]>, columns: [Column]) -> Binding<Set<String>> {
        Binding(get: { Set(ordered.wrappedValue) }, set: { selected in
            let retained = ordered.wrappedValue.filter(selected.contains)
            ordered.wrappedValue = retained + columns.map(\.id).filter { selected.contains($0) && !retained.contains($0) }
        })
    }

    private var responseTableCharacteristics: [TaguchiAnalysis.Characteristic] {
        [.sn, signal.isEmpty ? .mean : .slope, .deviation]
    }

    nonisolated static func selectedOutputs(_ selection: Set<TaguchiAnalysis.Characteristic>?,
                                            dynamic: Bool) -> [TaguchiAnalysis.Characteristic] {
        let center: TaguchiAnalysis.Characteristic = dynamic ? .slope : .mean
        let ordered: [TaguchiAnalysis.Characteristic] = [.sn, .deviation, center]
        guard let selection, !selection.isEmpty else { return ordered }
        return ordered.filter { value in
            selection.contains(value) || (value == center && selection.contains(dynamic ? .mean : .slope))
        }
    }

    private func outputChoices(_ title: String, selection: Binding<Set<TaguchiAnalysis.Characteristic>?>) -> some View {
        let chosen = Self.selectedOutputs(selection.wrappedValue, dynamic: !signal.isEmpty)
        return DisclosureGroup(title) {
            ForEach(responseTableCharacteristics, id: \.self) { value in
                Toggle(value.title, isOn: Binding(get: { chosen.contains(value) }, set: { enabled in
                    var next = Set(Self.selectedOutputs(selection.wrappedValue, dynamic: !signal.isEmpty))
                    if enabled { next.insert(value) } else { next.remove(value) }
                    if !next.isEmpty { selection.wrappedValue = next }
                }))
                .disabled(chosen == [value])
            }
        }
    }

    private func outputCommands(_ selection: Set<TaguchiAnalysis.Characteristic>?, prefix: String) -> [String] {
        Self.selectedOutputs(selection, dynamic: !signal.isEmpty).map { characteristic in
            switch characteristic {
            case .sn: prefix + "SN"
            case .mean: prefix + "MEANS"
            case .slope: prefix + "SLOPES"
            case .deviation: prefix + "STDS"
            }
        }
    }

    private func number(_ text: String) throws -> Double {
        guard let value = Double(text.replacingOccurrences(of: ",", with: ".")), value.isFinite else {
            throw SigmaError.invalid("Укажите числовое значение опорной точки.")
        }
        return value
    }

    private var interactionFactorIDs: Set<String> {
        Set(interactions.uppercased().split { $0.isWhitespace || $0 == "," || $0 == "*" }.map(String.init))
    }

    nonisolated static func interactionTerms(_ input: String, selected: [String]) throws -> [String] {
        let normalized = input.uppercased().replacingOccurrences(of: #"\s*\*\s*"#, with: "*", options: .regularExpression)
        let terms = normalized.split { $0.isWhitespace || $0 == "," }
        for term in terms {
            let pair = term.split(separator: "*", omittingEmptySubsequences: false).map(String.init)
            guard pair.count == 2, pair[0] != pair[1], pair.allSatisfy(selected.contains) else {
                throw SigmaError.invalid("Укажите пары столбцов факторов через *, например C1*C2.")
            }
        }
        return terms.map(String.init)
    }
}

struct TaguchiSignalPlots: View {
    let tables: [MinitabProjectTable]
    var showTitle = true

    var body: some View {
        let points = tables.lazy.flatMap { $0.rows.dropFirst() }.filter { $0.count == 3 }
        let signals = points.lazy.compactMap { $0[0].number }
        let x = domain(signals)
        let ticks = Self.signalTicks(signals)
        let y = domain(points.lazy.flatMap { [$0[1].number, $0[2].number] }.compactMap { $0 })
        VStack(alignment: .leading, spacing: 12) {
            if showTitle { Text("Отклик от сигнала").font(.headline) }
            ForEach(Array(stride(from: 0, to: tables.count, by: 9)), id: \.self) { start in
                let page = tables[start..<min(start + 9, tables.count)]
                if tables.count > 9 { Text("Страница \(start / 9 + 1)").font(.subheadline) }
                ViewThatFits(in: .horizontal) {
                    if page.count != 4 { grid(page, columns: 3, x: x, y: y, ticks: ticks) }
                    grid(page, columns: 2, x: x, y: y, ticks: ticks)
                    grid(page, columns: 1, x: x, y: y, ticks: ticks)
                }
            }
        }
    }

    private func grid(_ page: ArraySlice<MinitabProjectTable>, columns: Int,
                      x: ClosedRange<Double>, y: ClosedRange<Double>, ticks: [Double]?) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 210), spacing: 10, alignment: .top),
                                 count: columns), spacing: 10) {
            ForEach(page.indices, id: \.self) { index in
                let table = page[index]
                if let stats = table.rows.first, stats.count == 3, table.headers.count == 3 {
                    panel(table, statistics: stats, x: x, y: y, ticks: ticks)
                }
            }
        }
    }

    private func panel(_ table: MinitabProjectTable, statistics: [Cell],
                       x: ClosedRange<Double>, y: ClosedRange<Double>, ticks: [Double]?) -> some View {
        let points = table.rows.dropFirst().filter { $0.count == 3 }
        let fitted = points.compactMap { row -> (x: Double, y: Double)? in
            guard let x = row[0].number, let y = row[2].number else { return nil }
            return (x, y)
        }
        return VStack(alignment: .leading, spacing: 6) {
            Text(table.title ?? "Опыт").font(.subheadline.weight(.semibold))
            Chart {
                ForEach(points.indices, id: \.self) { index in
                    if let x = points[index][0].number, let y = points[index][1].number {
                        PointMark(x: .value("Сигнал", x), y: .value("Отклик", y))
                            .foregroundStyle(Color.workspaceAccent)
                    }
                }
                if let first = fitted.min(by: { $0.x < $1.x }), let last = fitted.max(by: { $0.x < $1.x }),
                   first.x < last.x {
                    LineMark(x: .value("Сигнал", first.x), y: .value("Подгонка", first.y)).foregroundStyle(.secondary)
                    LineMark(x: .value("Сигнал", last.x), y: .value("Подгонка", last.y)).foregroundStyle(.secondary)
                }
            }
            .chartXScale(domain: x)
            .chartYScale(domain: y)
            .chartXAxis {
                if let ticks {
                    AxisMarks(values: ticks) {
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel(anchor: .top)
                    }
                } else {
                    AxisMarks()
                }
            }
            .chartXAxisLabel(table.headers[0])
            .chartYAxisLabel(table.headers[1])
            .frame(height: 144)
            .accessibilityLabel("Отклик от сигнала, \(table.title ?? "опыт")")
            Text("S/N \(format(statistics[0]))   Наклон \(format(statistics[1]))   Ст. откл. \(format(statistics[2]))")
                .font(.caption).monospacedDigit()
        }
        .padding(10)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    nonisolated static func signalTicks(_ values: some Sequence<Double>) -> [Double]? {
        var levels = Set<Double>()
        for value in values where value.isFinite {
            levels.insert(value)
            if levels.count > 5 { return nil }
        }
        return levels.count > 1 ? levels.sorted() : nil
    }

    private func domain(_ values: some Sequence<Double>) -> ClosedRange<Double> {
        var lower = Double.infinity, upper = -Double.infinity
        for value in values where value.isFinite {
            lower = min(lower, value)
            upper = max(upper, value)
        }
        guard lower <= upper else { return 0...1 }
        let span = upper - lower
        let padding = span == 0 ? max(1, abs(lower) * 0.05) : span * 0.05
        let start = lower - padding, end = upper + padding
        return (start.isFinite ? start : lower)...(end.isFinite ? end : upper)
    }

    private func format(_ cell: Cell) -> String {
        cell.number?.formatted(.number.precision(.fractionLength(0...4))) ?? "—"
    }
}
