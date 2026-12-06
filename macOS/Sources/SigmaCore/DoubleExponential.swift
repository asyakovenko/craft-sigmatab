import Foundation

public enum DoubleExponential {
    public static let title = "Двойное экспоненциальное сглаживание"

    public struct Weights: Codable, Equatable, Sendable {
        public let level: Double
        public let trend: Double

        public init(level: Double, trend: Double) {
            self.level = level
            self.trend = trend
        }

        var isValid: Bool {
            level > 0 && level < 2 && (0...100).contains(trend) && level * (2 + trend) < 4
        }

        var equalRoots: Bool {
            let first = 2 - level * (1 + trend), second = level - 1
            return abs(first * first + 4 * second) <= 1e-9
        }
    }

    public struct Options: Codable, Equatable, Sendable {
        public var weights: Weights?
        public var horizon = 0
        public var origin: Int?
        public var title = DoubleExponential.title
        public var plotSmoothed = false
        public var showPlot = true
        public var showValues = false
        public var timeAxis = TimeSeriesAxis.Settings()
        public init() {}
    }

    public enum Component: String, CaseIterable, Sendable {
        case level = "LEVEL", trend = "TREND"
        public var label: String { self == .level ? "Уровень" : "Наклон тренда" }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let variable: String
        public let options: Options
        public let weights: Weights
        public let initialLevel: Double
        public let initialTrend: Double
        public let origin: Int
        public let originWeights: Weights?
        public let actual: [Double?]
        public let level: [Double?]
        public let trend: [Double?]
        public let fits: [Double?]
        public let residuals: [Double?]
        public let forecasts: [MovingAverage.Forecast]
        public let mape: Double?
        public let mad: Double
        public let msd: Double
        public let diagnostics: MovingAverage.Diagnostics?

        public var smoothed: [Double?] { level }

        public func output(_ choice: MovingAverage.Output, rows: Int? = nil) -> Column {
            choice.column(smoothed: level, fits: fits, residuals: residuals, forecasts: forecasts,
                          rows: rows, smoothedName: "Сглаженные значения")
        }

        public func output(component: Component, rows: Int? = nil) -> Column {
            let observations = component == .level ? level : trend
            let values = observations.map { $0.map(Cell.number) ?? .missing }
                + Array(repeating: Cell.missing, count: max(0, (rows ?? 0) - observations.count))
            return Column(id: component.rawValue, name: component.label, kind: .numeric, values: values,
                          storedRowCount: observations.count)
        }

        var reportMetrics: [AnalysisMetric] {
            var metrics = [AnalysisMetric("Периоды", Double(actual.count)), AnalysisMetric("α (уровень)", weights.level),
                           AnalysisMetric("γ (тренд)", weights.trend), AnalysisMetric("Начальный уровень", initialLevel),
                           AnalysisMetric("Начальный наклон", initialTrend)]
            if let mape { metrics.append(AnalysisMetric("MAPE (%)", mape)) }
            metrics += [AnalysisMetric("MAD", mad), AnalysisMetric("MSD", msd)]
            if let originWeights {
                metrics += [AnalysisMetric("α для прогноза", originWeights.level), AnalysisMetric("γ для прогноза", originWeights.trend)]
            }
            return metrics
        }

        var reportParameters: [String] {
            var parameters = [weights.equalRoots ? "Метод Брауна" : "Метод Холта"]
            if options.weights == nil { parameters.append("Автоматические веса ARIMA(0,2,2)") }
            if !forecasts.isEmpty { parameters.append("Прогноз после периода \(origin)") }
            return parameters
        }

