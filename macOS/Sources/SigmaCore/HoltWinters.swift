import Foundation

public enum HoltWinters {
    public static let title = "Метод Холта — Уинтерса"

    public struct Weights: Codable, Equatable, Sendable {
        public let level: Double
        public let trend: Double
        public let seasonal: Double

        public init(level: Double = 0.2, trend: Double = 0.2, seasonal: Double = 0.2) {
            self.level = level
            self.trend = trend
            self.seasonal = seasonal
        }

        var isValid: Bool { [level, trend, seasonal].allSatisfy { (0...1).contains($0) } }
    }

    public struct Options: Codable, Equatable, Sendable {
        public var length: Int
        public var model = SeasonalDecomposition.Model.multiplicative
        public var weights = Weights()
        public var first = 1
        public var horizon = 0
        public var origin: Int?
        public var title = HoltWinters.title
        public var plotSmoothed = false
        public var showPlot = true
        public var showValues = false
        public var timeAxis = TimeSeriesAxis.Settings()

        public init(length: Int) { self.length = length }

        func phaseIndex(row: Int) -> Int { (row + first - 1) % length }
    }

    public enum Component: String, CaseIterable, Sendable {
        case level = "LEVEL", trend = "TREND", seasonal = "SEASONAL"

        public var label: String {
            switch self {
            case .level: "Уровень"
            case .trend: "Наклон тренда"
            case .seasonal: "Сезонная компонента"
            }
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let variable: String
        public let options: Options
        public let initialLevel: Double
        public let initialTrend: Double
        public let initialSeasonal: [Double]
        public let origin: Int
        public let actual: [Double?]
        public let level: [Double?]
        public let trend: [Double?]
        public let seasonal: [Double?]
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

        public func output(component: Component, rows: Int? = nil) -> Column {
            let observations: [Double?]
            switch component {
            case .level: observations = level
            case .trend: observations = trend
            case .seasonal: observations = seasonal
            }
            let values = observations.map { $0.map(Cell.number) ?? .missing }
                + Array(repeating: Cell.missing, count: max(0, (rows ?? 0) - observations.count))
            return Column(id: component.rawValue, name: component.label, kind: .numeric, values: values,
                          storedRowCount: observations.count)
        }

        var reportMetrics: [AnalysisMetric] {
            var metrics = [AnalysisMetric("Периоды", Double(actual.count)),
                           AnalysisMetric("Длина сезона", Double(options.length)),
                           AnalysisMetric("α (уровень)", options.weights.level),
                           AnalysisMetric("γ (тренд)", options.weights.trend),
                           AnalysisMetric("δ (сезонность)", options.weights.seasonal)]
            if let mape { metrics.append(AnalysisMetric("MAPE (%)", mape)) }
            metrics += [AnalysisMetric("MAD", mad), AnalysisMetric("MSD", msd)]
            return metrics
        }

        var reportParameters: [String] {
            var parameters = ["\(options.model.label) модель", "Начальная фаза \(options.first)"]
            if !forecasts.isEmpty { parameters.append("Прогноз после периода \(origin)") }
            return parameters
        }

        public func report(in sheet: Worksheet, sourceColumn: String? = nil,
                           residualColumns: [String] = [], command: String? = nil) -> AnalysisRun {
            var report = AnalysisRun(title: options.title, worksheet: sheet.name, worksheetID: sheet.id,
                                     worksheetRevision: sheet.dataRevision, inputs: [variable], parameters: reportParameters,
                                     metrics: reportMetrics, holtWinters: self)
            if let sourceColumn {
                report.minitabSourceColumns = options.timeAxis.reportColumns(series: sourceColumn, residuals: residualColumns)
            }
            report.minitabCommandLines = command?.components(separatedBy: .newlines)
            return report
        }

        func validate() throws {
            let n = actual.count
            guard (2...WorkbookReading.maxCells).contains(n), (2...n).contains(options.length),
                  (1...options.length).contains(options.first), (options.length...n).contains(origin),
                  options.origin ?? n == origin, options.origin == nil || !forecasts.isEmpty,
                  options.horizon == forecasts.count, forecasts.count <= WorkbookReading.maxCells - origin,
                  options.timeAxis.isValid(observations: n, through: max(n, origin + forecasts.count)),
                  options.weights.isValid, initialLevel.isFinite, initialTrend.isFinite,
                  initialSeasonal.count == options.length, initialSeasonal.allSatisfy(\.isFinite),
                  [actual, level, trend, seasonal, smoothed, fits, residuals].allSatisfy({ series in
                      series.count == n && series.allSatisfy { $0?.isFinite == true }
                  }),
                  [mape, mad, msd].allSatisfy({ $0.map { $0.isFinite && $0 >= 0 } ?? true }),
                  diagnostics?.isValid(rowCount: n) ?? true,
                  forecasts.enumerated().allSatisfy({ offset, forecast in
                      forecast.period == origin + offset + 1 && [forecast.value, forecast.lower, forecast.upper].allSatisfy(\.isFinite)
                          && forecast.lower <= forecast.value && forecast.value <= forecast.upper
                  }) else { throw SigmaError.invalid("Повреждён отчёт метода Холта — Уинтерса.") }
        }
    }

