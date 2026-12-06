import Foundation

public enum ARIMA {
    public struct Orders: Codable, Equatable, Sendable {
        public var ar: Int
        public var difference: Int
        public var ma: Int
        public var seasonalAR: Int
        public var seasonalDifference: Int
        public var seasonalMA: Int
        public var period: Int

        public init(ar: Int = 1, difference: Int = 0, ma: Int = 0, seasonalAR: Int = 0,
                    seasonalDifference: Int = 0, seasonalMA: Int = 0, period: Int = 0) {
            self.ar = ar
            self.difference = difference
            self.ma = ma
            self.seasonalAR = seasonalAR
            self.seasonalDifference = seasonalDifference
            self.seasonalMA = seasonalMA
            self.period = period
        }

        public var name: String {
            let base = "ARIMA(\(ar), \(difference), \(ma))"
            return period == 0 ? base : base + "(\(seasonalAR), \(seasonalDifference), \(seasonalMA))[\(period)]"
        }

        var count: Int { ar + ma + seasonalAR + seasonalMA }
        var dropped: Int { difference + period * seasonalDifference }
        var defaultConstant: Bool { difference == 0 && seasonalDifference == 0 }
        var isRandomWalk: Bool { ar == 0 && ma == 0 && seasonalAR == 0 && seasonalMA == 0 && period == 0 && difference == 1 }

        func isValid(constant: Bool, automatic: Bool = false) -> Bool {
            let maxPeriod = automatic ? WorkbookReading.maxCells / 2 : 99
            guard [ar, ma, seasonalAR, seasonalMA].allSatisfy({ (0...5).contains($0) }),
                  [difference, seasonalDifference].allSatisfy({ (0...99).contains($0) }),
                  period == 0 || (2...maxPeriod).contains(period),
                  period > 0 || (seasonalAR == 0 && seasonalDifference == 0 && seasonalMA == 0),
                  count > 0 || (automatic && isRandomWalk), count + (constant ? 1 : 0) <= 10 else { return false }
            let autoregressiveOrder = ar + period * seasonalAR + (automatic ? 0 : dropped)
            return max(autoregressiveOrder, ma + period * seasonalMA) < 100
        }
    }

    public struct Options: Codable, Equatable, Sendable {
        public var orders = Orders()
        public var constant: Bool?
        public var starting: [Double]?
        public var horizon = 0
        public var origin: Int?
        public var brief = 2
        public var showPlot = false
        public var showACF = false
        public var showPACF = false
        public var confidence: Double?
        public var timeAxis: TimeSeriesAxis.Settings?
        var standardizedDiagnostics: Bool?
        var automatic: Bool?

        public init(orders: Orders = Orders()) { self.orders = orders }

        var withConstant: Bool { constant ?? orders.defaultConstant }
        var validConfidence: Bool { confidence.map { $0 > 0.5 && $0 < 1 } ?? true }
    }

    public enum Output: String, CaseIterable, Sendable {
        case residuals = "RESIDUALS", fits = "FITS", coefficients = "COEF"
        case forecast = "FORECAST", lower = "LOWER", upper = "UPPER"

        public var label: String {
            switch self {
            case .residuals: "Остатки"
            case .fits: "Расчётные значения"
            case .coefficients: "Коэффициенты"
            case .forecast: "Прогноз"
            case .lower: "Нижняя граница 95%"
            case .upper: "Верхняя граница 95%"
            }
        }

        public var needsForecast: Bool { self == .forecast || self == .lower || self == .upper }
    }

    public struct Coefficient: Codable, Equatable, Sendable {
        public let name: String
        public let value: Double
        public let standardError: Double?
        public let t: Double?
        public let p: Double?
    }

    public struct Iteration: Codable, Equatable, Sendable {
        public let sse: Double
        public let parameters: [Double]
    }

    public struct Portmanteau: Codable, Equatable, Sendable {
        public let lag: Int
        public let statistic: Double
        public let df: Int
        public let p: Double
    }

