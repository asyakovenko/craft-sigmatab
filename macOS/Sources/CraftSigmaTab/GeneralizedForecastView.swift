import SigmaCore
import SwiftUI

struct StoredGeneralizedModelView: View {
    let model: StoredGeneralizedModel
    let source: AnalysisRun
    let addResult: (AnalysisRun) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if case let .binary(fit) = model.fit, let event = fit.event {
                LabeledContent("Событие", value: event.text).font(.callout)
            }
            AnalysisResultsTable(header: ["Член модели", "Оценка", "SE", model.fit.intervalKind.heading],
                rows: model.coefficients.map { coefficient in
                    let bounds = model.bounds(for: coefficient)
                    return [coefficient.term, forecastNumber(coefficient.estimate), forecastNumber(coefficient.standardError),
                            forecastBounds(lower: bounds.lower, upper: bounds.upper)]
                })
            Text("Прогноз").font(.headline)
            GeneralizedForecastView(fit: model.fit, source: source, addResult: addResult)
        }
    }
}

struct GeneralizedForecastView: View {
    private struct Forecast {
        let title: String
        let label: String
        let intervalLabel: String
        let link: String
        let confidence: Double
        let interval: PredictionIntervalKind
        let estimate: GeneralizedPredictionBatch.Estimate
        let inputs: [String]

        var metrics: [AnalysisMetric] {
            var metrics = [AnalysisMetric(label, estimate.fit), AnalysisMetric("SE", estimate.standardError)]
            if let lower = estimate.lower { metrics.append(AnalysisMetric("Нижняя граница ДИ", lower)) }
            if let upper = estimate.upper { metrics.append(AnalysisMetric("Верхняя граница ДИ", upper)) }
            return metrics
        }
    }

    let fit: StoredGeneralizedModel.Fit
    let source: AnalysisRun
    let addResult: (AnalysisRun) -> Void
    @State private var text: [String: String] = [:]
    @State private var levels: [String: Cell] = [:]
    @State private var forecast: Forecast?
    @State private var issue: String?
    @State private var confidenceText = ""
    @State private var selectedInterval: PredictionIntervalKind?
    private var interval: PredictionIntervalKind { selectedInterval ?? fit.intervalKind }

    private var buttonTitle: String {
        switch fit {
        case .binary: "Рассчитать вероятность"
        case .poisson: "Рассчитать прогноз"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(fit.predictors) { item in
                if let first = item.levels.first {
                    Picker(item.name, selection: Binding(get: { levels[item.id] ?? item.referenceLevel ?? first }, set: {
                        levels[item.id] = $0
                        forecast = nil
                        issue = nil
                    })) {
                        ForEach(item.levels, id: \.self) { value in Text(value.text).tag(value) }
                    }
                    .accessibilityLabel("Прогноз · \(item.name)")
                } else {
                    LabeledContent(item.name) {
                        TextField("Значение", text: Binding(get: { input(for: item.id) }, set: {
                            text[item.id] = $0
                            forecast = nil
                            issue = nil
                        }))
                        .accessibilityLabel("Прогноз · \(item.name)")
                    }
                }
            }
            PredictionIntervalControls(defaultConfidence: fit.confidence, confidence: $confidenceText, kind: Binding(get: { interval }, set: { selectedInterval = $0 }))
            Button(buttonTitle, action: predict).buttonStyle(.borderedProminent)
            if let issue { Text(issue).font(.callout).foregroundStyle(.red) }
            if let forecast {
                let heading = forecast.interval == .twoSided ? forecast.intervalLabel : forecast.interval.heading
                AnalysisResultsTable(header: [forecast.label, "SE", heading], rows: [[
                    forecastNumber(forecast.estimate.fit), forecastNumber(forecast.estimate.standardError),
                    forecastBounds(lower: forecast.estimate.lower, upper: forecast.estimate.upper),
                ]])
                Button("Сохранить прогноз") {
                    addResult(AnalysisRun(title: forecast.title, worksheet: source.worksheet,
                        worksheetID: source.worksheetID, worksheetRevision: source.worksheetRevision, inputs: forecast.inputs,
                        parameters: [forecast.link, "Доверие \(forecast.confidence.formatted(.percent))"],
                        metrics: forecast.metrics))
                }
            }
        }
        .onChange(of: confidenceText) { _, _ in clearForecast() }
        .onChange(of: interval) { _, _ in clearForecast() }
    }

