import Foundation

public enum AutomaticARIMA {
    public static let title = "Подбор модели ARIMA"

    public enum Criterion: String, CaseIterable, Codable, Sendable {
        case aicc = "AICC", aic = "AIC", bic = "BIC"
        public var label: String { self == .aicc ? "AICc" : rawValue }
    }

    public struct Bounds: Codable, Equatable, Sendable {
        public var minimum: Int
        public var maximum: Int

        public init(_ minimum: Int, _ maximum: Int) {
            self.minimum = minimum
            self.maximum = maximum
        }

        var isValid: Bool { minimum >= 0 && maximum <= 5 && minimum <= maximum }
        var values: ClosedRange<Int> { minimum...maximum }
    }

    public struct Season: Codable, Equatable, Sendable {
        public var period: Int
        public var difference: Int
        public var ar: Bounds
        public var ma: Bounds

        public init(period: Int = 12, difference: Int = 0, ar: Bounds = .init(0, 1), ma: Bounds = .init(0, 1)) {
            self.period = period
            self.difference = difference
            self.ar = ar
            self.ma = ma
        }
    }

    public enum Transformation: Codable, Equatable, Sendable {
        case fixed(Double)
        case optimal(lower: Double, upper: Double)

        var isValid: Bool {
            switch self {
            case .fixed(let lambda): (-5...5).contains(lambda)
            case .optimal(let lower, let upper): (-5...5).contains(lower) && (-5...5).contains(upper) && lower < upper
            }
        }
    }

    public enum Table: String, CaseIterable, Codable, Sendable {
        case method = "TMETHOD", selection = "TSELECTION", iterations = "TITERATION"
        case backcast = "TBFORECAST", backcastResiduals = "TBRESIDUAL", parameters = "TPARAMETER"
        case correlations = "TCORRELATION", summary = "TSUMMARY", chiSquare = "TCHISQUARE", forecasts = "TFORECAST"

        public static let defaults: Set<Self> = [.method, .selection, .parameters, .summary, .chiSquare, .forecasts]
    }

    public struct Options: Codable, Equatable, Sendable {
        public var difference = 0
        public var ar = Bounds(0, 2)
        public var ma = Bounds(0, 2)
        public var season: Season?
        public var constant = false
        public var criterion = Criterion.aicc
        public var horizon = 0
        public var origin: Int?
        public var confidence = 0.95
        public var transformation: Transformation?
        public var showPlot = false
        public var showACF = false
        public var showPACF = false
        public var timeAxis: TimeSeriesAxis.Settings?
        public var standardizedResiduals = true
        public var tables = Table.defaults
        public var storeModel = false

        public init() {}

        func isValid(count: Int) -> Bool {
            guard (0...2).contains(difference), ar.isValid, ma.isValid,
                  (0...150).contains(horizon), origin == nil || (horizon > 0 && (1...count).contains(origin ?? 0)),
                  confidence > 0.5, confidence < 1, transformation?.isValid ?? true else { return false }
            guard let season else { return true }
            return season.period >= 2 && season.period <= count / 2 && (0...2).contains(season.difference)
                && season.ar.isValid && season.ma.isValid && (season.ar.maximum > 0 || season.ma.maximum > 0)
        }
    }

    public enum Output: String, CaseIterable, Codable, Sendable {
        case fits = "SFITS", residuals = "SRESIDUALS", standardized = "SSRESIDUALS", coefficients = "SCOEF"
        case forecast = "SFORECAST", standardErrors = "SSEFORECAST", lower = "SLULLIMITS", upper = "SUPPER"
        case transformed = "SBCSERIES", originalFits = "SOFIT", originalForecast = "SOFORECAST"
        case originalLower = "SOLULIMITS", originalUpper = "SOUPPER"

        public var label: String {
            switch self {
            case .fits: "Расчётные значения"
            case .residuals: "Остатки"
            case .standardized: "Стандартизированные остатки"
            case .coefficients: "Коэффициенты"
            case .forecast: "Прогноз"
            case .standardErrors: "Стандартные ошибки прогноза"
            case .lower: "Нижняя граница"
            case .upper: "Верхняя граница"
            case .transformed: "Ряд после преобразования"
            case .originalFits: "Расчётные значения в исходных единицах"
            case .originalForecast: "Прогноз в исходных единицах"
            case .originalLower: "Нижняя граница в исходных единицах"
            case .originalUpper: "Верхняя граница в исходных единицах"
            }
        }