    public struct Result: Codable, Equatable, Sendable {
        public let variable: String
        public let options: Options
        public let actual: [Double?]
        public let fits: [Double?]
        public let residuals: [Double?]
        public let coefficients: [Coefficient]
        public let mean: Coefficient?
        public let df: Int
        public let ss: Double
        public let ms: Double
        public let origin: Int
        public let forecasts: [MovingAverage.Forecast]
        public let forecastStandardErrors: [Double]?
        public let iterations: [Iteration]
        public let backcastValues: [Double]
        public let backcastResiduals: [Double]
        public let correlations: [[Double]]?
        public let converged: Bool
        public let ljungBox: [Portmanteau]
        public let acf: SeriesCorrelations.Result?
        public let pacf: SeriesCorrelations.Result?
        public let diagnostics: MovingAverage.Diagnostics?

        public var diagnosticResiduals: [Double?] {
            options.standardizedDiagnostics == true ? arimaStandardized(residuals, ms: ms) : residuals
        }

        public func output(_ output: Output, rows: Int? = nil) -> Column {
            let values: [Double?]
            switch output {
            case .residuals: values = residuals
            case .fits: values = fits
            case .coefficients: values = coefficients.map(\.value)
            case .forecast: values = forecasts.map(\.value)
            case .lower: values = forecasts.map(\.lower)
            case .upper: values = forecasts.map(\.upper)
            }
            let cells = values.map { $0.map(Cell.number) ?? .missing }
                + Array(repeating: Cell.missing, count: max(0, (rows ?? 0) - values.count))
            return Column(id: output.rawValue, name: output.label, kind: .numeric, values: cells,
                          storedRowCount: values.count)
        }

        var reportMetrics: [AnalysisMetric] {
            [AnalysisMetric("Наблюдения после разностей", Double(df + coefficients.count)),
             AnalysisMetric("Степени свободы", Double(df)), AnalysisMetric("SS остатков", ss),
             AnalysisMetric("MS остатков", ms)]
        }

        var reportParameters: [String] {
            var parameters = [options.withConstant ? "С константой" : "Без константы"]
            if !forecasts.isEmpty { parameters.append("Прогноз после периода \(origin)") }
            if !converged { parameters.append("Подгонка остановилась до выполнения критерия сходимости.") }
            return parameters
        }

        public func report(in sheet: Worksheet, sourceColumn: String? = nil,
                           auxiliaryColumns: [String] = [], command: String? = nil) -> AnalysisRun {
            var report = AnalysisRun(title: options.orders.name, worksheet: sheet.name, worksheetID: sheet.id,
                                     worksheetRevision: sheet.dataRevision, inputs: [variable], parameters: reportParameters,
                                     metrics: reportMetrics, arima: self)
            report.minitabSourceColumns = reportSourceColumns(in: sheet, sourceColumn: sourceColumn, auxiliaryColumns: auxiliaryColumns)
            report.minitabCommandLines = command?.components(separatedBy: .newlines)
            return report
        }

        func reportSourceColumns(in sheet: Worksheet, sourceColumn: String?, auxiliaryColumns: [String]) -> [String]? {
            let axis = options.timeAxis ?? .init()
            if let sourceColumn { return axis.reportColumns(series: sourceColumn, residuals: auxiliaryColumns) }
            let matches = sheet.columns.filter { $0.name == variable && $0.kind == .numeric }
            guard matches.count == 1, let column = matches.first else { return nil }
            return axis.reportColumns(series: column.id, residuals: auxiliaryColumns)
        }

