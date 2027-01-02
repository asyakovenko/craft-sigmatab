import Foundation

public enum MovingAverage {
    public enum Output: String, CaseIterable, Sendable {
        case smoothed = "SMOOTHED", fits = "FITS", residuals = "RESIDUALS"
        case forecast = "FSTORE", lower = "LOWER", upper = "UPPER"

        public var label: String {
            switch self {
            case .smoothed: "Скользящее среднее"
            case .fits: "Расчётные значения"
            case .residuals: "Остатки"
            case .forecast: "Прогноз"
            case .lower: "Нижняя граница 95%"
            case .upper: "Верхняя граница 95%"
            }
        }

        func column(smoothed: [Double?], fits: [Double?], residuals: [Double?], forecasts: [Forecast],
                    rows: Int?, smoothedName: String = "Скользящее среднее") -> Column {
            let observations: [Double?]
            switch self {
            case .smoothed: observations = smoothed
            case .fits: observations = fits
            case .residuals: observations = residuals
            case .forecast: observations = forecasts.map(\.value)
            case .lower: observations = forecasts.map(\.lower)
            case .upper: observations = forecasts.map(\.upper)
            }
            let values = observations.map { $0.map(Cell.number) ?? .missing }
                + Array(repeating: Cell.missing, count: max(0, (rows ?? 0) - observations.count))
            return Column(id: rawValue, name: self == .smoothed ? smoothedName : label, kind: .numeric, values: values,
                          storedRowCount: observations.count)
        }

        public var needsForecast: Bool { self == .forecast || self == .lower || self == .upper }
    }

    public enum ResidualPlot: String, CaseIterable, Codable, Sendable {
        case histogram = "GHISTOGRAM", normal = "GNORMAL", fits = "GFITS", order = "GORDER"

        public var label: String {
            switch self {
            case .histogram: "Гистограмма остатков"
            case .normal: "Нормальный вероятностный график"
            case .fits: "Остатки и расчётные значения"
            case .order: "Остатки по порядку"
            }
        }
    }

    public struct Diagnostics: Codable, Equatable, Sendable {
        public struct NormalPoint: Codable, Equatable, Identifiable, Sendable {
            public let id: Int
            public let quantile: Double
            public let residual: Double
        }

        public struct Variable: Codable, Equatable, Identifiable, Sendable {
            public let id: String
            public let name: String
            public let values: [Double?]
        }

        public let histogram: [HistogramBin]?
        public let normal: [NormalPoint]?
        public let showFits: Bool
        public let showOrder: Bool
        public let variables: [Variable]

        func isValid(rowCount: Int) -> Bool {
            (histogram?.allSatisfy { bin in
                bin.lower.isFinite && bin.upper.isFinite && bin.lower < bin.upper && (0...rowCount).contains(bin.count)
            } ?? true) && (normal?.allSatisfy { point in
                (0..<rowCount).contains(point.id) && point.quantile.isFinite && point.residual.isFinite
            } ?? true) && (normal?.count ?? 0) <= 4_000 && variables.count <= 2_048
                && variables.count <= WorkbookReading.maxCells / max(1, rowCount)
                && Set(variables.map(\.id)).count == variables.count && variables.allSatisfy {
                $0.values.count == rowCount && $0.values.allSatisfy { $0?.isFinite ?? true }
            }
        }
    }

    public struct Forecast: Codable, Equatable, Identifiable, Sendable {
        public let period: Int
        public let value: Double
        public let lower: Double
        public let upper: Double
        public var id: Int { period }

        public init(period: Int, value: Double, lower: Double, upper: Double) {
            self.period = period
            self.value = value
            self.lower = lower
            self.upper = upper
        }
    }

    public struct Options: Codable, Equatable, Sendable {
        public var length: Int
        public var centered = false
        public var horizon = 0
        public var origin: Int?
        public var title = "Скользящее среднее"
        public var plotSmoothed = false
        public var showPlot = true
        public var showValues = false
        public var start = 1
        public var increment = 1
        public var timeScale: TimeSeriesAxis?

        public var timeAxis: TimeSeriesAxis.Settings {
            get { .init(start: start, increment: increment, scale: timeScale) }
            set {
                start = newValue.start
                increment = newValue.increment
                timeScale = newValue.scale
            }
        }

        public init(length: Int) { self.length = length }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let variable: String
        public let options: Options
        public let origin: Int
        public let actual: [Double?]
        public let smoothed: [Double?]
        public let fits: [Double?]
        public let residuals: [Double?]
        public let forecasts: [Forecast]
        public let mape: Double?
        public let mad: Double?
        public let msd: Double?
        public let diagnostics: Diagnostics?

        public func output(_ choice: Output, rows: Int? = nil) -> Column {
            choice.column(smoothed: smoothed, fits: fits, residuals: residuals, forecasts: forecasts, rows: rows)
        }

        var reportMetrics: [AnalysisMetric] {
            var metrics = [AnalysisMetric("Периоды", Double(actual.count)),
                           AnalysisMetric("Пропуски", Double(actual.count(where: { $0 == nil })))]
            if let mape { metrics.append(AnalysisMetric("MAPE (%)", mape)) }
            if let mad { metrics.append(AnalysisMetric("MAD", mad)) }
            if let msd { metrics.append(AnalysisMetric("MSD", msd)) }
            return metrics
        }

