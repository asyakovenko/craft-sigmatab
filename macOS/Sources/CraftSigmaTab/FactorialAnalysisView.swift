import AppKit
import Charts
import SigmaCore
import SwiftUI

struct FactorialAnalysisView: View {
    let result: FactorialAnalysis.Result
    let tint: Color
    let store: (([Column]) -> Void)?
    var worksheet: Worksheet? = nil
    @State private var error: String?
    @State private var adjustsWeights = false
    @State private var locationResponse: String?
    @State private var adjustmentColumns: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Button("Сохранить PNG", action: save)
                if let store {
                    Menu("Записать на лист") {
                        ForEach(FactorialAnalysis.Output.allCases.filter {
                            (result.isVariabilityAnalysis || !$0.isVariabilityOnly)
                                && (result.generalFactors == nil || $0 != .effects) && (result.means != nil || $0 != .means)
                                && (!result.usesMaximumLikelihood || ![.deleted, .cook, .differenceFits].contains($0))
                        }, id: \.self) { output in
                            Button(output.title) {
                                store([Column(id: output.rawValue, name: output.title, kind: .numeric, values: result.values(for: output))])
                            }
                        }
                        if result.isVariabilityAnalysis, let worksheet {
                            Divider()
                            Button("Веса по оценённому разбросу") {
                                do {
                                    let values = try result.fittedVarianceWeights(in: worksheet)
                                    store([Column(id: "WGTS", name: "WGTS", kind: .numeric, values: values)])
                                    error = nil
                                } catch { self.error = error.localizedDescription }
                            }
                            Button("Скорректированные веса…") { adjustsWeights = true }
                        }
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
            FactorialAnalysisReport(result: result, tint: tint)
        }
        .sheet(isPresented: $adjustsWeights) {
            if let worksheet, let store {
                adjustedWeightOptions(worksheet: worksheet, store: store)
            }
        }
    }