        public func report(in sheet: Worksheet, sourceColumn: String? = nil,
                           residualColumns: [String] = [], command: String? = nil) -> AnalysisRun {
            var report = AnalysisRun(title: options.title, worksheet: sheet.name, worksheetID: sheet.id,
                                     worksheetRevision: sheet.dataRevision, inputs: [variable], parameters: reportParameters,
                                     metrics: reportMetrics, doubleExponential: self)
            if let sourceColumn {
                report.minitabSourceColumns = options.timeAxis.reportColumns(series: sourceColumn, residuals: residualColumns)
            }
            report.minitabCommandLines = command?.components(separatedBy: .newlines)
            return report
        }

        func validate() throws {
            let n = actual.count
            guard (2...WorkbookReading.maxCells).contains(n), (2...n).contains(origin),
                  options.origin ?? n == origin, options.origin == nil || !forecasts.isEmpty,
                  options.horizon == forecasts.count, forecasts.count <= WorkbookReading.maxCells - origin,
                  options.timeAxis.isValid(observations: n, through: max(n, origin + forecasts.count)),
                  weights.isValid, options.weights == nil || options.weights == weights,
                  originWeights?.isValid ?? true, (originWeights != nil) == (origin < n && options.weights == nil),
                  [initialLevel, initialTrend].allSatisfy(\.isFinite),
                  [actual, level, trend, fits, residuals].allSatisfy({ series in
                      series.count == n && series.allSatisfy { $0?.isFinite == true }
                  }),
                  [mape, mad, msd].allSatisfy({ $0.map { $0.isFinite && $0 >= 0 } ?? true }),
                  diagnostics?.isValid(rowCount: n) ?? true,
                  forecasts.enumerated().allSatisfy({ offset, forecast in
                      forecast.period == origin + offset + 1 && [forecast.value, forecast.lower, forecast.upper].allSatisfy(\.isFinite)
                          && forecast.lower <= forecast.value && forecast.value <= forecast.upper
                  }) else { throw SigmaError.invalid("Повреждён отчёт двойного экспоненциального сглаживания.") }
        }
    }