        var reportParameters: [String] {
            var parameters = ["Окно \(options.length)"]
            if options.centered { parameters.append("Центрированное среднее") }
            if options.horizon > 0 { parameters.append("Начало прогноза после периода \(origin)") }
            return parameters
        }

        public func report(in sheet: Worksheet, sourceColumn: String? = nil,
                           residualColumns: [String] = [], command: String? = nil) -> AnalysisRun {
            var report = AnalysisRun(title: options.title, worksheet: sheet.name, worksheetID: sheet.id,
                                     worksheetRevision: sheet.dataRevision, inputs: [variable], parameters: reportParameters,
                                     metrics: reportMetrics, movingAverage: self)
            if let sourceColumn {
                report.minitabSourceColumns = options.timeAxis.reportColumns(series: sourceColumn, residuals: residualColumns)
            }
            report.minitabCommandLines = command?.components(separatedBy: .newlines)
            return report
        }

        public func index(for period: Int) -> Int {
            options.timeAxis.index(for: period)
        }

        func validate() throws {
            let n = actual.count
            guard n > 0, n <= WorkbookReading.maxCells, (1...n).contains(options.length),
                  (options.length...n).contains(origin), options.origin == nil || options.origin == origin,
                  forecasts.count == options.horizon, forecasts.count <= WorkbookReading.maxCells - origin,
                  options.timeAxis.isValid(observations: n, through: max(n, origin + forecasts.count)),
                  [smoothed, fits, residuals].allSatisfy({ $0.count == n }),
                  [actual, smoothed, fits, residuals].allSatisfy({ $0.allSatisfy { $0?.isFinite ?? true } }),
                  diagnostics?.isValid(rowCount: n) ?? true,
                  [mape, mad, msd].allSatisfy({ $0.map { $0.isFinite && $0 >= 0 } ?? true }),
                  forecasts.enumerated().allSatisfy({ offset, forecast in
                      forecast.period == origin + offset + 1 && [forecast.value, forecast.lower, forecast.upper].allSatisfy(\.isFinite)
                          && forecast.lower <= forecast.value && forecast.value <= forecast.upper
                  }) else { throw SigmaError.invalid("Повреждён отчёт скользящего среднего.") }
        }
    }

    public static func fit(_ column: Column, options settings: Options, residualPlots: Set<ResidualPlot> = [],
                           residualVariables: [Column] = [], cancellation: () throws -> Void = {}) throws -> Result {
        guard column.kind == .numeric else { throw SigmaError.invalid("Выберите числовой ряд.") }
        var options = settings
        let actual = column.sampleNumbers
        let n = actual.count, width = options.length, origin = options.origin ?? n
        guard n > 0, (1...n).contains(width), (width...n).contains(origin) else {
            throw SigmaError.invalid("Проверьте длину окна и начальный период прогноза.")
        }
        guard options.horizon >= 0, options.horizon <= WorkbookReading.maxCells - origin else {
            throw SigmaError.invalid("Проверьте длину прогноза.")
        }
        options.timeAxis = try options.timeAxis.snapshot(observations: n, through: max(n, origin + options.horizon))
        let (trailing, smoothed) = try averages(actual, width: width, centered: options.centered, cancellation: cancellation)
        let fits = [nil] + trailing.dropLast()
        let (residuals, mape, mad, msd) = try accuracy(actual: actual, fits: fits, cancellation: cancellation)

        var forecasts: [Forecast] = []
        if options.horizon > 0 {
            guard let value = trailing[origin - 1], let msd else {
                throw SigmaError.invalid("Для прогноза требуется полное окно в начальном периоде и хотя бы один остаток.")
            }
            let margin = Statistics.normalQuantile(0.975) * sqrt(msd), lower = value - margin, upper = value + margin
            guard lower.isFinite, upper.isFinite else { throw Statistics.rangeError }
            forecasts.reserveCapacity(options.horizon)
            for period in (origin + 1)...(origin + options.horizon) {
                if period.isMultiple(of: 1024) { try cancellation() }
                forecasts.append(Forecast(period: period, value: value, lower: lower, upper: upper))
            }
        }
        return Result(variable: column.name, options: options, origin: origin, actual: actual,
                      smoothed: smoothed, fits: fits, residuals: residuals, forecasts: forecasts,
                      mape: mape, mad: mad, msd: msd,
                      diagnostics: try diagnostics(residuals, plots: residualPlots, variables: residualVariables,
                                                   cancellation: cancellation))
    }

