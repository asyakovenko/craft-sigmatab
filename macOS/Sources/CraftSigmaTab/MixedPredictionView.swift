import SigmaCore
import SwiftUI

struct MixedPredictionView: View {
    private enum Mode: String, CaseIterable { case values = "Отдельные значения", columns = "Из столбцов" }

    let model: MixedEffectsModel.PredictionModel
    let source: AnalysisRun
    let sheets: [Worksheet]
    let addResult: (AnalysisRun) -> Void
    let addSheet: (String, [Column]) -> Void
    @State private var mode: Mode = .values
    @State private var selected: [String: Cell] = [:]
    @State private var numeric: [String: String] = [:]
    @State private var mappings: [String: String] = [:]
    @State private var scenarioSheetID: Int?
    @State private var confidence = ""
    @State private var report: MixedEffectsModel.PredictionReport?
    @State private var skipped = 0
    @State private var error: String?
    @State private var calculation: Task<Void, Never>?

    private var scenarioSheet: Worksheet? {
        guard let scenarioSheetID else { return sheets.first }
        return sheets.first { $0.id == scenarioSheetID }
    }
    private var title: String { "Прогноз · \(model.response)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 9) {
                Picker("Ввод условий", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Ввод условий")
                if mode == .values {
                    ForEach(model.variables) { variable in valueField(variable) }
                } else {
                    columnFields
                }
                LabeledContent("Уровень доверия, %") {
                    TextField("95", text: $confidence)
                        .frame(width: 90)
                        .accessibilityLabel("Доверие для прогноза")
                }
            }
            .disabled(calculation != nil)
            if let calculation {
                Button("Отменить расчёт", action: calculation.cancel)
            } else {
                Button("Рассчитать прогноз", action: calculate).buttonStyle(.borderedProminent)
            }
            if let error { Text(error).font(.callout).foregroundStyle(.red) }
            if let report {
                if skipped > 0 { Text("Строк с пропущенными входами: \(skipped)").foregroundStyle(.secondary).font(.caption) }
                MixedPredictionTable(report: report)
                HStack {
                    Button("Сохранить прогноз") { save(report) }
                    Button("Сохранить как лист") { addSheet(title, report.worksheetColumns()) }
                }
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
        .onAppear {
            if confidence.isEmpty { confidence = (100 * model.confidence).formatted(.number.grouping(.never)) }
            if scenarioSheetID == nil { scenarioSheetID = source.worksheetID ?? sheets.first?.id }
        }
        .onChange(of: mode) { _, _ in clear() }
        .onChange(of: confidence) { _, _ in clear() }
        .onChange(of: scenarioSheetID) { _, _ in mappings.removeAll(); clear() }
        .onChange(of: scenarioSheet?.dataRevision) { _, _ in
            if mode == .columns {
                calculation?.cancel()
                clear()
            }
            if scenarioSheet == nil {
                mappings.removeAll()
                scenarioSheetID = sheets.first?.id
            }
        }
        .onDisappear { calculation?.cancel() }
    }

    @ViewBuilder
    private func valueField(_ variable: MixedEffectsModel.PredictionVariable) -> some View {
        if variable.kind == .covariate {
            LabeledContent(variable.name) {
                TextField("Среднее из модели", text: Binding(get: { numeric[variable.id] ?? "" }, set: {
                    numeric[variable.id] = $0
                    clear()
                }))
                .accessibilityLabel("Прогноз · \(variable.name)")
            }
        } else {
            Picker(variable.name, selection: Binding<Cell?>(get: {
                guard let value = selected[variable.id] else { return variable.levels.first }
                return value == .missing ? nil : value
            }, set: { selected[variable.id] = $0 ?? .missing; clear() })) {
                if variable.kind == .random { Text("Новая группа").tag(Cell?.none) }
                ForEach(variable.levels, id: \.self) { value in Text(value.text).tag(Optional(value)) }
            }
            .accessibilityLabel("Прогноз · \(variable.name)")
        }
    }

    @ViewBuilder
    private var columnFields: some View {
        if sheets.count > 1 {
            Picker("Лист условий", selection: $scenarioSheetID) {
                ForEach(sheets) { sheet in Text(sheet.name).tag(Optional(sheet.id)) }
            }
            .accessibilityLabel("Лист условий")
        }
        if let scenarioSheet {
            ForEach(model.variables) { variable in
                let suitable = scenarioSheet.columns.filter { column in
                    if variable.kind == .covariate { return column.kind == .numeric }
                    let isText = variable.levels.first?.number == nil
                    return (column.kind == .text) == isText
                }
                Picker(variable.name, selection: Binding(get: { mappings[variable.id] }, set: { mappings[variable.id] = $0; clear() })) {
                    Text(defaultMapping(variable)).tag(String?.none)
                    ForEach(suitable) { column in Text("\(column.id)  \(column.name)").tag(Optional(column.id)) }
                }
                .accessibilityLabel("Столбец · \(variable.name)")
            }
        } else {
            Text("Для ввода из столбцов нужен лист условий.").foregroundStyle(.secondary)
        }
    }

    private func defaultMapping(_ variable: MixedEffectsModel.PredictionVariable) -> String {
        switch variable.kind {
        case .factor: "Выберите столбец"
        case .covariate: "Среднее из модели"
        case .random: "Новая группа"
        }
    }

    private func clear() {
        report = nil
        error = nil
        skipped = 0
    }

    private func enteredValues() throws -> [MixedEffectsModel.PredictionScenario] {
        var values: [String: Cell] = [:]
        for variable in model.variables {
            if variable.kind == .covariate {
                let text = (numeric[variable.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty { continue }
                guard let value = Double(text.replacingOccurrences(of: ",", with: ".")), value.isFinite else {
                    throw SigmaError.invalid("Введите числовое значение «\(variable.name)».")
                }
                values[variable.id] = .number(value)
            } else {
                values[variable.id] = selected[variable.id] ?? variable.levels.first
            }
        }
        return [.init(values: values)]
    }

    private func columnValues() throws -> ([MixedEffectsModel.PredictionScenario], Int) {
        guard let sheet = scenarioSheet else { throw SigmaError.invalid("Выберите лист условий.") }
        let columns = try model.variables.compactMap { variable -> (MixedEffectsModel.PredictionVariable, Column)? in
            guard let id = mappings[variable.id], let column = sheet.columns.first(where: { $0.id == id }) else {
                if variable.kind == .factor { throw SigmaError.invalid("Выберите столбец для фактора «\(variable.name)».") }
                return nil
            }
            return (variable, column)
        }
        var skipped = 0
        var cases: [MixedEffectsModel.PredictionScenario] = []
        for row in 0..<sheet.rowCount {
            if columns.contains(where: { $0.0.kind != .random && $0.1.values[row] == .missing }) {
                skipped += 1
                continue
            }
            let values = Dictionary(uniqueKeysWithValues: columns.map { ($0.0.id, $0.1.values[row]) })
            cases.append(.init(values: values, sourceRow: row + 1))
        }
        guard !cases.isEmpty else { throw SigmaError.invalid("В выбранных столбцах нет заполненных сценариев.") }
        return (cases, skipped)
    }

    private func calculate() {
        clear()
        do {
            let entered = confidence.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
            guard let level = Double(entered), level > 0, level < 100 else {
                throw SigmaError.invalid("Введите уровень доверия от 0 до 100%.")
            }
            let (cases, omissions) = try mode == .values ? (enteredValues(), 0) : columnValues()
            let fittedModel = model
            let worker = Task.detached(priority: .userInitiated) {
                try fittedModel.predict(cases, confidence: level / 100, cancellation: { try Task.checkCancellation() })
            }
            calculation = Task {
                defer { calculation = nil }
                do {
                    let outcome = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                    try Task.checkCancellation()
                    skipped = omissions
                    report = outcome
                } catch is CancellationError {
                } catch { self.error = error.localizedDescription }
            }
        } catch { self.error = error.localizedDescription }
    }

    private func save(_ report: MixedEffectsModel.PredictionReport) {
        if source.randomBatchStabilityModel != nil, let sheet = sheets.first(where: { $0.id == source.worksheetID }) {
            addResult(report.report(in: sheet, model: model, modelTable: false, commands: []))
            return
        }
        let inputs = mode == .columns ? ["Условия из листа \(scenarioSheet?.name ?? source.worksheet)"]
            : report.rows.first?.settings ?? []
        var parameters = ["Доверие \(report.confidence.formatted(.percent))"]
        if skipped > 0 { parameters.append("Пропущено строк \(skipped)") }
        addResult(AnalysisRun(title: title, worksheet: source.worksheet, worksheetID: source.worksheetID,
                              worksheetRevision: source.worksheetRevision, inputs: inputs, parameters: parameters,
                              metrics: [], mixedPrediction: report))
    }
}

struct MixedPredictionTable: View {
    let report: MixedEffectsModel.PredictionReport
    @State private var page = 0
    private let pageSize = 12
    private var showsRowNumber: Bool { report.rows.count > 1 || report.rows.first?.sourceRow != nil }

    var body: some View {
        let start = page * pageSize
        let rows = Array(report.rows.dropFirst(start).prefix(pageSize))
        let marks = Set(rows.flatMap { [$0.conditional?.unusualness, $0.marginal.unusualness].compactMap { $0 } })
        VStack(alignment: .leading, spacing: 8) {
            if report.rows.count == 1, let row = rows.first {
                Text(row.settings.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
                if !row.newGroups.isEmpty {
                    Text("Новые группы: \(row.newGroups.joined(separator: ", ")).")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !row.extrapolated.isEmpty {
                    Text("За пределами наблюдавшихся значений: \(row.extrapolated.joined(separator: ", ")).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            AnalysisResultsTable(header: (showsRowNumber ? ["Строка"] : []) +
                                 ["Вид", "Прогноз", "SE", "DF ДИ", "Доверительный интервал", "DF ПИ", "Предиктивный интервал"],
                                 rows: rows.enumerated().flatMap { offset, row in
                                     let ID = row.sourceRow ?? start + offset + 1
                                     let conditional = report.showConditional == false ? nil : row.conditional.map {
                                         line(ID, label: "Условный", estimate: $0)
                                     }
                                     let marginal = report.showMarginal == false ? nil : line(ID, label: "Маргинальный", estimate: row.marginal)
                                     return [conditional, marginal].compactMap { $0 }
                                 })
            if marks.contains(.unusual) {
                Text("X — необычная точка относительно условий выборки.").font(.caption).foregroundStyle(.secondary)
            }
            if marks.contains(.extremelyUnusual) {
                Text("XX — крайне необычная точка относительно условий выборки.").font(.caption).foregroundStyle(.secondary)
            }
            if report.rows.count > pageSize {
                HStack {
                    Button { page -= 1 } label: { Image(systemName: "chevron.left") }
                        .disabled(page == 0).accessibilityLabel("Предыдущие прогнозы")
                    Text("\(start + 1)–\(min(start + pageSize, report.rows.count)) из \(report.rows.count)").monospacedDigit()
                    Button { page += 1 } label: { Image(systemName: "chevron.right") }
                        .disabled(start + pageSize >= report.rows.count).accessibilityLabel("Следующие прогнозы")
                }
            }
        }
        .onChange(of: report.rows.count) { _, _ in page = 0 }
    }

    private func line(_ id: Int, label: String, estimate: MixedEffectsModel.PredictionEstimate) -> [String] {
        let kind = estimate.unusualness.map { "\(label) \($0.rawValue)" } ?? label
        return (showsRowNumber ? [String(id)] : []) +
            [kind, number(estimate.value), number(estimate.standardError), number(estimate.confidenceDF),
             interval(estimate.confidenceInterval), number(estimate.predictionDF), interval(estimate.predictionInterval)]
    }

    private func number(_ value: Double?) -> String {
        value?.formatted(.number.precision(.significantDigits(1...(showsRowNumber ? 7 : 9)))) ?? "—"
    }

    private func interval(_ value: MixedEffectsModel.PredictionInterval?) -> String {
        guard let value else { return "—" }
        if report.interval == .lower { return "≥ \(number(value.lower))" }
        if report.interval == .upper { return "≤ \(number(value.upper))" }
        return "\(number(value.lower)) – \(number(value.upper))"
    }
}