        func validate() throws {
            let n = actual.count, count = coefficients.count
            let invalid = SigmaError.invalid("Повреждён сохранённый отчёт ARIMA.")
            guard options.orders.isValid(constant: options.withConstant, automatic: options.automatic == true),
                  options.validConfidence, (3...WorkbookReading.maxCells).contains(n),
                  (1...4).contains(options.brief), count == options.orders.count + (options.withConstant ? 1 : 0),
                  (3...n).contains(origin), options.origin == nil || options.origin == origin,
                  options.horizon == forecasts.count, (0...150).contains(forecasts.count),
                  (options.timeAxis?.isValid(observations: n, through: max(n, origin + forecasts.count)) ?? true),
                  forecastStandardErrors.map({ $0.count == forecasts.count && $0.allSatisfy { $0.isFinite && $0 >= 0 } }) ?? true,
                  (1...n).contains(df), ss.isFinite, ms.isFinite, ss >= 0, ms >= 0,
                  [actual, fits, residuals].allSatisfy({ $0.count == n && $0.allSatisfy { $0?.isFinite ?? true } }),
                  diagnostics?.isValid(rowCount: n) ?? true, backcastResiduals.count <= 100,
                  backcastValues.count == backcastResiduals.count, backcastValues.allSatisfy(\.isFinite),
                  backcastResiduals.allSatisfy(\.isFinite), iterations.count <= 26,
                  iterations.allSatisfy({ $0.sse.isFinite && $0.sse >= 0 && $0.parameters.count == count && $0.parameters.allSatisfy(\.isFinite) }),
                  correlations.map({ $0.count == count && $0.allSatisfy { $0.count == count && $0.allSatisfy { (-1...1).contains($0) } } }) ?? true,
                  (coefficients + [mean].compactMap { $0 }).allSatisfy({ value in
                      value.value.isFinite && (value.standardError.map { $0.isFinite && $0 >= 0 } ?? true)
                          && (value.t?.isFinite ?? true) && (value.p.map { (0...1).contains($0) } ?? true)
                  }), ljungBox.count <= 4, ljungBox.allSatisfy({
                      [12, 24, 36, 48].contains($0.lag) && $0.df == $0.lag - count && $0.df > 0
                          && $0.statistic.isFinite && $0.statistic >= 0 && (0...1).contains($0.p)
                  }), forecasts.enumerated().allSatisfy({ index, row in
                      row.period == origin + index + 1 && [row.value, row.lower, row.upper].allSatisfy(\.isFinite)
                          && row.lower <= row.value && row.value <= row.upper
                  }) else { throw invalid }
            try acf?.validate()
            try pacf?.validate()
        }
    }

