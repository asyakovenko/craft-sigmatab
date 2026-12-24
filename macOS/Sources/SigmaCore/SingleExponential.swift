import Foundation

public enum SingleExponential {
    public static let title = "Простое экспоненциальное сглаживание"

    public struct Options: Codable, Equatable, Sendable {
        public var weight: Double?
        public var initial: Double?
        public var horizon = 0
        public var origin: Int?
        public var title = SingleExponential.title
        public var plotSmoothed = false
        public var showPlot = true
        public var showValues = false
        public var timeAxis = TimeSeriesAxis.Settings()

        public init() {}

        var hasValidInitialization: Bool {
            (weight.map { (0...2).contains($0) } ?? true)
                && (initial.map { $0.isFinite && weight != nil } ?? true)
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let variable: String
        public let options: Options
        public let weight: Double
        public let initial: Double
        public let origin: Int
        public let originWeight: Double?
        public let actual: [Double?]
        public let smoothed: [Double?]
        public let fits: [Double?]
        public let residuals: [Double?]
        public let forecasts: [MovingAverage.Forecast]
        public let mape: Double?
        public let mad: Double
        public let msd: Double
        public let diagnostics: MovingAverage.Diagnostics?

        public func output(_ choice: MovingAverage.Output, rows: Int? = nil) -> Column {
            choice.column(smoothed: smoothed, fits: fits, residuals: residuals, forecasts: forecasts,
                          rows: rows, smoothedName: "Сглаженные значения")
        }

        var reportMetrics: [AnalysisMetric] {
            var metrics = [AnalysisMetric("Периоды", Double(actual.count)), AnalysisMetric("α", weight),
                           AnalysisMetric("Начальное значение", initial)]
            if let mape { metrics.append(AnalysisMetric("MAPE (%)", mape)) }
            metrics += [AnalysisMetric("MAD", mad), AnalysisMetric("MSD", msd)]
            if let originWeight { metrics.append(AnalysisMetric("α для прогноза", originWeight)) }
            return metrics
        }

        var reportParameters: [String] {
            var parameters = [options.weight == nil ? "Автоматический вес ARIMA(0,1,1)" : "Заданный вес"]
            if !forecasts.isEmpty { parameters.append("Прогноз после периода \(origin)") }
            return parameters
        }

        public func report(in sheet: Worksheet, sourceColumn: String? = nil,
                           residualColumns: [String] = [], command: String? = nil) -> AnalysisRun {
            var report = AnalysisRun(title: options.title, worksheet: sheet.name, worksheetID: sheet.id,
                                     worksheetRevision: sheet.dataRevision, inputs: [variable], parameters: reportParameters,
                                     metrics: reportMetrics, singleExponential: self)
            if let sourceColumn {
                report.minitabSourceColumns = options.timeAxis.reportColumns(series: sourceColumn, residuals: residualColumns)
            }
            report.minitabCommandLines = command?.components(separatedBy: .newlines)
            return report
        }

        func validate() throws {
            let n = actual.count
            guard (1...WorkbookReading.maxCells).contains(n), (1...n).contains(origin),
                  origin == (options.origin ?? n), options.hasValidInitialization,
                  options.origin == nil || options.horizon > 0, options.horizon == forecasts.count,
                  forecasts.count <= WorkbookReading.maxCells - origin,
                  options.timeAxis.isValid(observations: n, through: max(n, origin + forecasts.count)),
                  (0...2).contains(weight), options.weight == nil || weight == options.weight, initial.isFinite,
                  (originWeight != nil) == (origin < n && options.weight == nil),
                  originWeight.map((0...2).contains) ?? true,
                  [actual, smoothed, fits, residuals].allSatisfy({ values in
                      values.count == n && values.allSatisfy { $0?.isFinite == true }
                  }),
                  diagnostics?.isValid(rowCount: n) ?? true,
                  [mape, mad, msd].allSatisfy({ $0.map { $0.isFinite && $0 >= 0 } ?? true }),
                  forecasts.enumerated().allSatisfy({ offset, forecast in
                      forecast.period == origin + offset + 1 && [forecast.value, forecast.lower, forecast.upper].allSatisfy(\.isFinite)
                          && forecast.lower <= forecast.value && forecast.value <= forecast.upper
                  }) else { throw SigmaError.invalid("Повреждён отчёт экспоненциального сглаживания.") }
        }
    }