    public static func fit(_ column: Column, options settings: Options, residualPlots: Set<MovingAverage.ResidualPlot> = [],
                           residualVariables: [Column] = [], cancellation: () throws -> Void = {}) throws -> Result {
        guard column.kind == .numeric else { throw SigmaError.invalid("Выберите числовой временной ряд.") }
        var options = settings
        let actual = column.sampleNumbers
        let n = actual.count, origin = options.origin ?? n
        let minimum = options.weights == nil ? 5 : 2
        guard n >= minimum, n <= WorkbookReading.maxCells, (minimum...n).contains(origin),
              (0...(WorkbookReading.maxCells - origin)).contains(options.horizon), options.origin == nil || options.horizon > 0 else {
            throw SigmaError.invalid("Проверьте длину ряда, начало и число периодов прогноза. Требуется не менее \(minimum) наблюдений.")
        }
        guard options.weights?.isValid ?? true else {
            throw SigmaError.invalid("Укажите положительный вес уровня меньше 2 и вес тренда от 0 до 100 с α(2 + γ) < 4.")
        }
        let observations = actual.compactMap { $0 }
        guard observations.count == n else { throw SigmaError.invalid("Для экспоненциального сглаживания нужен ряд без пропусков.") }
        guard observations.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        options.timeAxis = try options.timeAxis.snapshot(observations: n, through: max(n, origin + options.horizon))
        let model = try estimate(observations.prefix(n), weights: options.weights, cancellation: cancellation)
        let fitted = try smooth(observations.prefix(n), model: model, cancellation: cancellation)
        let accuracy = try MovingAverage.accuracy(actual: actual, fits: fitted.fits, cancellation: cancellation)
        guard let mad = accuracy.mad, let msd = accuracy.msd else { throw Statistics.rangeError }

        var forecasts: [MovingAverage.Forecast] = []
        var originWeights: Weights?
        if options.horizon > 0 {
            var state = fitted.state
            var weight = model.weights
            var forecastMAD = mad
            if origin < n {
                let history = observations.prefix(origin)
                let historical = try estimate(history, weights: options.weights, cancellation: cancellation)
                let partial = try smooth(history, model: historical, cancellation: cancellation)
                let errors = try MovingAverage.accuracy(actual: Array(actual.prefix(origin)), fits: partial.fits,
                                                         cancellation: cancellation)
                guard let meanError = errors.mad else { throw Statistics.rangeError }
                state = partial.state
                weight = historical.weights
                forecastMAD = meanError
                if options.weights == nil { originWeights = weight }
            }
            let beta = max(weight.level, weight.trend)
            let width = Statistics.normalQuantile(0.975) * 1.25 * forecastMAD
            forecasts = try (1...options.horizon).map { lead in
                if lead.isMultiple(of: 1_024) { try cancellation() }
                let distance = Double(lead - 1)
                // Algebraic form of the ratio in the vendor prediction-limit formula.
                let variance = lead == 1 || width == 0 ? 1
                    : 1 + beta * beta * distance + (beta * beta * beta / (4 - beta)) * distance * distance
                guard variance.isFinite, variance >= 0 else {
                    throw SigmaError.invalid("Эти веса не дают конечных границ для выбранного горизонта прогноза.")
                }
                let margin = width * sqrt(variance)
                let value = state.level.addingProduct(Double(lead), state.trend)
                let lower = value - margin, upper = value + margin
                guard [value, lower, upper].allSatisfy(\.isFinite) else { throw Statistics.rangeError }
                return MovingAverage.Forecast(period: origin + lead, value: value, lower: lower, upper: upper)
            }
        }
        let diagnostics = try MovingAverage.diagnostics(accuracy.residuals, plots: residualPlots, variables: residualVariables,
                                                        cancellation: cancellation)
        let initial = model.reportedFits.map {
            initialState(observation: observations[0], firstFit: $0.first, secondFit: $0.second, weights: model.weights)
        } ?? model.state
        guard initial.level.isFinite, initial.trend.isFinite else { throw Statistics.rangeError }
        return Result(variable: column.name, options: options, weights: model.weights, initialLevel: initial.level,
                      initialTrend: initial.trend, origin: origin, originWeights: originWeights, actual: actual, level: fitted.level,
                      trend: fitted.trend, fits: fitted.fits, residuals: accuracy.residuals, forecasts: forecasts,
                      mape: accuracy.mape, mad: mad, msd: msd, diagnostics: diagnostics)
    }

    private typealias State = (level: Double, trend: Double)
    private typealias Model = (weights: Weights, state: State, reportedFits: (first: Double, second: Double)?)

    private static func initialState(observation: Double, firstFit: Double, secondFit: Double, weights: Weights) -> State {
        let trend = secondFit - firstFit - weights.level * (1 + weights.trend) * (observation - firstFit)
        return (firstFit - trend, trend)
    }

    private static func smooth(_ observations: ArraySlice<Double>, model: Model, cancellation: () throws -> Void)
        throws -> (level: [Double?], trend: [Double?], fits: [Double?], state: State) {
        var level: [Double?] = [], trend: [Double?] = [], fits: [Double?] = []
        level.reserveCapacity(observations.count)
        trend.reserveCapacity(observations.count)
        fits.reserveCapacity(observations.count)
        var state = model.state
        let alpha = model.weights.level, update = alpha * model.weights.trend
        for (index, value) in observations.enumerated() {
            if index.isMultiple(of: 1_024) { try cancellation() }
            let fit = state.level + state.trend, residual = value - fit
            state.level = fit.addingProduct(alpha, residual)
            state.trend = state.trend.addingProduct(update, residual)
            guard fit.isFinite, state.level.isFinite, state.trend.isFinite else { throw Statistics.rangeError }
            level.append(state.level)
            trend.append(state.trend)
            fits.append(fit)
        }
        if let reported = model.reportedFits, let thirdFit = fits[2] {
            // The first two displayed fits use reverse MA equations. From period 3
            // onward the fitted values and final forecast state use forward ARIMA innovations.
            let firstLevel = reported.first.addingProduct(alpha, observations[observations.startIndex] - reported.first)
            let secondLevel = reported.second.addingProduct(alpha, observations[observations.startIndex + 1] - reported.second)
            let firstTrend = reported.second - firstLevel
            let secondTrend = thirdFit - secondLevel
            guard [reported.first, reported.second, firstLevel, secondLevel, firstTrend, secondTrend].allSatisfy(\.isFinite) else {
                throw Statistics.rangeError
            }
            fits[0] = reported.first
            fits[1] = reported.second
            level[0] = firstLevel
            level[1] = secondLevel
            trend[0] = firstTrend
            trend[1] = secondTrend
        }
        return (level, trend, fits, state)
    }