    private func adjustedWeightOptions(worksheet: Worksheet, store: @escaping ([Column]) -> Void) -> some View {
        let numeric = worksheet.columns.filter { $0.kind == .numeric }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Скорректированные веса для среднего отклика").font(.headline)
            Picker("Средние по повторам", selection: $locationResponse) {
                Text("Из подготовки откликов").tag(String?.none)
                ForEach(numeric) { Text($0.name).tag(Optional($0.id)) }
            }
            DisclosureGroup("Ковариаты") {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(numeric.filter { $0.id != locationResponse }) { column in
                            Toggle(column.name, isOn: Binding(
                                get: { adjustmentColumns.contains(column.id) },
                                set: { selected in
                                    if selected { adjustmentColumns.insert(column.id) }
                                    else { adjustmentColumns.remove(column.id) }
                                }))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 180)
            }
            HStack {
                Spacer()
                Button("Отмена") { adjustsWeights = false }.keyboardShortcut(.cancelAction)
                Button("Записать на лист") {
                    do {
                        let location = numeric.first { $0.id == locationResponse }
                        let covariates = numeric.filter { adjustmentColumns.contains($0.id) && $0.id != locationResponse }
                        let values = try result.adjustedVarianceWeights(in: worksheet, rowMeans: location, covariates: covariates)
                        store([Column(id: "WGTS_ADJ", name: "WGTS_ADJ", kind: .numeric, values: values)])
                        error = nil
                    } catch { self.error = error.localizedDescription }
                    adjustsWeights = false
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = result.isVariabilityAnalysis ? "VFACTORIAL.png"
            : result.generalFactors == nil ? "FFACTORIAL.png" : "GFACTORIAL.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.render(result, tint: tint).write(to: url, options: .atomic)
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    @MainActor static func render(_ result: FactorialAnalysis.Result, tint: Color = .blue) throws -> Data {
        let page = VStack(alignment: .leading, spacing: 18) {
            Text(result.title).font(.title.bold())
            Text(result.fit.model.response).foregroundStyle(.secondary)
            FactorialAnalysisReport(result: result, tint: tint, export: true)
        }
        .padding(22).frame(width: 1100, alignment: .leading)
        .background(.white).environment(\.colorScheme, .light)
        guard let data = SessionGraphFile.raster(page, format: .png, dpi: 144) else {
            throw SigmaError.invalid("Не удалось сформировать отчёт факторного анализа.")
        }
        return data
    }
}

private struct FactorialAnalysisReport: View {
    let result: FactorialAnalysis.Result
    let tint: Color
    var export = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if result.isVariabilityAnalysis {
                Text(result.usesMaximumLikelihood ? "Метод максимального правдоподобия для ln(стандартного отклонения)"
                                                  : "Взвешенный метод наименьших квадратов для ln(стандартного отклонения)")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !result.usesMaximumLikelihood { summary }
            if let factors = result.generalFactors {
                FactorialReportTable(headers: ["Фактор", "Уровни в порядке кодирования"],
                                     rows: factors.map { [$0.name, $0.levels.map(\.text).joined(separator: " · ")] }, export: export)
            }
            if !result.excludedTerms.isEmpty {
                Label("Исключены линейно зависимые члены · " + result.excludedTerms.joined(separator: ", "),
                      systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
            }
            Text("Кодированные коэффициенты").font(.headline)
            coefficientTable
            if !result.usesMaximumLikelihood {
                Text("Дисперсионный анализ").font(.headline)
                anovaTable
            }
            equation
            if let means = result.means {
                FactorialMeansTable(title: FactorialAnalysis.Output.means.title, means: means, export: export)
            }
            FactorialPlots(graphs: result.graphs, effects: result.effects, margin: result.margin, pseudoSE: result.pseudoSE,
                           standardized: result.usesMaximumLikelihood || result.fit.errorDF > 0, residualPoints: residualPoints, residualTitle: result.residual.title,
                           runOrder: result.order,
                           fittedLabel: result.isVariabilityAnalysis ? "Предсказанное ln(SD)" : "Предсказанное значение",
                           tint: tint)
        }
    }

    private var summary: some View {
        let fit = result.fit
        let values = [("S", fit.errorDF > 0 ? show(fit.s) : "—"),
                      ("R²", percent(fit.rSquared)),
                      ("Скорр. R²", fit.errorDF > 0 ? percent(fit.adjustedRSquared) : "—"),
                      ("Прогнозный R²", fit.predictedRSquared.map(percent) ?? "—")]
        return HStack(alignment: .top, spacing: 24) {
            ForEach(values, id: \.0) { name, number in
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.caption).foregroundStyle(.secondary)
                    Text(number).monospacedDigit().font(.headline)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }

    private var coefficientTable: some View {
        let general = result.generalFactors != nil
        let effect = Dictionary(result.effects.map { ($0.term, $0.value) }, uniquingKeysWith: { first, _ in first })
        return FactorialReportTable(headers: ["Член модели"] + (general ? [] : ["Эффект"]) + ["Оценка", "SE", result.usesMaximumLikelihood ? "Z" : "t", "p", "Нижняя", "Верхняя"]
                        + (result.usesMaximumLikelihood ? [] : ["VIF"]),
                     rows: result.fit.coefficients.map { row in
                         let limits = try? result.limits(row)
                         return [row.term] + (general ? [] : [show(effect[row.term])]) + [show(row.estimate),
                                 show(result.usesMaximumLikelihood || result.fit.errorDF > 0 ? row.standardError : nil),
                                 show(row.t), show(row.p), show(limits?.lower), show(limits?.upper)]
                                + (result.usesMaximumLikelihood ? [] : [show(row.vif)])
                     }, export: export)
    }

    private var anovaTable: some View {
        FactorialReportTable(headers: ["Источник", "DF", "Скорр. SS", "Скорр. MS", "F", "p"], rows: result.anova.map {
            [$0.source, String($0.df), show($0.sumSquares), show($0.meanSquare), show($0.f), show($0.p)]
        }, export: export)
    }

    private var equation: some View {
        let terms: [(name: String, estimate: Double)] = result.uncodedEquation?.map { ($0.name, $0.estimate) }
            ?? result.fit.coefficients.enumerated().map { index, row in (index == 0 ? "" : row.term, row.estimate) }
        let pieces = terms.enumerated().map { index, term in
            if index == 0 { return show(term.estimate) }
            let sign = term.estimate < 0 ? " − " : " + "
            return sign + show(abs(term.estimate)) + " · " + term.name
        }
        return VStack(alignment: .leading, spacing: 5) {
            Text(result.uncodedEquation == nil ? "Уравнение в кодах факторов" : "Уравнение в исходной шкале").font(.headline)
            let response = result.fit.model.response
            Text((result.isVariabilityAnalysis ? "ln(\(response))" : response) + " = " + pieces.joined())
                .font(.callout.monospaced()).textSelection(.enabled)
            if result.uncodedEquation != nil {
                ForEach(Array(result.factors.enumerated()), id: \.offset) { _, factor in
                    if case .text = factor.low {
                        Text("\(factor.name) · −1 = \(factor.low.text), +1 = \(factor.high.text)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var residualPoints: [FactorialPlots.Point] {
        result.fit.observations.compactMap { row in
            result.residual(row, as: result.residual).map { FactorialPlots.Point(id: String(row.row), x: row.fitted, y: $0) }
        }
    }

    private func percent(_ number: Double) -> String { number.formatted(.percent.precision(.fractionLength(2))) }
    private func show(_ number: Double?) -> String {
        guard let number else { return "—" }
        let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...6))
        return number.formatted(number != 0 && abs(number) < 0.0001 ? format.notation(.scientific) : format)
    }
}

struct FactorialMeansTable: View {
    let title: String
    let means: [FactorialAnalysis.Mean]
    let export: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            FactorialReportTable(headers: ["Член модели", "Уровни", "Оценка", "SE"], rows: means.map { mean in
                [mean.term, mean.levels.map(\.text).joined(separator: " · "), format(mean.value), format(mean.standardError)]
            }, export: export)
        }
    }

    private func format(_ value: Double?) -> String {
        value?.formatted(.number.precision(.significantDigits(1...7))) ?? "—"
    }
}

struct FactorialReportTable: View {
    let headers: [String]
    let rows: [[String]]
    var export = false

    var body: some View {
        let content = Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
            GridRow {
                ForEach(headers.indices, id: \.self) { i in
                    Text(headers[i]).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            Divider()
            ForEach(rows.indices, id: \.self) { row in
                GridRow {
                    ForEach(headers.indices, id: \.self) { i in Text(rows[row][i]).monospacedDigit() }
                }
            }
        }
        .font(.callout).textSelection(.enabled).padding(9)
        return Group {
            if export { content.frame(maxWidth: .infinity, alignment: .leading) }
            else { ScrollView(.horizontal) { content } }
        }
        .background(.quaternary.opacity(0.33), in: RoundedRectangle(cornerRadius: 8))
    }

}

struct FactorialPlots: View {
    struct Point: Identifiable {
        let id: String
        let x: Double
        let y: Double
        var significant = false
        var includedInModel = true
    }

    let graphs: Set<FactorialAnalysis.Graph>
    let effects: [FactorialAnalysis.Effect]
    let margin: Double?
    let pseudoSE: Double?
    let standardized: Bool
    let residualPoints: [Point]
    let residualTitle: String
    let runOrder: [Double?]?
    let fittedLabel: String
    let tint: Color
    var screeningAlpha: Double? = nil

    var body: some View {
        let grouped = graphs.isSuperset(of: FactorialAnalysis.Graph.residuals)
        let individual = grouped ? graphs.subtracting(FactorialAnalysis.Graph.residuals) : graphs
        ForEach(FactorialAnalysis.Graph.allCases.filter(individual.contains), id: \.self) { graph in
            graphPanel(graph)
        }
        if grouped {
            Grid(alignment: .topLeading, horizontalSpacing: 18, verticalSpacing: 17) {
                GridRow {
                    graphPanel(.normalResidual)
                    graphPanel(.fittedResidual)
                }
                GridRow {
                    graphPanel(.histogram)
                    graphPanel(.orderResidual)
                }
            }
        }
    }

    private func graphPanel(_ graph: FactorialAnalysis.Graph) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(graph.title).font(.headline)
            graphBody(graph)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    @ViewBuilder private func graphBody(_ graph: FactorialAnalysis.Graph) -> some View {
        switch graph {
        case .pareto:
            let ranked = effectValues.sorted { abs($0.x) > abs($1.x) }
            let effects = screeningAlpha == nil ? ranked : Array(ranked.prefix(30))
            if effects.isEmpty { Text("Статистики эффектов отсутствуют.").foregroundStyle(.secondary) }
            else {
                Chart {
                    ForEach(effects) { item in
                        BarMark(x: .value(effectAxis, abs(item.x)), y: .value("Эффект", item.id), height: .fixed(13))
                            .foregroundStyle(screeningAlpha == nil ? (item.significant ? tint : tint.opacity(0.45))
                                             : item.includedInModel ? tint : Color.gray.opacity(0.55))
                            .accessibilityLabel(item.id)
                            .accessibilityValue(show(abs(item.x)))
                    }
                    if let margin = margin {
                        RuleMark(x: .value("Порог", margin))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .foregroundStyle(.secondary)
                            .annotation(position: .top) {
                                if screeningAlpha == nil { Text(show(margin)).font(.caption).monospacedDigit() }
                            }
                    }
                }
                .chartXAxisLabel(effectAxis)
                .chartYAxis {
                    AxisMarks(position: screeningAlpha == nil ? .automatic : .leading, values: effects.map(\.id)) { value in
                        AxisGridLine()
                        AxisValueLabel(centered: false, collisionResolution: .disabled) {
                            if let label = value.as(String.self) { Text(label).monospacedDigit() }
                        }
                    }
                }
                .frame(height: max(220, min(800, CGFloat(effects.count * 25))))
                if ranked.count > effects.count {
                    Text("Показаны \(effects.count) из \(ranked.count) эффектов").font(.caption).foregroundStyle(.secondary)
                }
                if let pseudo = pseudoSE { Text("Псевдостандартная ошибка Лента · \(show(pseudo))").font(.caption) }
            }
        case .normal, .halfNormal:
            let half = graph == .halfNormal
            let points = effectValues.map { Point(id: $0.id, x: half ? abs($0.x) : $0.x, y: 0, significant: $0.significant, includedInModel: $0.includedInModel) }
            probabilityGraph(points, half: half, xLabel: effectAxis, labels: true)
        case .histogram:
            if let bins = try? Statistics.histogram(residualPoints.map { Optional($0.y) }), !bins.isEmpty {
                Chart(bins) { bin in
                    RectangleMark(xStart: .value("Начало", bin.lower), xEnd: .value("Конец", bin.upper),
                                  yStart: .value("Ноль", 0), yEnd: .value("Частота", bin.count)).foregroundStyle(tint)
                }
                .chartXAxisLabel(residualTitle).chartYAxisLabel("Частота").frame(height: 220)
            } else { Text("Остатки отсутствуют.").foregroundStyle(.secondary) }
        case .normalResidual:
            probabilityGraph(residualPoints.map { Point(id: $0.id, x: $0.y, y: 0) }, half: false,
                             xLabel: residualTitle, labels: false)
        case .fittedResidual, .orderResidual:
            let order = graph == .orderResidual
            let points = order ? residualPoints.compactMap { point -> Point? in
                guard let row = Int(point.id) else { return nil }
                if let values = runOrder {
                    guard let x = values[row - 1] else { return nil }
                    return Point(id: point.id, x: x, y: point.y)
                }
                return Point(id: point.id, x: Double(row), y: point.y)
            } : residualPoints.filter { $0.x.isFinite }
            Chart {
                RuleMark(y: .value("Ноль", 0)).foregroundStyle(.secondary.opacity(0.55))
                ForEach(points) { point in
                    PointMark(x: .value("X", point.x), y: .value(residualTitle, point.y)).foregroundStyle(tint)
                }
            }
            .chartXAxisLabel(order ? "Порядок опытов" : fittedLabel)
            .chartYAxisLabel(residualTitle).frame(height: 220)
        }
    }

    private func probabilityGraph(_ data: [Point], half: Bool, xLabel: String, labels: Bool) -> some View {
        let ordered = data.sorted { $0.x < $1.x }
        let points = ordered.enumerated().map { index, point in
            let rank = (Double(index + 1) - 0.3) / (Double(ordered.count) + 0.4)
            return Point(id: point.id, x: point.x, y: Statistics.normalQuantile(half ? (rank + 1) / 2 : rank),
                         significant: point.significant, includedInModel: point.includedInModel)
        }
        let probabilities = screeningAlpha == nil ? [0.05, 0.2, 0.5, 0.8, 0.95]
            : half ? [0.0, 0.10, 0.20, 0.50, 0.80, 0.90, 0.98] : [0.01, 0.05, 0.10, 0.20, 0.50, 0.80, 0.90, 0.95, 0.99]
        let ticks = probabilities.map { Statistics.normalQuantile(half ? ($0 + 1) / 2 : $0) }
        let ends: [Point]
        if labels, let scale = standardized ? 1.0 : pseudoSE, scale > 0, !points.isEmpty {
            let low = min(points.first?.y ?? 0, ticks.first ?? 0), high = max(points.last?.y ?? 0, ticks.last ?? 0)
            ends = [Point(id: "low", x: low * scale, y: low), Point(id: "high", x: high * scale, y: high)]
        } else if !labels, points.count >= 4 {
            ends = [points[points.count / 4], points[points.count * 3 / 4]]
        } else { ends = [] }
        return Chart {
            ForEach(ends) { point in
                LineMark(x: .value(xLabel, point.x), y: .value("Квантиль", point.y))
                    .foregroundStyle(.secondary.opacity(0.7))
            }
            ForEach(points) { point in
                PointMark(x: .value(xLabel, point.x), y: .value("Квантиль", point.y))
                    .foregroundStyle(point.includedInModel ? (point.significant ? tint : tint.opacity(0.6)) : Color.gray)
                    .symbol(point.significant && screeningAlpha != nil ? .square : .circle)
                    .accessibilityLabel(point.id)
                    .accessibilityValue(show(point.x))
                    .annotation(position: .top) { if labels && point.significant { Text(point.id).font(.caption) } }
            }
        }
        .chartYAxis {
            AxisMarks(values: ticks) { value in
                AxisGridLine()
                AxisTick()
                if let z = value.as(Double.self) {
                    let normal = 0.5 * erfc(-z / sqrt(2))
                    AxisValueLabel { Text((half ? 2 * normal - 1 : normal).formatted(.percent.precision(.fractionLength(0)))) }
                }
            }
        }
        .chartXAxisLabel(xLabel).chartYAxisLabel("Накопленная вероятность").frame(height: 225)
    }

    private var effectAxis: String { standardized ? "Стандартизованный эффект" : "Эффект" }

    private var effectValues: [Point] {
        effects.compactMap { item in
            guard let value = standardized ? item.statistic : item.value else { return nil }
            let significant = margin.map { abs(value) > $0 } ?? false
            return Point(id: item.label, x: value, y: 0, significant: significant,
                         includedInModel: item.includedInModel ?? true)
        }
    }

    private func show(_ number: Double) -> String {
        number.formatted(.number.precision(.significantDigits(1...6)))
    }
}
