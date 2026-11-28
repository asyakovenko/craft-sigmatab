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

        public func report(in sheet: Worksheet) -> AnalysisRun {
            var metrics = [AnalysisMetric("Периоды", Double(actual.count)), AnalysisMetric("α (уровень)", weights.level),
                           AnalysisMetric("γ (тренд)", weights.trend), AnalysisMetric("Начальный уровень", initialLevel),
                           AnalysisMetric("Начальный наклон", initialTrend)]
            if let mape { metrics.append(AnalysisMetric("MAPE (%)", mape)) }
            metrics += [AnalysisMetric("MAD", mad), AnalysisMetric("MSD", msd)]
            if let originWeights {
                metrics += [AnalysisMetric("α для прогноза", originWeights.level), AnalysisMetric("γ для прогноза", originWeights.trend)]
            }
            var parameters = [weights.equalRoots ? "Метод Брауна" : "Метод Холта"]
            if options.weights == nil { parameters.append("Автоматические веса ARIMA(0,2,2)") }
            if !forecasts.isEmpty { parameters.append("Прогноз после периода \(origin)") }
            return AnalysisRun(title: options.title, worksheet: sheet.name, worksheetID: sheet.id,
                               worksheetRevision: sheet.dataRevision, inputs: [variable], parameters: parameters,
                               metrics: metrics, doubleExponential: self)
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
        return Result(variable: column.name, options: options, weights: model.weights, initialLevel: model.state.level,
                      initialTrend: model.state.trend, origin: origin, originWeights: originWeights, actual: actual, level: fitted.level,
                      trend: fitted.trend, fits: fitted.fits, residuals: accuracy.residuals, forecasts: forecasts,
                      mape: accuracy.mape, mad: mad, msd: msd, diagnostics: diagnostics)
    }

    private typealias State = (level: Double, trend: Double)
    private typealias Model = (weights: Weights, state: State)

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
        return (level, trend, fits, state)
    }

    private static func estimate(_ observations: ArraySlice<Double>, weights: Weights?,
                                 cancellation: () throws -> Void) throws -> Model {
        let scale = observations.lazy.map(abs).max() ?? 0
        if scale == 0 { return (weights ?? Weights(level: 1, trend: 0), (0, 0)) }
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
            return (weights, ((mean - middle * slope) * scale, slope * scale))
        }

        // Subtract before scaling when possible to preserve small changes on a large level.
        let differences = zip(observations.dropFirst(), observations).map { lhs, rhs in
            let delta = lhs - rhs
            return delta.isFinite ? delta / scale : (lhs / scale) - (rhs / scale)
        }
        let second = zip(differences.dropFirst(), differences).map { $0 - $1 }
        if second.allSatisfy({ abs($0) <= 16 * Double.ulpOfOne }) {
            let slope = differences[0] * scale
            return (Weights(level: 1, trend: 0), (observations[observations.startIndex] - slope, slope))
        }
        let coefficients = try backcastMA(second, cancellation: cancellation)
        let alpha = 1 + coefficients.second, gamma = (2 - alpha - coefficients.first) / alpha
        let optimal = Weights(level: alpha, trend: gamma)
        guard optimal.isValid else { throw SigmaError.invalid("Не удалось оценить допустимые веса ARIMA(0,2,2).") }

        let secondFit = 2 * normalized[2] - normalized[3] - coefficients.first * coefficients.error3 - coefficients.second * coefficients.error4
        let secondError = normalized[1] - secondFit
        let firstFit = 2 * normalized[1] - normalized[2] - coefficients.first * secondError - coefficients.second * coefficients.error3
        let firstError = normalized[0] - firstFit
        let firstLevel = firstFit + alpha * firstError
        let firstTrend = secondFit - firstLevel
        let trendZero = firstTrend - alpha * gamma * firstError
        let levelZero = firstFit - trendZero
        return (optimal, (levelZero * scale, trendZero * scale))
    }

    private static func backcastMA(_ differences: [Double], cancellation: () throws -> Void)
        throws -> (first: Double, second: Double, error3: Double, error4: Double) {
        struct Candidate {
            var x: Double
            var y: Double
            var sum: Double
            var error3: Double
            var error4: Double
        }
        func evaluate(_ x: Double, _ y: Double) throws -> Candidate {
            try cancellation()
            let first = x * (1 - y), alpha = 1 + y, gamma = (2 - alpha - first) / alpha
            guard abs(x) < 1, abs(y) < 1, (0...100).contains(gamma) else {
                return Candidate(x: x, y: y, sum: .infinity, error3: 0, error4: 0)
            }
            // Fit the reversed differenced series to estimate its two past observations.
            var previous = 0.0, before = 0.0
            for (index, value) in differences.reversed().enumerated() {
                if index.isMultiple(of: 4_096) { try cancellation() }
                let innovation = value + first * previous + y * before
                before = previous
                previous = innovation
            }
            let firstBackcast = -y * previous
            let secondBackcast = -first * previous - y * before
            previous = secondBackcast + first * firstBackcast
            before = firstBackcast
            var total = before * before + previous * previous
            var initialErrors = [0.0, 0.0]
            for (index, value) in differences.enumerated() {
                if index.isMultiple(of: 4_096) { try cancellation() }
                let innovation = value + first * previous + y * before
                if index < 2 { initialErrors[index] = innovation }
                before = previous
                previous = innovation
                total += innovation * innovation
            }
            return Candidate(x: x, y: y, sum: total, error3: initialErrors[0], error4: initialErrors[1])
        }

        let grid = [-0.9, -0.6, -0.3, 0, 0.3, 0.6, 0.9, 0.97]
        var best = try evaluate(0, 0)
        for a in grid {
            for b in grid {
                let trial = try evaluate(a, b)
                if trial.sum < best.sum { best = trial }
            }
        }
        let xStep = best.x > 0.88 ? -0.05 : 0.05
        let yStep = best.y > 0.88 ? -0.05 : 0.05
        var simplex = [best, try evaluate(best.x + xStep, best.y), try evaluate(best.x, best.y + yStep)]
        for _ in 0..<160 {
            simplex.sort { $0.sum < $1.sum }
            let a = simplex[0], b = simplex[1], c = simplex[2]
            if max(abs(a.x - c.x), abs(a.y - c.y), abs(a.x - b.x), abs(a.y - b.y)) < 1e-8 { break }
            let centerX = (a.x + b.x) / 2, centerY = (a.y + b.y) / 2
            let reflected = try evaluate(2 * centerX - c.x, 2 * centerY - c.y)
            if reflected.sum < a.sum {
                let expanded = try evaluate(3 * centerX - 2 * c.x, 3 * centerY - 2 * c.y)
                simplex[2] = expanded.sum < reflected.sum ? expanded : reflected
            } else if reflected.sum < b.sum {
                simplex[2] = reflected
            } else {
                let outside = reflected.sum < c.sum
                let target = outside ? reflected : c
                let contracted = try evaluate((centerX + target.x) / 2, (centerY + target.y) / 2)
                if contracted.sum < target.sum { simplex[2] = contracted }
                else {
                    simplex[1] = try evaluate((a.x + b.x) / 2, (a.y + b.y) / 2)
                    simplex[2] = try evaluate((a.x + c.x) / 2, (a.y + c.y) / 2)
                }
            }
        }
        if let minimum = simplex.min(by: { $0.sum < $1.sum }), minimum.sum < best.sum { best = minimum }
        guard best.sum.isFinite else { throw SigmaError.invalid("Не удалось оценить допустимые веса ARIMA(0,2,2).") }
        return (best.x * (1 - best.y), best.y, best.error3, best.error4)
    }
}
