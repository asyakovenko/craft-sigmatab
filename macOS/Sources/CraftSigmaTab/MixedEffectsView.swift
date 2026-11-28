import Charts
import SigmaCore
import SwiftUI

struct MixedEffectsView: View {
    private enum Section: String, CaseIterable, Identifiable {
        case variances = "Компоненты дисперсии"
        case effects = "Фиксированные эффекты"
        case coefficients = "Коэффициенты"
        case random = "По группам"
        case means = "Средние"
        case compare = "Сравнения"
        case residuals = "Остатки"
        case prediction = "Прогноз"
        var id: Self { self }
    }

    private struct Point: Identifiable {
        let id: Int
        let observed: Double
        let fit: Double
        let residual: Double
    }

    let result: MixedEffectsModel.Result
    let accent: Color
    let source: AnalysisRun
    let sheets: [Worksheet]
    let addResult: (AnalysisRun) -> Void
    let addSheet: (String, [Column]) -> Void
    @State private var section: Section = .variances
    @State private var conditional = true
    @State private var restoredRandomEffects: [MixedEffectsModel.RandomEffectEstimate]?
    @State private var randomEffectError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            ScrollView(.horizontal) {
                HStack(spacing: 23) {
                    badge("S", show(result.s))
                    badge("R²", percent(result.rSquared))
                    badge("Скорр. R²", percent(result.adjustedRSquared))
                    badge("−2 log L", show(result.deviance))
                    badge("AICc", show(result.aicc))
                    badge("BIC", show(result.bic))
                }
                .padding(12)
            }
            .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
            Picker("Раздел смешанной модели", selection: $section) {
                ForEach(Section.allCases.filter { section in
                    if section == .means { return result.fittedMeans?.isEmpty == false }
                    if section == .compare { return !result.comparisonTerms.isEmpty }
                    return true
                }) { section in
                    Text(section.rawValue).tag(section)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Раздел смешанной модели")
            switch section {
            case .variances: varianceTable
            case .effects: effectsTable
            case .coefficients: coefficientTable
            case .random: randomEffectTable
            case .means: fittedMeansTable
            case .compare:
                if let worksheet = sheets.first(where: { $0.id == source.worksheetID }) {
                    MeanComparisonForm(source: source, worksheet: worksheet, addResult: addResult)
                }
            case .residuals: residualPlots
            case .prediction:
                if let model = result.predictionModel {
                    MixedPredictionView(model: model, source: source, sheets: sheets,
                                        addResult: addResult, addSheet: addSheet)
                } else {
                    Text("Пересчитайте смешанную модель, чтобы открыть прогноз.")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func badge(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.headline).monospacedDigit().textSelection(.enabled)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var varianceTable: some View {
        AnalysisResultsTable(header: ["Источник", "Дисперсия", "Доля", "SE", "Z", "p"], rows: result.variances.map {
            [$0.name, show($0.variance), percent($0.share), show($0.standardError), show($0.z), show($0.p)]
        } + [["Всего", show(result.variances.reduce(0) { $0 + $1.variance }), "—", "—", "—", "—"]])
    }

    private var effectsTable: some View {
        AnalysisResultsTable(header: ["Эффект", "DF числителя", "DF знаменателя", "F", "p"], rows: result.fixedTests.map {
            [$0.name, String($0.numeratorDF), show($0.denominatorDF), show($0.f), show($0.p)]
        })
    }

    private var coefficientTable: some View {
        AnalysisResultsTable(header: ["Член модели", "Оценка", "SE", "DF", "t", "p", "ДИ"], rows: result.coefficients.map {
            return [$0.name, show($0.value), show($0.standardError), show($0.df), show($0.t), show($0.p),
                    intervalText(lower: $0.lower, upper: $0.upper)]
        })
    }

    @ViewBuilder
    private var randomEffectTable: some View {
        if let rows = result.randomEffects ?? restoredRandomEffects {
            AnalysisResultsTable(header: ["Случайный член", "Уровень", "BLUP", "SE", "DF", "t", "p", "ДИ"], rows: rows.map {
                [$0.term, $0.level, show($0.estimate), show($0.standardError), show($0.df), show($0.t), show($0.p),
                 intervalText(lower: $0.lower, upper: $0.upper)]
            })
        } else if let randomEffectError {
            Text(randomEffectError).foregroundStyle(.red)
        } else if let model = result.predictionModel {
            ProgressView("Расчёт случайных эффектов")
                .task(id: source.id) {
                    let calculation = Task.detached(priority: .userInitiated) {
                        try model.randomEffectEstimates(cancellation: { try Task.checkCancellation() })
                    }
                    do {
                        let result = try await withTaskCancellationHandler { try await calculation.value } onCancel: { calculation.cancel() }
                        try Task.checkCancellation()
                        restoredRandomEffects = result
                    } catch is CancellationError {
                    } catch {
                        randomEffectError = error.localizedDescription
                    }
                }
        } else {
            Text("Пересчитайте модель, чтобы получить оценки случайных эффектов.").foregroundStyle(.secondary)
        }
    }

    private var residualPlots: some View {
        let points: [Point] = result.observations.compactMap { row in
            let fit = conditional ? row.conditionalFit : row.marginalFit
            let std = conditional ? row.conditionalStandardized : row.marginalStandardized
            return std.map { Point(id: row.row, observed: row.observed, fit: fit, residual: $0) }
        }
        let quantiles = result.residualQuantiles(conditional: conditional)
        let histogram = (try? Statistics.histogram(points.map { Optional($0.residual) })) ?? []
        let unusual = points.filter { abs($0.residual) > 2 }
        return VStack(alignment: .leading, spacing: 12) {
            Picker("Стандартизованные остатки", selection: $conditional) {
                Text("Условные").tag(true)
                Text("Маргинальные").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Стандартизованные остатки")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                chart("Нормальный вероятностный график") {
                    Chart(quantiles) { entry in
                        PointMark(x: .value("Нормальный квантиль", entry.normal), y: .value("Станд. остаток", entry.residual))
                            .foregroundStyle(accent).symbolSize(18)
                    }
                    .chartXAxisLabel("Нормальный квантиль")
                }
                scatter("Остатки и прогнозы", axis: "Прогноз", points: points, x: \.fit)
                chart("Гистограмма остатков") {
                    Chart(histogram) { bin in
                        RectangleMark(xStart: .value("Начало", bin.lower), xEnd: .value("Конец", bin.upper),
                                      yStart: .value("Ноль", 0), yEnd: .value("Частота", bin.count))
                            .foregroundStyle(accent)
                    }
                    .chartXAxisLabel("Станд. остаток")
                }
                scatter("Остатки по порядку", axis: "Строка", points: points) { Double($0.id) }
            }
            if !unusual.isEmpty {
                Text("Необычные наблюдения").font(.headline)
                AnalysisResultsTable(header: ["Строка", "Наблюдение", "Прогноз", "Остаток", "Станд. остаток"], rows: unusual.map {
                    [String($0.id), show($0.observed), show($0.fit), show($0.observed - $0.fit), show($0.residual)]
                })
            }
        }
    }

    private var fittedMeansTable: some View {
        let means = result.fittedMeans ?? []
        let fitted = means.filter { $0.kind != .covariate }
        let covariates = means.filter { $0.kind == .covariate }
        return VStack(alignment: .leading, spacing: 12) {
            if !fitted.isEmpty {
                AnalysisResultsTable(header: ["Член", "Уровень", "Вид", "Среднее", "SE", "DF", "t", "p", "ДИ"], rows: fitted.map {
                    [$0.term, $0.level ?? "—", $0.kind == .conditional ? "Условное" : "Маргинальное", show($0.value),
                     show($0.standardError), show($0.df), show($0.t), show($0.p), intervalText(lower: $0.lower, upper: $0.upper)]
                })
            }
            if !covariates.isEmpty {
                AnalysisResultsTable(header: ["Член", "Ковариата", "Среднее", "Станд. отклонение"], rows: covariates.map {
                    [$0.term, $0.level ?? "—", show($0.value), show($0.standardDeviation)]
                })
            }
        }
    }

    private func chart<Content: View>(_ title: String, @ViewBuilder plot: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            plot().frame(height: 145).accessibilityLabel(title)
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    private func scatter(_ title: String, axis: String, points: [Point], x: @escaping (Point) -> Double) -> some View {
        chart(title) {
            Chart {
                RuleMark(y: .value("Ноль", 0)).foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                ForEach(points) { point in
                    PointMark(x: .value(axis, x(point)), y: .value("Станд. остаток", point.residual))
                        .foregroundStyle(accent).symbolSize(18)
                }
            }
            .chartXScale(domain: .automatic(includesZero: false))
            .chartXAxisLabel(axis)
        }
    }

    private func show(_ value: Double?) -> String {
        guard let value else { return "—" }
        let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...7))
        return value.formatted(value != 0 && abs(value) < 0.0001 ? format.notation(.scientific) : format)
    }

    private func intervalText(lower: Double?, upper: Double?) -> String {
        if let lower, let upper { return "[\(show(lower)), \(show(upper))]" }
        if let lower { return "≥ \(show(lower))" }
        if let upper { return "≤ \(show(upper))" }
        return "—"
    }

    private func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(2)))
    }
}