        public var needsForecast: Bool {
            [.forecast, .standardErrors, .lower, .upper, .originalForecast, .originalLower, .originalUpper].contains(self)
        }

        public var needsTransformation: Bool {
            [.transformed, .originalFits, .originalForecast, .originalLower, .originalUpper].contains(self)
        }
    }

    public struct Destination: Codable, Equatable, Sendable {
        public let output: Output
        public let name: String

        public init(output: Output, name: String) {
            self.output = output
            self.name = name
        }
    }

    public struct Candidate: Codable, Equatable, Sendable {
        public let orders: ARIMA.Orders
        public let constant: Bool
        public let logLikelihood: Double
        public let aic: Double
        public let aicc: Double?
        public let bic: Double
        public let converged: Bool?

        public func score(_ criterion: Criterion) -> Double? {
            switch criterion {
            case .aic: aic
            case .aicc: aicc
            case .bic: bic
            }
        }
    }

    public struct OriginalForecast: Codable, Equatable, Sendable {
        public let period: Int
        public let value: Double?
        public let lower: Double?
        public let upper: Double?
    }

    public struct BoxCox: Codable, Equatable, Sendable {
        public let lambda: Double
        public let optimal: Double?
        public let actual: [Double?]
        public let fits: [Double?]
        public let forecasts: [OriginalForecast]
    }

    public struct Result: Codable, Equatable, Sendable {
        public let options: Options
        public let candidates: [Candidate]
        public let failed: [ARIMA.Orders]
        public var iterationLimitedCandidates: [Candidate]? = nil
        public let selectedRank: Int
        public let observations: Int
        public let boxCox: BoxCox?
        public var objectID: Int?
        public var destinations: [Destination] = []

        public var selected: Candidate { candidates[selectedRank - 1] }

        func validate(model: ARIMA.Result) throws {
            let n = model.actual.count
            guard (1...n).contains(observations), observations == model.actual.compactMap({ $0 }).count,
                  options.isValid(count: observations), (1...1_296).contains(candidates.count),
                  (1...min(30, candidates.count)).contains(selectedRank), failed.count <= 1_296,
                  objectID.map({ $0 > 0 && options.storeModel && selectedRank == 1 }) ?? true,
                  destinations.count <= Output.allCases.count, Set(destinations.map(\.output)).count == destinations.count,
                  destinations.allSatisfy({ !$0.name.isEmpty && (!$0.output.needsForecast || options.horizon > 0)
                      && (!$0.output.needsTransformation || boxCox != nil) }),
                  model.options.orders == selected.orders, model.options.withConstant == selected.constant,
                  model.options.horizon == options.horizon, model.options.confidence == options.confidence,
                  candidates.allSatisfy({ $0.orders.isValid(constant: $0.constant, automatic: true)
                      && [$0.aic, $0.bic, $0.logLikelihood].allSatisfy(\.isFinite) && ($0.aicc?.isFinite ?? true) }),
                  iterationLimitedCandidates.map({ $0.count <= 1_296 - candidates.count && $0.allSatisfy { candidate in
                      candidate.converged == false && candidate.orders.isValid(constant: candidate.constant, automatic: true)
                          && [candidate.aic, candidate.bic, candidate.logLikelihood].allSatisfy(\.isFinite)
                          && (candidate.aicc?.isFinite ?? true)
                  } }) ?? true,
                  (boxCox != nil) == (options.transformation != nil) else {
                throw SigmaError.invalid("Повреждён отчёт подбора ARIMA.")
            }
            if let boxCox {
                guard (-5...5).contains(boxCox.lambda), boxCox.optimal.map({ (-5...5).contains($0) }) ?? true,
                      [boxCox.actual, boxCox.fits].allSatisfy({ $0.count == n && $0.allSatisfy { $0?.isFinite ?? true } }),
                      boxCox.forecasts.count == model.forecasts.count, zip(boxCox.forecasts, model.forecasts).allSatisfy({ pair in
                          pair.0.period == pair.1.period && [pair.0.value, pair.0.lower, pair.0.upper].allSatisfy { $0?.isFinite ?? true }
                      }) else { throw SigmaError.invalid("Повреждено преобразование Бокса — Кокса.") }
            }
        }
    }

    public struct Outcome: Sendable {
        public var selection: Result
        public let model: ARIMA.Result

        public init(selection: Result, model: ARIMA.Result) {
            self.selection = selection
            self.model = model
        }

