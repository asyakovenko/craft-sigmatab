import Foundation

public enum SeasonalDecomposition {
    public enum Model: String, CaseIterable, Codable, Sendable {
        case multiplicative, additive

        public var label: String { self == .additive ? "Аддитивная" : "Мультипликативная" }

        func remove(_ component: Double, from value: Double) -> Double? {
            if self == .additive { return value - component }
            return component == 0 ? nil : value / component
        }

        func combine(_ level: Double, with seasonal: Double) -> Double {
            self == .additive ? level + seasonal : level * seasonal
        }
    }

    public enum Output: String, CaseIterable, Sendable {
        case trend = "TRENDS", detrended = "DETREND", seasonals = "SEASONALS", adjusted = "DESEASONALS"
        case fits = "FITS", residuals = "RESIDUALS", forecast = "FSTORE"

        public var label: String {
            switch self {
            case .trend: "Тренд"
            case .detrended: "Ряд без тренда"
            case .seasonals: "Сезонная компонента"
            case .adjusted: "Ряд без сезонности"
            case .fits: "Расчётные значения"
            case .residuals: "Остатки"
            case .forecast: "Прогноз"
            }
        }
    }

    public struct Options: Codable, Equatable, Sendable {
        public var length: Int
        public var model = Model.multiplicative
        public var withTrend = true
        public var first = 1
        public var horizon = 0
        public var origin: Int?
        public var title = "Сезонная декомпозиция"
        public var showPlot = true
        public var showValues = false
        public var timeAxis = TimeSeriesAxis.Settings()

        public init(length: Int) { self.length = length }

        public func phase(for period: Int) -> Int { ((period - 1) + (first - 1)) % length + 1 }
    }

    public typealias Box = BoxPlotSummary

    public struct Season: Codable, Equatable, Identifiable, Sendable {
        public let id: Int
        public let index: Double
        public let variation: Double
        public let detrended: Box?
        public let residuals: Box?
    }

    public struct Result: Codable, Equatable, Sendable {
        public let variable: String
        public let options: Options
        public let intercept: Double
        public let slope: Double
        public let actual: [Double?]
        public let trend: [Double]
        public let detrended: [Double?]
        public let adjusted: [Double?]
        public let fits: [Double]
        public let residuals: [Double?]
        public let seasons: [Season]
        public let forecasts: [TrendAnalysis.Forecast]
        public let mape: Double?
        public let mad: Double
        public let msd: Double
        public let diagnostics: MovingAverage.Diagnostics?

        public func output(_ choice: Output, rows: Int? = nil) -> Column {
            let observations: [Double?]
            switch choice {
            case .trend: observations = trend.map(Optional.some)
            case .detrended: observations = detrended
            case .seasonals: observations = actual.indices.map { seasons[options.phase(for: $0 + 1) - 1].index }
            case .adjusted: observations = adjusted
            case .fits: observations = fits.map(Optional.some)
            case .residuals: observations = residuals
            case .forecast: observations = forecasts.map(\.value)
            }
            let values = observations.map { $0.map(Cell.number) ?? .missing }
                + Array(repeating: Cell.missing, count: max(0, (rows ?? 0) - observations.count))
            return Column(id: choice.rawValue, name: choice.label, kind: .numeric, values: values,
                          storedRowCount: observations.count)
        }

        var reportMetrics: [AnalysisMetric] {
            var metrics = [AnalysisMetric("Периоды", Double(actual.count)),
                           AnalysisMetric("Пропуски", Double(actual.count(where: { $0 == nil })))]
            if let mape { metrics.append(AnalysisMetric("MAPE (%)", mape)) }
            metrics += [AnalysisMetric("MAD", mad), AnalysisMetric("MSD", msd)]
            return metrics
        }

        var reportParameters: [String] {
            [options.model.label, options.withTrend ? "Тренд и сезонность" : "Только сезонность",
             "Цикл \(options.length) периодов"]
        }

        public func report(in sheet: Worksheet, sourceColumn: String? = nil,
                           residualColumns: [String] = [], command: String? = nil) -> AnalysisRun {
            var report = AnalysisRun(title: options.title, worksheet: sheet.name, worksheetID: sheet.id,
                                     worksheetRevision: sheet.dataRevision, inputs: [variable],
                                     parameters: reportParameters, metrics: reportMetrics, decomposition: self)
            if let sourceColumn {
                report.minitabSourceColumns = options.timeAxis.reportColumns(series: sourceColumn, residuals: residualColumns)
            }
            report.minitabCommandLines = command?.components(separatedBy: .newlines)
            return report
        }

