import Charts
import SigmaCore
import SwiftUI

struct RegressionResultView: View {
    private enum Section: String, CaseIterable, Identifiable {
        case coefficients = "Коэффициенты"
        case anova = "ANOVA"
        case means = "Средние"
        case selection = "Отбор"
        case effects = "Эффекты"
        case residuals = "Остатки"
        case prediction = "Прогноз"
        var id: Self { self }
    }

    let result: LinearRegressionResult
    let source: AnalysisRun
    let addResult: (AnalysisRun) -> Void
    @State private var section: Section = .coefficients
    let tint: Color
    private var hasNesting: Bool { result.model.predictors.contains { $0.nested != nil } }

    @Environment(\.workspacePrintLayout) private var printLayout

    var body: some View {
        if printLayout {
            // ImageRenderer cannot render the segmented control or scrollable tables.
            VStack(alignment: .leading, spacing: 9) {
                modelSummary
                Text(Section.coefficients.rawValue).font(.headline)
                coefficientTable
                Text(Section.anova.rawValue).font(.headline)
                anovaTable
            }
        } else {
            interactiveReport
        }
    }

    private var interactiveReport: some View {
        VStack(alignment: .leading, spacing: 13) {
            modelSummary
            Picker("Раздел регрессии", selection: $section) {
                ForEach(Section.allCases.filter {
                    ($0 != .means || result.marginalMeans != nil)
                        && ($0 != .selection || result.selection != nil)
                        && ($0 != .effects || result.screeningEffects != nil)
                        && ($0 != .prediction || (!hasNesting && (source.responseSurface != true || result.model.acceptsSurfaceInputs)))
                }) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Раздел регрессии")
            switch section {
            case .coefficients:
                coefficientTable
            case .anova:
                anovaTable
            case .means:
                meansTable
            case .selection:
                if let selection = result.selection { selectionTable(selection) }
            case .effects:
                if let effects = result.screeningEffects { ScreeningEffectsView(result: effects, tint: tint) }
            case .residuals:
                residualPlots
            case .prediction:
                RegressionPredictionView(model: result.model, source: source, addResult: addResult)
            }
        }
    }

    private var modelSummary: some View {
        Grid(alignment: .leading, horizontalSpacing: 25, verticalSpacing: 6) {
            GridRow {
                summaryValue("S", show(result.s))
                summaryValue(result.model.hasConstant ? "R²" : "R² от нуля", percent(result.rSquared))
                summaryValue("Скорр. R²", percent(result.adjustedRSquared))
                summaryValue("Прогнозный R²", result.predictedRSquared.map(percent) ?? "—")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    private func summaryValue(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.headline).monospacedDigit().textSelection(.enabled)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(2)))
    }

    private var coefficientTable: some View {
        let rows = result.coefficients.map { row in
            [row.term, show(row.estimate), show(row.standardError), show(row.t), reportedPValue(row.p, format: show),
             bounds(row.lower, row.upper), show(row.vif)]
        }
        return VStack(alignment: .leading, spacing: 9) {
            table(headers: ["Член модели", "Оценка", "SE", "t", "p", "ДИ", "VIF"], rows: rows)
            ForEach(result.model.predictors.filter(\.isCategorical)) { item in
                if item.nested != nil {
                    Text("\(item.name) · кодирование применяется отдельно внутри каждой группы вложения")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let reference = item.referenceLevel {
                    Text("\(item.name) · опорный уровень \(reference.text)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let level = item.levels.last {
                    Text("\(item.name) · уровень \(level.text) кодируется как −1 во всех столбцах фактора")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var meansTable: some View {
        VStack(alignment: .leading, spacing: 9) {
            table(headers: ["Фактор", "Уровень", "Скорр. среднее", "SE", "ДИ"], rows: (result.marginalMeans ?? []).map { row in
                let mean = row.prediction
                let level = row.context.map { "\(row.level.text) [\($0)]" } ?? row.level.text
                return [row.factor, level, show(mean.value), show(mean.standardError),
                        bounds(mean.meanLower, mean.meanUpper)]
            })
            Text("Ковариаты взяты на среднем по использованным строкам. Уровни остальных факторов имеют равный вес.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func selectionTable(_ selection: LinearRegression.SelectionReport) -> some View {
        let validation = selection.validation
        let headers = ["Шаг", "Изменение", "p", "S", "R²", "Скорр. R²", "AICc", "BIC", "Cp"]
            + (validation == nil ? [] : ["R² проверки", "S проверки", "MAD проверки"]) + ["Модель"]
        let rows = selection.steps.enumerated().map { index, step in
            let values = [String(index), step.change, reportedPValue(step.p, format: show), show(step.s), percent(step.rSquared),
                          percent(step.adjustedRSquared), show(step.aicc), show(step.bic), show(step.mallowsCP)]
            let scores = validation == nil ? [] : [step.validationRSquared.map(percent) ?? "—", show(step.validationS), show(step.validationMAD)]
            return values + scores + [index == selection.selectedStep ? "Итоговая" : ""]
        }
        let details = selection.steps.enumerated().flatMap { index, step in
            (step.coefficients ?? []).map { [String(index), $0.term, show($0.estimate), reportedPValue($0.p, format: show)] }
        }
        return VStack(alignment: .leading, spacing: 12) {
            if validation?.showPlot == true { validationPlot(selection) }
            table(headers: headers, rows: rows)
            if !details.isEmpty {
                table(headers: ["Шаг", "Член модели", "Оценка", "p"], rows: details)
            }
        }
    }

    private func validationPlot(_ selection: LinearRegression.SelectionReport) -> some View {
        let holdout = selection.validation?.holdout == true
        let training = holdout ? "Обучающая выборка" : "Все строки"
        let verification = holdout ? "Тестовая выборка" : "Перекрёстная проверка"
        return chartCard("R² на каждом шаге отбора") {
            Chart {
                ForEach(Array(selection.steps.enumerated()), id: \.offset) { index, step in
                    LineMark(x: .value("Шаг", index), y: .value("R²", step.rSquared))
                        .foregroundStyle(by: .value("Выборка", training))
                        .symbol(by: .value("Выборка", training))
                    if let value = step.validationRSquared {
                        LineMark(x: .value("Шаг", index), y: .value("R²", value))
                            .foregroundStyle(by: .value("Выборка", verification))
                            .symbol(by: .value("Выборка", verification))
                    }
                }
                RuleMark(x: .value("Итоговый шаг", selection.selectedStep))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(.secondary)
            }
            .chartXAxisLabel("Шаг отбора")
            .chartYAxis {
                AxisMarks { axis in
                    AxisGridLine()
                    AxisValueLabel {
                        if let value = axis.as(Double.self) { Text(value.formatted(.percent.precision(.fractionLength(0)))) }
                    }
                }
            }
        }
    }

    private var anovaTable: some View {
        table(headers: ["Источник", "DF", "Сумма квадратов", "Средний квадрат", "F", "p"],
              rows: result.anova.map { row in
                  [row.source, String(row.df), show(row.sumSquares), show(row.meanSquare), show(row.f), reportedPValue(row.p, format: show)]
              })
    }

    var residualHistogram: some View {
        chartCard("Гистограмма остатков") {
            Chart(result.residualHistogram) { bin in
                RectangleMark(xStart: .value("Начало", bin.lower), xEnd: .value("Конец", bin.upper),
                              yStart: .value("Начало частоты", 0), yEnd: .value("Частота", bin.count))
                    .foregroundStyle(tint)
            }
            .chartXAxisLabel("Остаток")
            .chartYAxisLabel("Частота")
        }
    }

    private var residualPlots: some View {
        let flags = result.observations.filter {
            abs($0.standardizedResidual ?? 0) > 2 || $0.leverage > result.leverageThreshold
        }
        return VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 235), spacing: 12)], spacing: 12) {
                scatter("Остатки и прогнозы", axis: "Прогноз") { $0.fitted }
                scatter("Остатки по порядку", axis: "Строка", connected: true) { Double($0.row) }
                if let plot = NormalProbabilityPlot.residuals(result.observations.map(\.residual)) {
                    NormalProbabilityPlotView(plot: plot, count: result.observations.count,
                                              title: "Нормальный вероятностный график", accent: tint,
                                              confidence: nil, variableLabel: "Остаток", minimumHeight: 150)
                }
                residualHistogram
            }
            if !flags.isEmpty {
                Text("Необычные наблюдения").font(.headline)
                table(headers: ["Строка", "Прогноз", "Остаток", "Станд. остаток", "Рычаг", "D Кука"], rows: flags.map {
                    [String($0.row), show($0.fitted), show($0.residual), show($0.standardizedResidual),
                     show($0.leverage), show($0.cooksDistance)]
                })
            }
        }
    }

    private func scatter(_ title: String, axis: String, connected: Bool = false,
                         x: @escaping (RegressionObservation) -> Double) -> some View {
        chartCard(title) {
            Chart {
                RuleMark(y: .value("Ноль", 0)).foregroundStyle(Color.secondary.opacity(0.65))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                ForEach(result.observations) { point in
                    PointMark(x: .value(axis, x(point)), y: .value("Остаток", point.residual))
                        .foregroundStyle(tint)
                        .symbolSize(15)
                    if connected {
                        LineMark(x: .value(axis, x(point)), y: .value("Остаток", point.residual))
                            .foregroundStyle(tint.opacity(0.8))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                    }
                }
            }
            .chartXScale(domain: .automatic(includesZero: false))
            .chartXAxisLabel(axis)
        }
    }

    private func chartCard<Plot: View>(_ title: String, @ViewBuilder plot: () -> Plot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            plot().frame(height: 145).accessibilityLabel(title)
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func table(headers: [String], rows: [[String]]) -> some View {
        if printLayout {
            AnalysisResultsTable(header: headers, rows: rows)
        } else {
            scrollingTable(headers: headers, rows: rows)
        }
    }

    private func scrollingTable(headers: [String], rows: [[String]]) -> some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    ForEach(headers.indices, id: \.self) { index in
                        Text(headers[index]).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(rows.indices, id: \.self) { row in
                    GridRow {
                        ForEach(rows[row].indices, id: \.self) { column in
                            Text(rows[row][column]).font(.callout).monospacedDigit().textSelection(.enabled)
                        }
                    }
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(12)
        }
        .scrollIndicators(.visible)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    private func bounds(_ lower: Double, _ upper: Double) -> String {
        switch result.model.intervalKind {
        case .lower: "≥ \(show(lower))"
        case .upper: "≤ \(show(upper))"
        case .twoSided: "[\(show(lower)), \(show(upper))]"
        }
    }

    private func show(_ value: Double?) -> String {
        guard let value else { return "—" }
        if value != 0 && abs(value) < 0.001 { return value.formatted(.number.notation(.scientific).precision(.significantDigits(1...6))) }
        return value.formatted(.number.precision(.significantDigits(1...6)))
    }
}

struct RegressionPredictionView: View {
    let model: LinearRegressionModel
    let source: AnalysisRun
    let addResult: (AnalysisRun) -> Void
    @State private var numeric: [String: String] = [:]
    @State private var categories: [String: Cell] = [:]
    @State private var answer: RegressionPrediction?
    @State private var used: [Cell] = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach(model.predictors) { predictor in
                if predictor.isCategorical, let first = predictor.levels.first {
                    Picker(predictor.name, selection: Binding(get: { categories[predictor.id] ?? first }, set: {
                        categories[predictor.id] = $0
                        answer = nil
                    })) {
                        ForEach(predictor.levels, id: \.self) { value in Text(value.text).tag(value) }
                    }
                    .accessibilityLabel(predictor.name)
                } else {
                    LabeledContent(predictor.name) {
                        TextField("Значение", text: Binding(get: { input(for: predictor.id) }, set: {
                            numeric[predictor.id] = $0
                            answer = nil
                        }))
                        .accessibilityLabel("Прогноз · \(predictor.name)")
                    }
                }
            }
            Button("Рассчитать прогноз", action: predict).buttonStyle(.borderedProminent)
            if model.weightColumn != nil {
                Text("Предиктивный интервал рассчитан для нового наблюдения с весом 1.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let error { Text(error).font(.callout).foregroundStyle(.red) }
            if let answer {
                let values = metrics(answer)
                Grid(alignment: .leading, horizontalSpacing: 15, verticalSpacing: 6) {
                    ForEach(Array(values.enumerated()), id: \.offset) { _, metric in
                        GridRow {
                            Text(metric.name)
                            Text(metric.value.formatted(.number.precision(.significantDigits(1...10))))
                                .monospacedDigit().textSelection(.enabled)
                        }
                    }
                }
                Button("Сохранить прогноз") {
                    let settings = zip(model.predictors, used).map { "\($0.name) = \($1.text)" }
                    var parameters = ["Доверие \(model.confidence.formatted(.percent))"]
                    if model.weightColumn != nil { parameters.append("Вес прогноза 1") }
                    addResult(AnalysisRun(title: "Прогноз · \(model.response)", worksheet: source.worksheet,
                                          worksheetID: source.worksheetID, worksheetRevision: source.worksheetRevision,
                                          inputs: settings, parameters: parameters, metrics: values))
                }
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    private func input(for id: String) -> String {
        numeric[id] ?? source.factorialCovariateMeans[id].map { String($0) } ?? ""
    }

    private func predict() {
        do {
            let values: [Cell] = try model.predictors.map { predictor in
                if let first = predictor.levels.first { return categories[predictor.id] ?? first }
                let entered = (input(for: predictor.id)).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
                guard let number = Double(entered), number.isFinite else {
                    throw SigmaError.invalid("Введите число для предиктора «\(predictor.name)».")
                }
                return .number(number)
            }
            answer = try model.predict(values)
            used = values
            error = nil
        } catch {
            answer = nil
            self.error = error.localizedDescription
        }
    }

    private func metrics(_ answer: RegressionPrediction) -> [AnalysisMetric] {
        let error = model.responsePower == nil ? "SE прогноза среднего" : "SE на шкале модели"
        var metrics = [AnalysisMetric("Прогноз", answer.value), AnalysisMetric(error, answer.standardError)]
        if model.intervalKind.includesLower { metrics.append(.init("ДИ среднего · нижняя граница", answer.meanLower)) }
        if model.intervalKind.includesUpper { metrics.append(.init("ДИ среднего · верхняя граница", answer.meanUpper)) }
        if model.intervalKind.includesLower { metrics.append(.init("ПИ отдельного значения · нижняя граница", answer.predictionLower)) }
        if model.intervalKind.includesUpper { metrics.append(.init("ПИ отдельного значения · верхняя граница", answer.predictionUpper)) }
        return metrics
    }
}