        public func output(_ output: Output, rows: Int? = nil) -> Column {
            let values: [Double?]
            switch output {
            case .fits: values = model.fits
            case .residuals: values = model.residuals
            case .standardized: values = ARIMA.arimaStandardized(model.residuals, ms: model.ms)
            case .coefficients: values = model.coefficients.map(\.value)
            case .forecast: values = model.forecasts.map(\.value)
            case .standardErrors: values = (model.forecastStandardErrors ?? []).map(Optional.some)
            case .lower: values = model.forecasts.map(\.lower)
            case .upper: values = model.forecasts.map(\.upper)
            case .transformed: values = model.actual
            case .originalFits: values = selection.boxCox?.fits ?? []
            case .originalForecast: values = selection.boxCox?.forecasts.map(\.value) ?? []
            case .originalLower: values = selection.boxCox?.forecasts.map(\.lower) ?? []
            case .originalUpper: values = selection.boxCox?.forecasts.map(\.upper) ?? []
            }
            let cells = values.map { $0.map(Cell.number) ?? .missing }
                + Array(repeating: Cell.missing, count: max(0, (rows ?? 0) - values.count))
            return Column(id: output.rawValue, name: output.label, kind: .numeric, values: cells, storedRowCount: values.count)
        }

        public func alternativeColumns(_ destinations: [Destination], in sheet: Worksheet) -> [Column] {
            let rows = destinations.map { output($0.output).values.count }.max() ?? 0
            var names = Set(sheet.columns.map(\.name))
            return destinations.map { destination in
                var index = 1
                while names.contains("\(destination.name)_\(index)") { index += 1 }
                let name = "\(destination.name)_\(index)"
                names.insert(name)
                var column = output(destination.output, rows: rows)
                column.name = name
                return column
            }
        }

        var reportTitle: String { selection.selectedRank == 1 ? AutomaticARIMA.title : "Альтернативная модель ARIMA" }

        var reportMetrics: [AnalysisMetric] {
            let best = selection.selected
            guard selection.options.tables.contains(.summary) else { return [] }
            var metrics = [AnalysisMetric("Степени свободы", Double(model.df)), AnalysisMetric("SS остатков", model.ss),
                           AnalysisMetric("MS остатков", model.ms), AnalysisMetric("MSD", model.ss / Double(model.df + model.coefficients.count)),
                           AnalysisMetric("LogLikelihood", best.logLikelihood), AnalysisMetric("AIC", best.aic), AnalysisMetric("BIC", best.bic)]
            if let aicc = best.aicc { metrics.append(AnalysisMetric("AICc", aicc)) }
            return metrics
        }

        var reportParameters: [String] {
            let best = selection.selected
            var parameters = [best.orders.name, best.constant ? "С константой" : "Без константы"]
            if best.converged == false { parameters.append("Подгонка остановилась до выполнения критерия сходимости.") }
            return parameters
        }

        public func report(in sheet: Worksheet, sourceColumn: String? = nil,
                           auxiliaryColumns: [String] = [], command: String? = nil) -> AnalysisRun {
            var report = AnalysisRun(title: reportTitle, worksheet: sheet.name, worksheetID: sheet.id,
                                     worksheetRevision: sheet.dataRevision, inputs: [model.variable], parameters: reportParameters,
                                     metrics: reportMetrics, arima: model, automaticARIMA: selection)
            report.minitabSourceColumns = model.reportSourceColumns(in: sheet, sourceColumn: sourceColumn,
                                                                   auxiliaryColumns: auxiliaryColumns)
            report.minitabCommandLines = command?.components(separatedBy: .newlines)
            return report
        }
    }