    public static func fit(_ column: Column, options settings: Options, residualPlots: Set<MovingAverage.ResidualPlot> = [],
                           residualVariables: [Column] = [], cancellation: () throws -> Void = {}) throws -> Result {
        guard column.kind == .numeric else { throw SigmaError.invalid("Выберите числовой временной ряд.") }
        var options = settings
        let actual = column.sampleNumbers
        let n = actual.count, origin = options.origin ?? n
        guard (2...WorkbookReading.maxCells).contains(n), (2...n).contains(options.length),
              (options.length...n).contains(origin), (0...(WorkbookReading.maxCells - origin)).contains(options.horizon),
              options.origin == nil || options.horizon > 0 else {
            throw SigmaError.invalid("Проверьте длину сезона, число наблюдений, начало и горизонт прогноза.")
        }
        guard (1...options.length).contains(options.first), options.weights.isValid else {
            throw SigmaError.invalid("Укажите начальную фазу в пределах сезона и три веса от 0 до 1.")
        }
        let values = actual.compactMap { $0 }
        guard values.count == n else { throw SigmaError.invalid("Для метода Холта — Уинтерса нужен ряд без пропусков.") }
        guard values.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        options.timeAxis = try options.timeAxis.snapshot(observations: n, through: max(n, origin + options.horizon))
        let fitted = try smooth(values[...], options: options, cancellation: cancellation)
        let accuracy = try MovingAverage.accuracy(actual: actual, fits: fitted.fits, cancellation: cancellation)
        guard let mad = accuracy.mad, let msd = accuracy.msd else { throw Statistics.rangeError }
        var forecasts: [MovingAverage.Forecast] = []
        if options.horizon > 0 {
            let state: State
            let forecastMAD: Double
            if origin == n {
                state = fitted.last
                forecastMAD = mad
            } else {
                let historical = try smooth(values.prefix(origin), options: options, cancellation: cancellation)
                let errors = try MovingAverage.accuracy(actual: Array(actual.prefix(origin)), fits: historical.fits,
                                                         cancellation: cancellation)
                guard let historicalMAD = errors.mad else { throw Statistics.rangeError }
                state = historical.last
                forecastMAD = historicalMAD
            }
            let weight = max(options.weights.level, options.weights.trend, options.weights.seasonal)
            let width = Statistics.normalQuantile(0.975) * 1.25 * forecastMAD
            let varianceScale = weight * weight / (4 - weight)
            forecasts = try (1...options.horizon).map { lead in
                if lead.isMultiple(of: 1_024) { try cancellation() }
                let distance = Double(lead - 1)
                let variance = 1 + varianceScale * distance * (3 - weight + weight * distance)
                let margin = width * sqrt(variance)
                let period = origin + lead
                let value = options.model.combine(state.level.addingProduct(Double(lead), state.trend),
                                                  with: state.seasonal[options.phaseIndex(row: period - 1)])
                let lower = value - margin, upper = value + margin
                guard [value, lower, upper].allSatisfy(\.isFinite) else { throw Statistics.rangeError }
                return MovingAverage.Forecast(period: period, value: value, lower: lower, upper: upper)
            }
        }
        let diagnostics = try MovingAverage.diagnostics(accuracy.residuals, plots: residualPlots, variables: residualVariables,
                                                        cancellation: cancellation)
        return Result(variable: column.name, options: options, initialLevel: fitted.initial.level,
                      initialTrend: fitted.initial.trend, initialSeasonal: fitted.initial.seasonal, origin: origin,
                      actual: actual, level: fitted.level, trend: fitted.trend, seasonal: fitted.seasonal,
                      smoothed: fitted.smoothed, fits: fitted.fits, residuals: accuracy.residuals, forecasts: forecasts,
                      mape: accuracy.mape, mad: mad, msd: msd, diagnostics: diagnostics)
    }