    private static func estimate(_ observations: ArraySlice<Double>, weights: Weights?,
                                 cancellation: () throws -> Void) throws -> Model {
        let scale = observations.lazy.map(abs).max() ?? 0
        if scale == 0 { return (weights ?? Weights(level: 1, trend: 0), (0, 0), nil) }
        let normalized = observations.map { $0 / scale }
        let count = Double(normalized.count)
        if let weights {
            let middle = (count + 1) / 2
            var mean = 0.0, numerator = 0.0
            for (index, value) in normalized.enumerated() {
                if index.isMultiple(of: 4_096) { try cancellation() }
                mean += value / count
                numerator += value * (Double(index + 1) - middle)
            }
            let slope = numerator / (count * (count * count - 1) / 12)
            return (weights, ((mean - middle * slope) * scale, slope * scale), nil)
        }

        // Subtract before scaling when possible to preserve small changes on a large level.
        let differences = zip(observations.dropFirst(), observations).map { lhs, rhs in
            let delta = lhs - rhs
            return delta.isFinite ? delta / scale : (lhs / scale) - (rhs / scale)
        }
        let second = zip(differences.dropFirst(), differences).map { $0 - $1 }
        if second.allSatisfy({ abs($0) <= 16 * Double.ulpOfOne }) {
            let slope = differences[0] * scale
            return (Weights(level: 1, trend: 0), (observations[observations.startIndex] - slope, slope), nil)
        }
        var arima = ARIMA.Options(orders: .init(ar: 0, difference: 2, ma: 2))
        arima.automatic = true
        let fit = try ARIMA.estimate(second[...], options: arima, inference: false,
                                     backcastTolerance: 0.001 / scale, acceptsParameters: { coefficients in
            smoothingWeights(for: coefficients).isValid
        }, cancellation: cancellation)
        let optimal = smoothingWeights(for: fit.parameters)
        // The differenced series starts at period 3. The preceding innovations
        // seed the forward recursion that is equivalent to the fitted ARIMA model.
        let firstError = fit.backcastResiduals.dropLast().last ?? 0
        let secondError = fit.backcastResiduals.last ?? 0
        let firstFit = normalized[0] - firstError
        let secondFit = normalized[1] - secondError
        let state = initialState(observation: normalized[0], firstFit: firstFit, secondFit: secondFit, weights: optimal)
        let ma1 = fit.parameters[0], ma2 = fit.parameters[1]
        let thirdError = fit.residuals[0], fourthError = fit.residuals[1]
        let reportedSecond = 2 * normalized[2] - normalized[3] - ma1 * thirdError - ma2 * fourthError
        let reportedFirst = 2 * normalized[1] - normalized[2] - ma1 * (normalized[1] - reportedSecond) - ma2 * thirdError
        return (optimal, (state.level * scale, state.trend * scale), (reportedFirst * scale, reportedSecond * scale))
    }

    private static func smoothingWeights(for coefficients: [Double]) -> Weights {
        let alpha = 1 + coefficients[1]
        return Weights(level: alpha, trend: (2 - alpha - coefficients[0]) / alpha)
    }
}
