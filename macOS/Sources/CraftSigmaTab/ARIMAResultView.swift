import SigmaCore
import SwiftUI

extension ARIMA.Result: SmoothingResultDisplay {
    var title: String { options.orders.name }
    var timeAxis: TimeSeriesAxis.Settings { options.timeAxis ?? .init() }
    var intervalConfidence: Double { options.confidence ?? 0.95 }
    var showPlot: Bool { options.showPlot }
    var showValues: Bool { false }
    var plotSmoothed: Bool { false }
    var smoothed: [Double?] { fits }
    var smoothedTitle: String { "Расчётные значения" }
    var smoothedColumnTitle: String { smoothedTitle }
    var chartLabel: String { "Прогноз \(title)" }
    var exportName: String { "ARIMA.png" }

    func output(_ choice: MovingAverage.Output, rows: Int?) -> Column {
        let series: ARIMA.Output
        switch choice {
        case .smoothed, .fits: series = .fits
        case .residuals: series = .residuals
        case .forecast: series = .forecast
        case .lower: series = .lower
        case .upper: series = .upper
        }
        return output(series, rows: rows)
    }
}

struct ARIMAResultView: View {
    let result: ARIMA.Result
    let store: (([Column]) -> Void)?
    var automatic: AutomaticARIMA.Result?
    @State private var forecastPage = 0
    private let pageSize = 25

    private func includes(_ table: AutomaticARIMA.Table) -> Bool {
        automatic?.options.tables.contains(table) ?? true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if includes(.parameters) && (!result.coefficients.isEmpty || result.mean != nil) {
                Text("Коэффициенты").font(.headline)
                AnalysisResultsTable(header: ["Параметр", "Оценка", "Стандартная ошибка", "t", "p"],
                                     rows: (result.coefficients + [result.mean].compactMap { $0 }).map {
                    [$0.name, number($0.value), number($0.standardError), number($0.t), number($0.p)]
                })
            }
            if includes(.chiSquare) && !result.ljungBox.isEmpty {
                Text("Тест Льюнга — Бокса").font(.headline)
                AnalysisResultsTable(header: ["Лаг", "χ²", "Степени свободы", "p"], rows: result.ljungBox.map {
                    [String($0.lag), number($0.statistic), String($0.df), number($0.p)]
                })
            }
            if let automatic {
                let outcome = AutomaticARIMA.Outcome(selection: automatic, model: result)
                let outputs = AutomaticARIMA.Output.allCases.filter {
                    (!$0.needsForecast || !result.forecasts.isEmpty) && (!$0.needsTransformation || automatic.boxCox != nil)
                        && ($0 != .coefficients || !result.coefficients.isEmpty)
                }
                SmoothingResultView(result: result, store: store,
                                    componentOutputs: outputs.map { output in (output.label, { outcome.output(output) }) },
                                    availableOutputs: [], showForecastTable: false)
                if includes(.forecasts) && !result.forecasts.isEmpty { forecastTable }
            } else {
                SmoothingResultView(result: result, store: store,
                                    componentOutputs: [("Коэффициенты", { result.output(.coefficients) })],
                                    availableOutputs: [.fits, .residuals, .forecast, .lower, .upper])
            }
            if let acf = result.acf {
                Text("Автокорреляция остатков").font(.headline)
                SeriesCorrelationsView(result: acf, store: nil)
            }
            if let pacf = result.pacf {
                Text("Частичная автокорреляция остатков").font(.headline)
                SeriesCorrelationsView(result: pacf, store: nil)
            }
            if includes(.iterations) && !result.iterations.isEmpty {
                DisclosureGroup("Итерации подгонки") {
                    AnalysisResultsTable(header: ["Итерация", "SSE"] + result.coefficients.map(\.name),
                                         rows: result.iterations.enumerated().map { index, row in
                        [String(index), number(row.sse)] + row.parameters.map { number($0) }
                    })
                }
            }
            if includes(.correlations), let correlations = result.correlations {
                DisclosureGroup("Корреляции оценок") {
                    let labels = result.coefficients.map(\.name)
                    AnalysisResultsTable(header: ["Параметр"] + labels,
                                         rows: zip(labels, correlations).map { name, values in [name] + values.map { number($0) } })
                }
            }
            if !result.backcastResiduals.isEmpty && (includes(.backcast) || includes(.backcastResiduals)) {
                DisclosureGroup("Обратные прогнозы и остатки ряда после разностей") {
                    let headers = ["Период"] + (includes(.backcast) ? ["Прогноз"] : []) + (includes(.backcastResiduals) ? ["Остаток"] : [])
                    AnalysisResultsTable(header: headers,
                                         rows: result.backcastValues.indices.map { index in
                        [String(index - result.backcastResiduals.count + 1)] + (includes(.backcast) ? [number(result.backcastValues[index])] : [])
                            + (includes(.backcastResiduals) ? [number(result.backcastResiduals[index])] : [])
                    })
                }
            }
        }
    }

    private var forecastTable: some View {
        let start = forecastPage * pageSize
        return VStack(alignment: .leading, spacing: 8) {
            Text("Прогноз").font(.headline)
            SeriesResultPages(count: result.forecasts.count, page: $forecastPage, pageSize: pageSize)
            AnalysisResultsTable(header: ["Период", "Прогноз", "Стандартная ошибка", "Нижняя \(result.intervalPercent)",
                                          "Верхняя \(result.intervalPercent)", "Наблюдение"],
                                 rows: result.forecasts.dropFirst(start).prefix(pageSize).enumerated().map { offset, point in
                let actual = point.period <= result.actual.count ? result.actual[point.period - 1] : nil
                return [String(point.period), number(point.value), number(result.forecastStandardErrors?[start + offset]),
                        number(point.lower), number(point.upper), number(actual)]
            })
        }
    }

    private func number(_ value: Double?) -> String {
        value?.formatted(.number.grouping(.never).precision(.significantDigits(1...7))) ?? "—"
    }
}