        func validate() throws {
            let rows = actual.count
            let origin = options.origin ?? rows
            guard rows <= WorkbookReading.maxCells, options.length >= 2, options.length <= rows / 2,
                  (1...options.length).contains(options.first), (2 * options.length...rows).contains(origin),
                  options.origin == nil || options.horizon > 0, options.horizon == forecasts.count,
                  forecasts.count <= WorkbookReading.maxCells - origin,
                  options.timeAxis.isValid(observations: rows, through: max(rows, origin + forecasts.count)),
                  [intercept, slope].allSatisfy(\.isFinite), options.withTrend || slope == 0,
                  [trend, fits].allSatisfy({ $0.count == rows && $0.allSatisfy(\.isFinite) }),
                  [actual, detrended, adjusted, residuals].allSatisfy({ $0.count == rows && $0.allSatisfy { $0?.isFinite ?? true } }),
                  seasons.count == options.length, seasons.enumerated().allSatisfy({ offset, item in
                      item.id == offset + 1 && item.index.isFinite && (options.model == .additive || item.index > 0)
                          && (0...100.00000001).contains(item.variation)
                          && (item.detrended?.isValid ?? true) && (item.residuals?.isValid ?? true)
                  }),
                  seasons.reduce(0, { $0 + ($1.detrended?.outliers.count ?? 0) + ($1.residuals?.outliers.count ?? 0) }) <= 2 * rows,
                  forecasts.enumerated().allSatisfy({ $0.element.period == origin + $0.offset + 1 && $0.element.value.isFinite }),
                  [mape, mad, msd].allSatisfy({ $0.map { $0.isFinite && $0 >= 0 } ?? true }),
                  diagnostics?.isValid(rowCount: rows) ?? true else {
                throw SigmaError.invalid("Повреждён отчёт сезонной декомпозиции.")
            }
        }
    }

    public static func fit(_ column: Column, options settings: Options, residualPlots: Set<MovingAverage.ResidualPlot> = [],
                           residualVariables: [Column] = [], cancellation: () throws -> Void = {}) throws -> Result {
        guard column.kind == .numeric else { throw SigmaError.invalid("Выберите числовой временной ряд.") }
        var options = settings
        let actual = column.sampleNumbers
        let n = actual.count
        let origin = options.origin ?? n
        guard n <= WorkbookReading.maxCells, options.length >= 2, options.length <= n / 2,
              (1...options.length).contains(options.first), (2 * options.length...n).contains(origin),
              (0...(WorkbookReading.maxCells - origin)).contains(options.horizon),
              options.origin == nil || options.horizon > 0 else {
            throw SigmaError.invalid("Проверьте длину цикла, первый сезонный период и начало прогноза. Нужны хотя бы два полных цикла.")
        }
        if options.model == .multiplicative, actual.contains(where: { ($0 ?? 0) < 0 }) {
            throw SigmaError.invalid("Для мультипликативной модели нужны неотрицательные наблюдения.")
        }
        options.timeAxis = try options.timeAxis.snapshot(observations: n, through: max(n, origin + options.horizon))
        let model = try estimate(actual, options: options, cancellation: cancellation)
        let trend = try (1...n).map { index in
            if index.isMultiple(of: 1_024) { try cancellation() }
            return model.level(index)
        }
        let detrended = zip(actual, trend).map { value, component in value.flatMap { options.model.remove(component, from: $0) } }
        let fits = (1...n).map { model.predict($0, options: options) }
        let accuracy = try MovingAverage.accuracy(actual: actual, fits: fits.map(Optional.some), cancellation: cancellation)
        guard let mad = accuracy.mad, let msd = accuracy.msd else { throw Statistics.rangeError }

        var forecasts: [TrendAnalysis.Forecast] = []
        if options.horizon > 0 {
            let historical = origin == n ? model
                : try estimate(Array(actual.prefix(origin)), options: options, cancellation: cancellation)
            forecasts = try (1...options.horizon).map { offset in
                if offset.isMultiple(of: 1_024) { try cancellation() }
                let period = origin + offset
                return TrendAnalysis.Forecast(period: period, value: historical.predict(period, options: options))
            }
        }
        let seasons = try seasonalSummary(model.indices, detrended: detrended, residuals: accuracy.residuals,
                                          options: options, cancellation: cancellation)
        let diagnostics = try MovingAverage.diagnostics(accuracy.residuals, plots: residualPlots, variables: residualVariables,
                                                        cancellation: cancellation)
        let result = Result(variable: column.name, options: options, intercept: model.intercept, slope: model.slope,
                            actual: actual, trend: trend, detrended: detrended, adjusted: model.adjusted,
                            fits: fits, residuals: accuracy.residuals, seasons: seasons, forecasts: forecasts,
                            mape: accuracy.mape, mad: mad, msd: msd, diagnostics: diagnostics)
        try result.validate()
        return result
    }

