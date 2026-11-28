import SigmaCore
import SwiftUI

struct AutomaticARIMAResultView: View {
    let result: AutomaticARIMA.Result
    let model: ARIMA.Result
    let store: (([Column]) -> Void)?
    let choose: ((AutomaticARIMA.Outcome) -> Void)?
    @State private var rank = 2
    @State private var page = 0
    @State private var forecastPage = 0
    @State private var request: Int?
    @State private var issue: String?
    private let pageSize = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let id = result.objectID { Text("ID подбора \(id)").font(.callout).foregroundStyle(.secondary) }
            if result.options.tables.contains(.method) {
                HStack(spacing: 18) {
                    Text("Критерий \(result.options.criterion.label)")
                    Text("Наблюдения \(result.observations)")
                    if let season = result.options.season { Text("Сезон \(season.period)") }
                    if let box = result.boxCox {
                        Text("λ = \(number(box.lambda))")
                        if let optimal = box.optimal { Text("Оценка λ \(number(optimal))") }
                    }
                }.font(.callout).foregroundStyle(.secondary)
            }
            if !result.failed.isEmpty {
                DisclosureGroup("Модели без оценки (\(result.failed.count))") {
                    Text(result.failed.map(\.name).joined(separator: ", ")).font(.callout)
                }
            }
            if result.options.tables.contains(.selection) {
                Text("Сравнение моделей").font(.headline)
                SeriesResultPages(count: result.candidates.count, page: $page, pageSize: pageSize)
                let start = page * pageSize
                let rows = result.candidates.dropFirst(start).prefix(pageSize).enumerated().map { offset, row in
                    let index = start + offset + 1
                    let name = row.orders.name + (row.converged == false ? " · без сходимости" : "")
                    return [index == result.selectedRank ? "\(index) ✓" : String(index), name,
                            row.constant ? "Да" : "Нет", number(row.logLikelihood), number(row.aicc), number(row.aic), number(row.bic)]
                }
                AnalysisResultsTable(header: ["Место", "Модель", "Константа", "LogLikelihood", "AICc", "AIC", "BIC"], rows: rows)
                if let limited = result.iterationLimitedCandidates {
                    DisclosureGroup("Предварительные оценки (\(limited.count))") {
                        Text("Для этих моделей подгонка остановилась до выполнения критерия сходимости.")
                            .font(.callout).foregroundStyle(.secondary)
                        AnalysisResultsTable(header: ["Модель", "LogLikelihood", "AICc", "AIC", "BIC"],
                                             rows: limited.map { [$0.orders.name, number($0.logLikelihood), number($0.aicc),
                                                                  number($0.aic), number($0.bic)] })
                    }
                }
            }
            if choose != nil, result.options.storeModel, result.selectedRank == 1, result.candidates.count >= 2 {
                HStack {
                    Picker("Альтернативная модель", selection: $rank) {
                        ForEach(2...min(30, result.candidates.count), id: \.self) { index in
                            Text("\(index). \(result.candidates[index - 1].orders.name)").tag(index)
                        }
                    }
                    Button("Открыть результат") { issue = nil; request = rank }.disabled(request != nil)
                    if request != nil { ProgressView().controlSize(.small) }
                }
            }
            if let issue { Text(issue).font(.callout).foregroundStyle(.red) }
            if let box = result.boxCox {
                if model.options.showPlot {
                    Text("Исходный ряд").font(.headline)
                    SmoothingForecastPlot(result: OriginalARIMAPlot(model: model, box: box)).frame(height: 310)
                }
                if result.options.tables.contains(.forecasts) && !box.forecasts.isEmpty {
                    let first = forecastPage * pageSize
                    Text("Прогноз в исходных единицах").font(.headline)
                    SeriesResultPages(count: box.forecasts.count, page: $forecastPage, pageSize: pageSize)
                    AnalysisResultsTable(header: ["Период", "Прогноз", "Нижняя \(model.intervalPercent)", "Верхняя \(model.intervalPercent)", "Наблюдение"],
                                         rows: box.forecasts.dropFirst(first).prefix(pageSize).map {
                        let actual = $0.period <= box.actual.count ? box.actual[$0.period - 1] : nil
                        return [String($0.period), number($0.value), number($0.lower), number($0.upper), number(actual)]
                    })
                }
                Text("Ряд после преобразования").font(.headline)
            }
            ARIMAResultView(result: model, store: store, automatic: result)
        }
        .task(id: request) {
            guard let request, let choose else { return }
            let work = Task.detached(priority: .userInitiated) {
                try AutomaticARIMA.select(rank: request, result: result, model: model, cancellation: Task.checkCancellation)
            }
            do {
                let outcome = try await withTaskCancellationHandler(operation: { try await work.value }, onCancel: { work.cancel() })
                if !Task.isCancelled { choose(outcome) }
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
            if !Task.isCancelled { self.request = nil }
        }
    }

    private func number(_ value: Double?) -> String {
        value?.formatted(.number.grouping(.never).precision(.significantDigits(1...8))) ?? "—"
    }
}

private struct OriginalARIMAPlot: SmoothingResultDisplay {
    let model: ARIMA.Result
    let box: AutomaticARIMA.BoxCox
    var variable: String { model.variable }
    var title: String { "\(model.title) · Исходный ряд" }
    var actual: [Double?] { box.actual }
    var fits: [Double?] { box.fits }
    var smoothed: [Double?] { fits }
    var residuals: [Double?] { [] }
    var diagnostics: MovingAverage.Diagnostics? { nil }
    var intervalConfidence: Double { model.intervalConfidence }
    var timeAxis: TimeSeriesAxis.Settings { model.timeAxis }
    var showPlot: Bool { true }
    var showValues: Bool { false }
    var plotSmoothed: Bool { false }
    var smoothedTitle: String { model.smoothedTitle }
    var smoothedColumnTitle: String { smoothedTitle }
    var chartLabel: String { title }
    var exportName: String { "ARIMA original scale.png" }

    var forecasts: [MovingAverage.Forecast] {
        box.forecasts.compactMap { point in
            guard let value = point.value, let lower = point.lower, let upper = point.upper else { return nil }
            return .init(period: point.period, value: value, lower: lower, upper: upper)
        }
    }

    func output(_ choice: MovingAverage.Output, rows: Int?) -> Column {
        model.output(choice, rows: rows)
    }
}