    public static func search(_ column: Column, options: Options, residualPlots: Set<MovingAverage.ResidualPlot> = [],
                              residualVariables: [Column] = [], cancellation: () throws -> Void = {}) throws -> Outcome {
        let actual = column.sampleNumbers
        guard column.kind == .numeric, actual.count <= WorkbookReading.maxCells,
              let first = actual.firstIndex(where: { $0 != nil }), let last = actual.lastIndex(where: { $0 != nil }) else {
            throw SigmaError.invalid("Выберите числовой ряд для подбора ARIMA.")
        }
        let input = actual[first...last].compactMap { $0 }
        guard input.count == last - first + 1, input.allSatisfy(\.isFinite), options.isValid(count: input.count) else {
            throw SigmaError.invalid("Проверьте порядки, длину сезона и пропуски внутри ряда.")
        }
        let transformed = try transform(input, options: options, cancellation: cancellation)
        let values = Array(repeating: nil as Double?, count: first) + transformed.values.map(Optional.some)
            + Array(repeating: nil as Double?, count: actual.count - last - 1)
        let series = Column(id: column.id, name: column.name, kind: .numeric,
                            values: values.map { $0.map(Cell.number) ?? .missing }, storedRowCount: actual.count)
        let seasonalAr = options.season?.ar ?? .init(0, 0)
        let seasonalMa = options.season?.ma ?? .init(0, 0)
        let template = ARIMA.Orders(difference: options.difference, seasonalDifference: options.season?.difference ?? 0,
                                    period: options.season?.period ?? 0)
        let includeConstant = options.constant && template.difference + template.seasonalDifference <= 1
        guard template.seasonalDifference * template.period + template.difference < transformed.values.count - 2 else {
            throw SigmaError.invalid("После разностей осталось слишком мало наблюдений.")
        }
        let stationary = try ARIMA.difference(transformed.values, polynomial: ARIMA.differencePolynomial(template), cancellation: cancellation)
        var candidates: [Candidate] = [], failed: [ARIMA.Orders] = []
        for p in options.ar.values {
            for q in options.ma.values {
                for seasonalP in seasonalAr.values {
                    for seasonalQ in seasonalMa.values {
                        try cancellation()
                        var orders = template
                        orders.ar = p; orders.ma = q; orders.seasonalAR = seasonalP; orders.seasonalMA = seasonalQ
                        guard orders.count > 0 || orders.isRandomWalk, orders.count + (includeConstant ? 1 : 0) <= 10 else { continue }
                        if let fit = try score(stationary, orders: orders, constant: includeConstant, cancellation: cancellation)
                            ?? (includeConstant ? score(stationary, orders: orders, constant: false, cancellation: cancellation) : nil) {
                            candidates.append(fit)
                        } else { failed.append(orders) }
                    }
                }
            }
        }
        let ranked = candidates.enumerated().sorted { a, b in
            let first = a.element.score(options.criterion) ?? .infinity
            let second = b.element.score(options.criterion) ?? .infinity
            return first == second ? a.offset < b.offset : first < second
        }.map(\.element)
        let converged = ranked.filter { $0.converged != false }
        let ordered = converged.isEmpty ? ranked : converged
        let limited = converged.isEmpty ? [] : ranked.filter { $0.converged == false }
        guard let best = ordered.first, best.score(options.criterion) != nil else {
            throw SigmaError.invalid("Не удалось подобрать модель ARIMA для выбранных порядков и критерия.")
        }
        let model = try fitModel(series, candidate: best, options: options, residualPlots: residualPlots,
                                 residualVariables: residualVariables, cancellation: cancellation)
        let box = zipOriginal(actual, model: model, lambda: transformed.lambda, optimal: transformed.optimal)
        let result = Result(options: options, candidates: ordered, failed: failed,
                            iterationLimitedCandidates: limited.isEmpty ? nil : limited, selectedRank: 1,
                            observations: input.count, boxCox: box)
        try result.validate(model: model)
        return Outcome(selection: result, model: model)
    }

    public static func select(rank: Int, result: Result, model: ARIMA.Result,
                              cancellation: () throws -> Void = {}) throws -> Outcome {
        guard result.options.storeModel, (2...30).contains(rank), rank <= result.candidates.count else {
            throw SigmaError.invalid("Выберите сохранённую модель из строк 2–30 таблицы подбора.")
        }
        let column = Column(id: "C1", name: model.variable, kind: .numeric,
                            values: model.actual.map { $0.map(Cell.number) ?? .missing }, storedRowCount: model.actual.count)
        let diag = model.diagnostics
        var plots: Set<MovingAverage.ResidualPlot> = []
        if diag?.histogram != nil { plots.insert(.histogram) }
        if diag?.normal != nil { plots.insert(.normal) }
        if diag?.showFits == true { plots.insert(.fits) }
        if diag?.showOrder == true { plots.insert(.order) }
        let variables = diag?.variables.map { variable in
            Column(id: variable.id, name: variable.name, kind: .numeric,
                   values: variable.values.map { $0.map(Cell.number) ?? .missing })
        } ?? []
        let chosen = try fitModel(column, candidate: result.candidates[rank - 1], options: result.options,
                                   residualPlots: plots, residualVariables: variables, cancellation: cancellation)
        let box = zipOriginal(result.boxCox?.actual ?? [], model: chosen, lambda: result.boxCox?.lambda,
                              optimal: result.boxCox?.optimal)
        let selection = Result(options: result.options, candidates: result.candidates, failed: result.failed,
                               iterationLimitedCandidates: result.iterationLimitedCandidates,
                               selectedRank: rank, observations: result.observations, boxCox: box)
        try selection.validate(model: chosen)
        return Outcome(selection: selection, model: chosen)
    }