    private func clearForecast() {
        forecast = nil
        issue = nil
    }

    private func input(for id: String) -> String {
        text[id] ?? source.factorialCovariateMeans[id].map { String($0) } ?? ""
    }

    private func predict() {
        do {
            let values: [Cell] = try fit.predictors.map { item in
                if let first = item.levels.first { return levels[item.id] ?? item.referenceLevel ?? first }
                let entered = (input(for: item.id)).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
                guard let number = Double(entered), number.isFinite else {
                    throw SigmaError.invalid("Введите число для предиктора «\(item.name)».")
                }
                return .number(number)
            }
            let inputs = zip(fit.predictors, values).map { "\($0.name) = \($1.text)" }
            let confidence = try predictionConfidence(confidenceText, default: fit.confidence)
            let estimate = try fit.estimate(values, confidence: confidence, interval: interval)
            switch fit {
            case .binary(let model):
                forecast = Forecast(title: "Вероятность · \(model.response)", label: "Вероятность события",
                    intervalLabel: "Доверительный интервал", link: model.link.rawValue, confidence: confidence,
                    interval: interval, estimate: estimate, inputs: inputs)
            case .poisson(let model):
                forecast = Forecast(title: "Прогноз Пуассона · \(model.response)", label: "Ожидаемое число событий",
                    intervalLabel: "ДИ среднего", link: model.link.rawValue, confidence: confidence,
                    interval: interval, estimate: estimate, inputs: inputs)
            }
            issue = nil
        } catch {
            forecast = nil
            issue = error.localizedDescription
        }
    }
}

struct PredictionIntervalControls: View {
    let defaultConfidence: Double
    @Binding var confidence: String
    @Binding var kind: PredictionIntervalKind
    var accessibilityContext = ""

    var body: some View {
        HStack(spacing: 16) {
            LabeledContent("Доверие, %") {
                TextField((100 * defaultConfidence).formatted(.number.grouping(.never)), text: $confidence)
                    .frame(width: 75)
                    .accessibilityLabel("Доверие для прогноза" + accessibilityContext)
            }
            Picker("Тип интервала", selection: $kind) {
                ForEach([PredictionIntervalKind.twoSided, .lower, .upper], id: \.self) { type in
                    Text(type.title).tag(type)
                }
            }
            .accessibilityLabel("Тип интервала прогноза" + accessibilityContext)
        }
    }
}

extension PredictionIntervalKind {
    var heading: String {
        switch self {
        case .lower: "Нижняя граница ДИ"
        case .twoSided: "Доверительный интервал"
        case .upper: "Верхняя граница ДИ"
        }
    }
}

func predictionConfidence(_ text: String, default value: Double) throws -> Double {
    let entered = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
    if entered.isEmpty { return value }
    guard let percent = Double(entered), percent > 0, percent < 100 else {
        throw SigmaError.invalid("Введите уровень доверия от 0 до 100%.")
    }
    return percent / 100
}

func forecastBounds(lower: Double?, upper: Double?) -> String {
    if let lower, let upper {
        return "[\(forecastNumber(lower)); \(forecastNumber(upper))]"
    }
    return (lower ?? upper).map(forecastNumber) ?? "—"
}

func forecastNumber(_ value: Double) -> String {
    let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...9))
    return value.formatted(value != 0 && abs(value) < 0.0001 ? format.notation(.scientific) : format)
}