    private struct Fit {
        let indices: [Double]
        let adjusted: [Double?]
        let intercept: Double
        let slope: Double

        func level(_ period: Int) -> Double { intercept.addingProduct(slope, Double(period)) }

        func predict(_ period: Int, options: Options) -> Double {
            options.model.combine(level(period), with: indices[options.phase(for: period) - 1])
        }
    }

    private static func estimate(_ actual: [Double?], options: Options, cancellation: () throws -> Void) throws -> Fit {
        let windows = try MovingAverage.averages(actual, width: options.length, centered: true, cancellation: cancellation).smoothed
        var raw = [[Double]](repeating: [], count: options.length)
        for (row, pair) in zip(actual, windows).enumerated() {
            if row.isMultiple(of: 1_024) { try cancellation() }
            guard let y = pair.0, let moving = pair.1, let value = options.model.remove(moving, from: y) else { continue }
            guard value.isFinite else { throw Statistics.rangeError }
            raw[options.phase(for: row + 1) - 1].append(value)
        }
        let medians = try raw.enumerated().map { index, values in
            try cancellation()
            guard !values.isEmpty else {
                throw SigmaError.invalid("Недостаточно данных для сезонного периода \(index + 1).")
            }
            return RankTests.median(values.sorted())
        }
        let average = mean(medians)
        let indices: [Double]
        if options.model == .multiplicative {
            guard average > 0, medians.allSatisfy({ $0 > 0 }) else {
                throw SigmaError.invalid("В мультипликативной модели обнаружен нулевой сезонный индекс.")
            }
            indices = medians.map { $0 / average }
        } else {
            indices = medians.map { $0 - average }
        }
        let adjusted = actual.enumerated().map { row, value in
            value.flatMap { options.model.remove(indices[options.phase(for: row + 1) - 1], from: $0) }
        }
        let regression = options.withTrend ? try TrendAnalysis.linearCoefficients(adjusted, cancellation: cancellation)
            : (intercept: mean(actual.compactMap { $0 }), slope: 0.0)
        guard indices.allSatisfy(\.isFinite), adjusted.allSatisfy({ $0?.isFinite ?? true }) else { throw Statistics.rangeError }
        return Fit(indices: indices, adjusted: adjusted, intercept: regression.intercept, slope: regression.slope)
    }

    private static func seasonalSummary(_ indices: [Double], detrended: [Double?], residuals: [Double?],
                                        options: Options, cancellation: () throws -> Void) throws -> [Season] {
        var groups = [[Double]](repeating: [], count: options.length), errors = groups
        for row in detrended.indices {
            if row.isMultiple(of: 1_024) { try cancellation() }
            let position = options.phase(for: row + 1) - 1
            if let value = detrended[row] {
                guard value.isFinite else { throw Statistics.rangeError }
                groups[position].append(value)
            }
            if let error = residuals[row] { errors[position].append(error) }
        }
        let maximum = groups.lazy.flatMap { $0 }.map(abs).max() ?? 0.0
        let spreads = groups.map { group in
            if group.count < 2 || maximum == 0 { return 0.0 }
            let values = group.map { $0 / maximum }
            let center = mean(values)
            let sum = values.reduce(0.0) { $0 + ($1 - center) * ($1 - center) }
            return sqrt(sum / Double(values.count - 1))
        }
        let total = spreads.reduce(0, +)
        return try indices.enumerated().map { offset, index in
            try cancellation()
            return Season(id: offset + 1, index: index, variation: total == 0 ? 0 : 100 * spreads[offset] / total,
                          detrended: Box.fit(groups[offset]), residuals: Box.fit(errors[offset]))
        }
    }

    private static func mean(_ values: [Double]) -> Double {
        guard let scale = values.lazy.map(abs).max(), scale > 0 else { return 0 }
        let n = Double(values.count)
        return max(-1, min(1, values.reduce(0) { $0 + $1 / scale } / n)) * scale
    }
}