    public static func fit(_ column: Column, options settings: Options, residualPlots: Set<MovingAverage.ResidualPlot> = [],
                           residualVariables: [Column] = [], cancellation: () throws -> Void = {}) throws -> Result {
        guard column.kind == .numeric else { throw SigmaError.invalid("Выберите числовой временной ряд.") }
        var options = settings
        let actual = column.sampleNumbers
        let n = actual.count, origin = options.origin ?? n
        guard (1...WorkbookReading.maxCells).contains(n), (1...n).contains(origin),
              (0...(WorkbookReading.maxCells - origin)).contains(options.horizon), options.origin == nil || options.horizon > 0 else {
            throw SigmaError.invalid("Проверьте длину ряда, число периодов и начало прогноза.")
        }
        guard options.hasValidInitialization else { throw SigmaError.invalid("Вес должен быть от 0 до 2. Начальное значение требует заданного веса.") }
        let observations = actual.compactMap { $0 }
        guard observations.count == n else { throw SigmaError.invalid("Для экспоненциального сглаживания нужен ряд без пропусков.") }
        guard observations.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        options.timeAxis = try options.timeAxis.snapshot(observations: n, through: max(n, origin + options.horizon))

        let model = try estimate(observations.prefix(n), options: options, cancellation: cancellation)
        let fitted = try smooth(observations.prefix(n), model: model, cancellation: cancellation)
        let (residuals, mape, mad, msd) = try MovingAverage.accuracy(actual: actual, fits: fitted.fits, cancellation: cancellation)
        guard let mad, let msd else { throw Statistics.rangeError }

        var forecasts: [MovingAverage.Forecast] = []
        var originWeight: Double?
        if options.horizon > 0, var value = fitted.smoothed.last.flatMap({ $0 }) {
            var forecastMAD = mad
            if origin < n {
                let history = observations.prefix(origin)
                let historical = try estimate(history, options: options, cancellation: cancellation)
                if options.weight == nil { originWeight = historical.weight }
                let partial = try smooth(history, model: historical, cancellation: cancellation)
                let accuracy = try MovingAverage.accuracy(actual: Array(actual.prefix(origin)), fits: partial.fits,
                                                          cancellation: cancellation)
                guard let level = partial.smoothed.last.flatMap({ $0 }), let meanError = accuracy.mad else { throw Statistics.rangeError }
                value = level
                forecastMAD = meanError
            }
            let margin = Statistics.normalQuantile(0.975) * 1.25 * forecastMAD
            let lower = value - margin, upper = value + margin
            guard lower.isFinite, upper.isFinite else { throw Statistics.rangeError }
            forecasts = try (1...options.horizon).map { offset in
                if offset.isMultiple(of: 1_024) { try cancellation() }
                return MovingAverage.Forecast(period: origin + offset, value: value, lower: lower, upper: upper)
            }
        }
        let diagnostics = try MovingAverage.diagnostics(residuals, plots: residualPlots, variables: residualVariables,
                                                        cancellation: cancellation)
        return Result(variable: column.name, options: options, weight: model.weight, initial: model.initial,
                      origin: origin, originWeight: originWeight, actual: actual, smoothed: fitted.smoothed,
                      fits: fitted.fits, residuals: residuals, forecasts: forecasts, mape: mape, mad: mad, msd: msd,
                      diagnostics: diagnostics)
    }

    private typealias Model = (weight: Double, initial: Double)

    private static func smooth(_ observations: ArraySlice<Double>, model: Model,
                               cancellation: () throws -> Void) throws -> (fits: [Double?], smoothed: [Double?]) {
        var fits: [Double?] = [], smoothed: [Double?] = []
        fits.reserveCapacity(observations.count)
        smoothed.reserveCapacity(observations.count)
        var level = model.initial
        for (index, observation) in observations.enumerated() {
            if index.isMultiple(of: 1_024) { try cancellation() }
            fits.append(level)
            level = ((1 - model.weight) * level).addingProduct(model.weight, observation)
            guard level.isFinite else { throw Statistics.rangeError }
            smoothed.append(level)
        }
        return (fits, smoothed)
    }

    static func initialMean(_ early: ArraySlice<Double>) -> Double {
        let scale = early.lazy.map(abs).max() ?? 0
        return scale == 0 ? 0 : early.reduce(0.0) { $0 + $1 / scale } / Double(early.count) * scale
    }

    private static func estimate(_ observations: ArraySlice<Double>, options: Options,
                                 cancellation: () throws -> Void) throws -> Model {
        if let weight = options.weight {
            return (weight, options.initial ?? initialMean(observations.prefix(6)))
        }

        guard observations.count >= 3, let first = observations.first else {
            throw SigmaError.invalid("Для автоматического веса нужны как минимум три наблюдения.")
        }
        if observations.allSatisfy({ $0 == first }) { return (1, first) }

        let magnitude = observations.lazy.map(abs).max() ?? 0
        let normalized = observations.map { $0 / magnitude }
        let differences = zip(normalized.dropFirst(), normalized).map { $0 - $1 }
        // In the differenced MA(1), eₜ = Δyₜ + θeₜ₋₁. Profile out the
        // first innovation with a one-parameter recursive least squares update.
        func objective(_ theta: Double) throws -> (theta: Double, sse: Double, firstError: Double) {
            var lag = 0.0, multiplier = 1.0, information = 1.0, firstError = 0.0, sse = 0.0
            for (index, change) in differences.enumerated() {
                if index.isMultiple(of: 4_096) { try cancellation() }
                lag = change + theta * lag
                multiplier *= theta
                let error = lag + multiplier * firstError
                let next = information + multiplier * multiplier
                firstError -= error * multiplier / next
                sse += error * error * (information / next)
                information = next
            }
            return (theta, sse, firstError)
        }

        let grid = try (-16...16).map { try objective(Double($0) / 16) }
        var best = grid.min { $0.sse < $1.sse }!
        let ratio = (sqrt(5.0) - 1) / 2
        for index in grid.indices {
            let preceding = index > 0 ? grid[index - 1].sse : .infinity
            let following = index + 1 < grid.count ? grid[index + 1].sse : .infinity
            guard grid[index].sse <= preceding, grid[index].sse < following || grid[index].sse < preceding else { continue }
            var lower = grid[max(0, index - 1)].theta
            var upper = grid[min(index + 1, grid.count - 1)].theta
            var left = try objective(upper - ratio * (upper - lower))
            var right = try objective(lower + ratio * (upper - lower))
            while upper - lower > 1e-9 {
                if left.sse < right.sse {
                    upper = right.theta
                    right = left
                    left = try objective(upper - ratio * (upper - lower))
                } else {
                    lower = left.theta
                    left = right
                    right = try objective(lower + ratio * (upper - lower))
                }
            }
            if left.sse < best.sse { best = left }
            if right.sse < best.sse { best = right }
        }
        let initial = (normalized[0] - best.firstError) * magnitude
        guard initial.isFinite else { throw Statistics.rangeError }
        return (1 - best.theta, initial)
    }
}