    private static func score(_ series: [Double], orders: ARIMA.Orders, constant: Bool,
                              cancellation: () throws -> Void) throws -> Candidate? {
        let k = Double(orders.count + 1 + (constant ? 1 : 0)), n = Double(series.count)
        guard orders.isValid(constant: constant, automatic: true), n >= 3, n >= k else { return nil }
        var options = ARIMA.Options(orders: orders)
        options.constant = constant
        options.automatic = true
        do {
            let fit = try ARIMA.estimate(series[...], options: options, inference: false, cancellation: cancellation)
            // The vendor retains a finite parameter vector at the iteration limit.
            guard fit.converged || (!constant && fit.iterations.count > 1) else { return nil }
            let likelihood = try ARIMA.logLikelihood(series, fit: fit, orders: orders, cancellation: cancellation)
            let aic = -2 * likelihood + 2 * k
            let aicc = n > k + 1 ? aic + 2 * k * (k + 1) / (n - k - 1) : nil
            return Candidate(orders: orders, constant: constant, logLikelihood: likelihood, aic: aic, aicc: aicc,
                             bic: -2 * likelihood + k * log(n), converged: fit.converged)
        } catch is SigmaError {
            try cancellation()
            return nil
        }
    }

    private static func fitModel(_ column: Column, candidate: Candidate, options: Options,
                                 residualPlots: Set<MovingAverage.ResidualPlot>, residualVariables: [Column],
                                 cancellation: () throws -> Void) throws -> ARIMA.Result {
        var model = ARIMA.Options(orders: candidate.orders)
        model.automatic = true
        model.constant = candidate.constant
        model.horizon = options.horizon
        if let origin = options.origin, let first = column.sampleNumbers.firstIndex(where: { $0 != nil }) {
            model.origin = first + origin
        }
        model.confidence = options.confidence
        model.brief = (options.tables.contains(.backcast) || options.tables.contains(.backcastResiduals)) ? 4
            : options.tables.contains(.correlations) ? 3 : options.tables.contains(.iterations) ? 2 : 1
        model.showPlot = options.showPlot
        model.showACF = options.showACF
        model.showPACF = options.showPACF
        model.timeAxis = options.timeAxis
        model.standardizedDiagnostics = options.standardizedResiduals
        return try ARIMA.fit(column, options: model, residualPlots: residualPlots,
                              residualVariables: residualVariables, cancellation: cancellation)
    }

    private static func transform(_ values: [Double], options: Options, cancellation: () throws -> Void)
        throws -> (values: [Double], lambda: Double?, optimal: Double?) {
        guard let transformation = options.transformation else { return (values, nil, nil) }
        guard values.allSatisfy({ $0 > 0 }) else {
            throw SigmaError.invalid("Для преобразования Бокса — Кокса нужны положительные наблюдения.")
        }
        let lambda: Double, optimal: Double?
        switch transformation {
        case .fixed(let value): lambda = value; optimal = nil
        case .optimal(let lower, let upper):
            let estimate = try TimeSeriesBoxCox.optimal(values.map(Optional.some), period: options.season?.period ?? 2,
                                                         lower: lower, upper: upper, cancellation: cancellation).estimate
            optimal = estimate
            lambda = TimeSeriesBoxCox.rounded(estimate)
        }
        let result = values.map { TimeSeriesBoxCox.transforms($0, lambda: lambda) }
        guard result.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        return (result, lambda, optimal)
    }

    private static func zipOriginal(_ actual: [Double?], model: ARIMA.Result, lambda: Double?, optimal: Double?) -> BoxCox? {
        guard let lambda else { return nil }
        let fits = model.fits.map { $0.flatMap { TimeSeriesBoxCox.inverse($0, lambda: lambda) } }
        let forecasts = zip(model.forecasts, model.forecastStandardErrors ?? []).map { point, standardError in
            OriginalForecast(period: point.period,
                             value: TimeSeriesBoxCox.inverse(point.value, lambda: lambda, variance: standardError * standardError),
                             lower: TimeSeriesBoxCox.inverse(point.lower, lambda: lambda),
                             upper: TimeSeriesBoxCox.inverse(point.upper, lambda: lambda))
        }
        return BoxCox(lambda: lambda, optimal: optimal, actual: actual, fits: fits, forecasts: forecasts)
    }
}