    static func averages(_ actual: [Double?], width: Int, centered: Bool, cancellation: () throws -> Void)
        throws -> (trailing: [Double?], smoothed: [Double?]) {
        guard (1...max(1, actual.count)).contains(width), !actual.isEmpty else {
            throw SigmaError.invalid("Проверьте длину окна скользящего среднего.")
        }
        let n = actual.count
        let observed = actual.compactMap { $0 }
        guard !observed.isEmpty else { throw SigmaError.invalid("В ряду нет наблюдений.") }
        guard observed.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        if width == 1 {
            try cancellation()
            return (actual, actual)
        }
        var trailing = [Double?](repeating: nil, count: n)
        var smoothed = centered ? trailing : []
        // A later observation must not change the scale of a completed window.
        var window = Statistics.MeanResidual(), missing = 0
        for row in actual.indices {
            if row.isMultiple(of: 1024) { try cancellation() }
            if row >= width {
                if let leaving = actual[row - width] { window.add(-leaving) }
                else { missing -= 1 }
            }
            guard let current = actual[row] else {
                missing += 1
                continue
            }
            window.add(current)
            guard row >= width - 1, missing == 0 else { continue }
            trailing[row] = window.roundedAverage(count: width)
            guard centered else { continue }
            let middle = row - width / 2
            if width.isMultiple(of: 2) {
                guard row >= width, let previous = actual[row - width] else { continue }
                // Add the preceding window without rounding either average first.
                var both = window
                both.add(window, times: 1)
                both.add(previous)
                both.add(-current)
                smoothed[middle] = both.roundedAverage(count: 2 * width)
            } else {
                smoothed[middle] = trailing[row]
            }
        }
        return (trailing, centered ? smoothed : trailing)
    }

    static func accuracy(actual: [Double?], fits: [Double?], cancellation: () throws -> Void)
        throws -> (residuals: [Double?], mape: Double?, mad: Double?, msd: Double?) {
        var residuals = [Double?](repeating: nil, count: actual.count)
        var errors: [Double] = [], percentages: [Double] = []
        for row in actual.indices {
            if row.isMultiple(of: 1024) { try cancellation() }
            guard let observed = actual[row], let predicted = fits[row] else { continue }
            let residual = observed - predicted
            guard residual.isFinite else { throw Statistics.rangeError }
            residuals[row] = residual
            errors.append(abs(residual))
            if observed != 0 { percentages.append(abs(residual / observed)) }
        }
        let mad = try mean(errors)
        let mape = try mean(percentages).map { $0 * 100 }
        let msd: Double? = try errors.max().map { magnitude in
            if magnitude == 0 { return 0 }
            let normalized = errors.map { pow($0 / magnitude, 2) }
            let rms = sqrt(try mean(normalized) ?? 0) * magnitude
            return rms * rms
        }
        guard [mape, mad, msd].allSatisfy({ $0?.isFinite ?? true }) else { throw Statistics.rangeError }

        return (residuals, mape, mad, msd)
    }

    static func diagnostics(_ residuals: [Double?], plots: Set<ResidualPlot>, variables: [Column],
                                    cancellation: () throws -> Void) throws -> Diagnostics? {
        guard !plots.isEmpty || !variables.isEmpty else { return nil }
        guard variables.count <= 2_048, variables.count <= WorkbookReading.maxCells / residuals.count,
              Set(variables.map(\.id)).count == variables.count else {
            throw SigmaError.invalid("Проверьте число переменных для графиков остатков.")
        }
        let histogram = plots.contains(.histogram)
            ? (residuals.contains { $0 != nil } ? try Statistics.histogram(residuals) : []) : nil
        var normal: [Diagnostics.NormalPoint]?
        if plots.contains(.normal) {
            let sorted = residuals.compactMap { $0 }.sorted()
            let step = max(1, (sorted.count + 3_999) / 4_000)
            normal = try stride(from: 0, to: sorted.count, by: step).map { row in
                try cancellation()
                let probability = (Double(row + 1) - 0.375) / (Double(sorted.count) + 0.25)
                return Diagnostics.NormalPoint(id: row, quantile: Statistics.normalQuantile(probability), residual: sorted[row])
            }
        }
        let comparison = try variables.map { column in
            try cancellation()
            guard column.kind != .text else {
                throw SigmaError.invalid("Для графика остатков выберите числовой столбец или столбец дат.")
            }
            let values = column.values.prefix(residuals.count).map(\.number)
            let padded = values + Array(repeating: nil, count: residuals.count - values.count)
            guard padded.allSatisfy({ $0?.isFinite ?? true }) else { throw Statistics.rangeError }
            return Diagnostics.Variable(id: column.id, name: column.name, values: padded)
        }
        return Diagnostics(histogram: histogram, normal: normal, showFits: plots.contains(.fits),
                           showOrder: plots.contains(.order), variables: comparison)
    }

    private static func mean(_ numbers: [Double]) throws -> Double? {
        guard let magnitude = numbers.max() else { return nil }
        guard magnitude.isFinite else { throw Statistics.rangeError }
        if magnitude == 0 { return 0 }
        var sum = Sum()
        for number in numbers { sum.add(number / magnitude) }
        return min(1, sum.value / Double(numbers.count)) * magnitude
    }

    private struct Sum {
        var total = 0.0
        var correction = 0.0
        var value: Double { total + correction }

        mutating func add(_ value: Double) {
            let next = total + value
            correction += abs(total) >= abs(value) ? (total - next) + value : (value - next) + total
            total = next
        }
    }
}