    public static func fit(_ column: Column, options: Options, residualPlots: Set<MovingAverage.ResidualPlot> = [],
                           residualVariables: [Column] = [], cancellation: () throws -> Void = {}) throws -> Result {
        guard column.kind == .numeric else { throw SigmaError.invalid("Выберите числовой временной ряд.") }
        let order = options.orders, includeConstant = options.withConstant
        guard order.isValid(constant: includeConstant, automatic: options.automatic == true), options.validConfidence,
              (0...150).contains(options.horizon),
              options.origin == nil || options.horizon > 0, (1...4).contains(options.brief) else {
            throw SigmaError.invalid("Проверьте порядки ARIMA, сезонный период и горизонт до 150 периодов.")
        }
        let actual = column.sampleNumbers
        guard actual.count <= WorkbookReading.maxCells, let first = actual.firstIndex(where: { $0 != nil }),
              let last = actual.lastIndex(where: { $0 != nil }) else { throw SigmaError.invalid("В ряду нет наблюдений.") }
        let numberOfParameters = order.count + (includeConstant ? 1 : 0)
        let count = last - first + 1, n = count - order.dropped
        let origin = options.origin ?? last + 1
        guard n >= max(3, numberOfParameters + 1), origin > first, origin <= last + 1,
              origin - first - order.dropped >= max(3, numberOfParameters + 1) else {
            throw SigmaError.invalid("Для выбранных порядков и начала прогноза недостаточно наблюдений после разностей.")
        }
        let raw = actual[first...last].compactMap { $0 }
        guard raw.count == count, raw.allSatisfy(\.isFinite) else {
            throw SigmaError.invalid("Внутри интервала ARIMA нужен числовой ряд без пропусков.")
        }
        let differences = differencePolynomial(order)
        let transformed = try difference(raw, polynomial: differences, cancellation: cancellation)
        let fitted = try estimate(transformed[...], options: options, cancellation: cancellation)
        let df = n - numberOfParameters
        let ss = fitted.residuals.reduce(0) { $0.addingProduct($1, $1) }, ms = ss / Double(df)
        let prefix = first + order.dropped
        let residuals = Array(repeating: nil as Double?, count: prefix) + fitted.residuals.map(Optional.some)
            + Array(repeating: nil as Double?, count: actual.count - last - 1)
        let fits = zip(actual, residuals).map { observation, residual in
            residual.flatMap { error in observation.map { $0 - error } }
        }
        let inference = try coefficients(fitted, order: order, constant: includeConstant, ms: ms, df: df)
        var options = options
        options.timeAxis = try options.timeAxis?.snapshot(observations: actual.count, through: max(actual.count, origin + options.horizon))
        let forecasts: (points: [MovingAverage.Forecast], standardErrors: [Double])
        if options.horizon > 0 {
            let historySize = origin - first
            let historical = historySize == count ? fitted
                : try estimate(transformed.prefix(historySize - order.dropped), options: options, cancellation: cancellation)
            forecasts = try forecast(raw.prefix(historySize), stationary: transformed.prefix(historySize - order.dropped),
                                     fit: historical, differences: differences, count: options.horizon, origin: origin,
                                     parameters: numberOfParameters, confidence: options.confidence ?? 0.95)
        } else { forecasts = ([], []) }

        let errorColumn = Column(id: "RESI", name: "Остатки", kind: .numeric,
                                 values: residuals.map { $0.map(Cell.number) ?? .missing })
        let lags = min(48, n - 1)
        let acf = ss > 0 && fitted.residuals.contains(where: { $0 != fitted.residuals[0] })
            ? try SeriesCorrelations.arimaResiduals(.autocorrelation, column: errorColumn, lags: lags, cancellation: cancellation) : nil
        let pacf = options.showPACF && acf != nil
            ? try SeriesCorrelations.arimaResiduals(.partial, column: errorColumn, lags: lags, cancellation: cancellation) : nil
        let ljungBox = try (acf?.values ?? []).filter { $0.lag.isMultiple(of: 12) && $0.lag > numberOfParameters }.map { point in
            let df = point.lag - numberOfParameters
            let q = point.ljungBox ?? 0
            return Portmanteau(lag: point.lag, statistic: q, df: df, p: try ChiSquare.survival(q, df: df))
        }
        let diagnosticResiduals = options.standardizedDiagnostics == true ? arimaStandardized(residuals, ms: ms) : residuals
        let diagnostics = try MovingAverage.diagnostics(diagnosticResiduals, plots: residualPlots, variables: residualVariables,
                                                        cancellation: cancellation)
        let result = Result(variable: column.name, options: options, actual: actual, fits: fits, residuals: residuals,
                            coefficients: inference.coefficients, mean: inference.mean, df: df, ss: ss, ms: ms,
                            origin: origin, forecasts: forecasts.points, forecastStandardErrors: forecasts.standardErrors,
                            iterations: options.brief >= 2 ? fitted.iterations : [],
                            backcastValues: options.brief >= 4 ? fitted.backcast : [],
                            backcastResiduals: options.brief >= 4 ? fitted.backcastResiduals : [],
                            correlations: options.brief >= 3 ? inference.correlations : nil, converged: fitted.converged,
                            ljungBox: ljungBox, acf: options.showACF ? acf : nil, pacf: pacf, diagnostics: diagnostics)
        try result.validate()
        return result
    }

    static func arimaStandardized(_ residuals: [Double?], ms: Double) -> [Double?] {
        let sd = sqrt(ms)
        return residuals.map { $0.map { sd > 0 ? $0 / sd : 0 } }
    }
}