    private struct State {
        var level: Double
        var trend: Double
        var seasonal: [Double]
    }

    private struct Fitted {
        let initial: State
        var last: State
        var level: [Double?] = []
        var trend: [Double?] = []
        var seasonal: [Double?] = []
        var smoothed: [Double?] = []
        var fits: [Double?] = []
    }

    private static func smooth(_ values: ArraySlice<Double>, options: Options, cancellation: () throws -> Void) throws -> Fitted {
        let initial = try initialize(values, options: options, cancellation: cancellation)
        var result = Fitted(initial: initial, last: initial)
        let weights = options.weights, model = options.model
        let undefined = SigmaError.invalid("Мультипликативная модель требует ненулевых уровня и сезонных коэффициентов.")
        for (row, value) in values.enumerated() {
            if row.isMultiple(of: 1_024) { try cancellation() }
            let phase = options.phaseIndex(row: row)
            let oldLevel = result.last.level, oldTrend = result.last.trend, oldSeasonal = result.last.seasonal[phase]
            let baseline = oldLevel + oldTrend
            let fit = model.combine(baseline, with: oldSeasonal)
            let smoothed = model.combine(oldLevel, with: oldSeasonal)
            guard let adjusted = model.remove(oldSeasonal, from: value) else { throw undefined }
            let level = weights.level * adjusted + (1 - weights.level) * baseline
            guard let detrended = model.remove(level, from: value) else { throw undefined }
            let trend = weights.trend * (level - oldLevel) + (1 - weights.trend) * oldTrend
            let seasonal = weights.seasonal * detrended + (1 - weights.seasonal) * oldSeasonal
            guard [level, trend, seasonal, fit, smoothed].allSatisfy(\.isFinite) else { throw Statistics.rangeError }
            result.last.level = level
            result.last.trend = trend
            result.last.seasonal[phase] = seasonal
            result.level.append(level)
            result.trend.append(trend)
            result.seasonal.append(seasonal)
            result.fits.append(fit)
            result.smoothed.append(smoothed)
        }
        return result
    }

    private static func initialize(_ values: ArraySlice<Double>, options: Options, cancellation: () throws -> Void) throws -> State {
        let length = options.length
        let count = min(values.count, max(4, length))
        let observations = values.map(Optional.some)
        let firstLine = try TrendAnalysis.linearCoefficients(Array(observations.prefix(count)), cancellation: cancellation)
        let fullLine = try TrendAnalysis.linearCoefficients(observations, cancellation: cancellation)
        let multiplicative = options.model == .multiplicative
        var shift = 0.0
        if multiplicative {
            let minimum = values.min() ?? 0, maximum = values.max() ?? 0
            let mean = values.reduce(0) { $0 + $1 / Double(values.count) }
            // The denominator uses the shifted regression, while the numerator uses the observed series.
            shift = 2 * (maximum - minimum) + 2 * abs(mean)
            guard shift.isFinite else { throw Statistics.rangeError }
        }
        var seasonal = [Double](repeating: 0, count: length)
        var counts = [Int](repeating: 0, count: length)
        for (row, value) in values.enumerated() {
            if row.isMultiple(of: 1_024) { try cancellation() }
            let phase = options.phaseIndex(row: row)
            let center = (fullLine.intercept + shift).addingProduct(Double(row + 1), fullLine.slope)
            guard let component = options.model.remove(center, from: value) else {
                throw SigmaError.invalid("Нулевое значение тренда при инициализации сезонности.")
            }
            seasonal[phase] += component
            counts[phase] += 1
        }
        for phase in seasonal.indices { seasonal[phase] /= Double(counts[phase]) }
        if multiplicative {
            let mean = seasonal.reduce(0, +) / Double(length)
            guard mean != 0 else { throw SigmaError.invalid("Нулевое среднее начальных сезонных коэффициентов.") }
            seasonal = seasonal.map { $0 / mean }
            guard !seasonal.contains(0) else { throw SigmaError.invalid("Нулевой начальный сезонный коэффициент.") }
        }
        guard seasonal.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        return State(level: firstLine.intercept, trend: firstLine.slope, seasonal: seasonal)
    }
}
