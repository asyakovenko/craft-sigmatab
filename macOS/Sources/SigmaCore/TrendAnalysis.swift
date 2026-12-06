import Foundation

public enum TrendAnalysis {
    public enum Model: String, CaseIterable, Codable, Sendable {
        case linear, quadratic, growth, sCurve

        public var label: String {
            switch self {
            case .linear: "Линейный"
            case .quadratic: "Квадратичный"
            case .growth: "Экспоненциальный"
            case .sCurve: "S-кривая Перла — Рида"
            }
        }

        public var coefficientCount: Int { self == .linear || self == .growth ? 2 : 3 }
    }

    public enum Output: String, CaseIterable, Sendable {
        case fits = "FITS", residuals = "RESIDUALS", forecast = "FSTORE"

        public var label: String {
            switch self {
            case .fits: "Значения тренда"
            case .residuals: "Остатки тренда"
            case .forecast: "Прогноз тренда"
            }
        }
    }

    public struct Options: Codable, Equatable, Sendable {
        public var model: Model = .linear
        public var horizon = 0
        public var origin: Int?
        public var title = "Анализ тренда"
        public var priors: [Double]?
        public var weights: [Double]?
        public var timeAxis = TimeSeriesAxis.Settings()
        public var showPlot = true
        public var showValues = false
        public init() {}
    }

    public struct Accuracy: Codable, Equatable, Sendable {
        public let mape: Double?
        public let mad: Double
        public let msd: Double

        var isValid: Bool { [mape, mad, msd].allSatisfy { $0.map { $0.isFinite && $0 >= 0 } ?? true } }
    }

    public struct Curve: Codable, Equatable, Sendable {
        public let coefficients: [Double]
        public let numerator: Double
        public let values: [Double]
        public let accuracy: Accuracy
    }

    public struct Forecast: Codable, Equatable, Identifiable, Sendable {
        public let period: Int
        public let value: Double
        public var id: Int { period }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let variable: String
        public let options: Options
        public let actual: [Double?]
        public let current: Curve
        public let previous: Curve?
        public let blended: Curve?
        public let residuals: [Double?]
        public let forecasts: [Forecast]
        public let diagnostics: MovingAverage.Diagnostics?

        public func output(_ choice: Output, rows: Int? = nil) -> Column {
            let values: [Double?]
            switch choice {
            case .fits: values = current.values.map(Optional.some)
            case .residuals: values = residuals
            case .forecast: values = forecasts.map { $0.value }
            }
            let cells = values.map { $0.map(Cell.number) ?? .missing }
                + Array(repeating: Cell.missing, count: max(0, (rows ?? 0) - values.count))
            return Column(id: choice.rawValue, name: choice.label, kind: .numeric,
                          values: cells, storedRowCount: values.count)
        }

        var reportMetrics: [AnalysisMetric] {
            var metrics = [AnalysisMetric("Периоды", Double(actual.count)),
                           AnalysisMetric("Пропуски", Double(actual.count(where: { $0 == nil })))]
            if let mape = current.accuracy.mape { metrics.append(AnalysisMetric("MAPE (%)", mape)) }
            metrics += [AnalysisMetric("MAD", current.accuracy.mad), AnalysisMetric("MSD", current.accuracy.msd)]
            return metrics
        }

        public func report(in sheet: Worksheet, sourceColumn: String? = nil,
                           residualColumns: [String] = [], command: String? = nil) -> AnalysisRun {
            var report = AnalysisRun(title: options.title, worksheet: sheet.name, worksheetID: sheet.id,
                                     worksheetRevision: sheet.dataRevision, inputs: [variable],
                                     parameters: [options.model.label], metrics: reportMetrics, trendAnalysis: self)
            if let sourceColumn {
                report.minitabSourceColumns = options.timeAxis.reportColumns(series: sourceColumn, residuals: residualColumns)
            }
            report.minitabCommandLines = command?.components(separatedBy: .newlines)
            return report
        }

        func validate() throws {
            let n = actual.count, origin = options.origin ?? n
            let width = options.model.coefficientCount
            guard (width...WorkbookReading.maxCells).contains(n), (width...n).contains(origin),
                  options.horizon == forecasts.count, forecasts.count <= WorkbookReading.maxCells - origin,
                  options.origin == nil || !forecasts.isEmpty,
                  options.timeAxis.isValid(observations: n, through: max(n, origin + forecasts.count)),
                  options.priors == nil || (options.priors?.count == width && options.priors?.allSatisfy(\.isFinite) == true),
                  options.weights == nil || (options.priors != nil && options.weights?.count == width
                    && options.weights?.allSatisfy((0...1).contains) == true),
                  (options.priors != nil) == (previous != nil), (previous != nil) == (blended != nil),
                  [current, previous, blended].compactMap({ $0 }).allSatisfy({
                      $0.coefficients.count == width && $0.coefficients.allSatisfy(\.isFinite)
                          && $0.numerator.isFinite && $0.numerator > 0 && $0.values.count == n
                          && $0.values.allSatisfy(\.isFinite) && $0.accuracy.isValid
                  }),
                  residuals.count == n, [actual, residuals].allSatisfy({ $0.allSatisfy { $0?.isFinite ?? true } }),
                  forecasts.enumerated().allSatisfy({ $0.element.period == origin + $0.offset + 1 && $0.element.value.isFinite }),
                  diagnostics?.isValid(rowCount: n) ?? true else {
                throw SigmaError.invalid("Повреждён отчёт анализа тренда.")
            }
        }
    }

    public static func fit(_ column: Column, options: Options, residualPlots: Set<MovingAverage.ResidualPlot> = [],
                           residualVariables: [Column] = [], cancellation: () throws -> Void = {}) throws -> Result {
        guard column.kind == .numeric else { throw SigmaError.invalid("Выберите числовой временной ряд.") }
        let actual = column.sampleNumbers
        let n = actual.count
        let width = options.model.coefficientCount
        let origin = options.origin ?? n
        guard n >= width, n <= WorkbookReading.maxCells, (width...n).contains(origin),
              (0...(WorkbookReading.maxCells - origin)).contains(options.horizon),
              options.origin == nil || options.horizon > 0 else {
            throw SigmaError.invalid("Проверьте длину ряда, начало и число периодов прогноза.")
        }
        guard options.timeAxis.isValid(observations: n, through: max(n, origin + options.horizon)) else {
            throw SigmaError.invalid("Проверьте шкалу времени.")
        }
        if let priors = options.priors {
            guard priors.count == width, priors.allSatisfy(\.isFinite) else {
                throw SigmaError.invalid("Введите \(width) коэффициента предыдущей модели.")
            }
        }
        if let weights = options.weights {
            guard options.priors != nil, weights.count == width, weights.allSatisfy((0...1).contains) else {
                throw SigmaError.invalid("Введите по одному весу от 0 до 1 на каждый предыдущий коэффициент.")
            }
        }

        let data = try observations(actual, through: n, cancellation: cancellation)
        let model = try estimate(options.model, data: data, cancellation: cancellation)
        func curve(_ equation: Equation) throws -> Curve {
            let values = try (1...n).map { time in
                if time % 4_096 == 0 { try cancellation() }
                return try equation.value(at: time)
            }
            let errors = data.map { observation in abs(observation.y - values[observation.t - 1]) }
            let mad = errors.reduce(0) { $0 + $1 / Double(errors.count) }
            let msd = errors.reduce(0) { $0 + ($1 / Double(errors.count)) * $1 }
            let percentages = zip(data, errors).compactMap { $0.y == 0 ? nil : $1 / abs($0.y) }
            let mape = percentages.isEmpty ? nil : percentages.reduce(0) { $0 + $1 / Double(percentages.count) } * 100
            let accuracy = Accuracy(mape: mape, mad: mad, msd: msd)
            guard accuracy.isValid else { throw Statistics.rangeError }
            return Curve(coefficients: equation.coefficients, numerator: equation.numerator, values: values, accuracy: accuracy)
        }

        let current = try curve(model)
        var previous: Curve?, blended: Curve?
        if let priors = options.priors {
            let weights = options.weights ?? Array(repeating: 0.2, count: width)
            let combined = zip(zip(model.coefficients, priors), weights).map { $0.0 * $1 + $0.1 * (1 - $1) }
            previous = try curve(Equation(model: options.model, coefficients: priors, numerator: model.numerator))
            blended = try curve(Equation(model: options.model, coefficients: combined, numerator: model.numerator))
        }
        let forecastEquation = options.horizon > 0 && origin != n
            ? try estimate(options.model, data: observations(actual, through: origin, cancellation: cancellation), cancellation: cancellation)
            : model
        let forecasts = try (0..<options.horizon).map { offset in
            if offset % 4_096 == 0 { try cancellation() }
            let period = origin + offset + 1
            return Forecast(period: period, value: try forecastEquation.value(at: period))
        }
        let residuals = zip(actual, current.values).map { y, fitted in y.map { $0 - fitted } }
        let diagnostic = try MovingAverage.diagnostics(residuals, plots: residualPlots, variables: residualVariables,
                                                       cancellation: cancellation)
        let result = Result(variable: column.name, options: options, actual: actual, current: current, previous: previous,
                            blended: blended, residuals: residuals, forecasts: forecasts, diagnostics: diagnostic)
        try result.validate()
        return result
    }

    static func linearCoefficients(_ series: [Double?], cancellation: () throws -> Void) throws -> (intercept: Double, slope: Double) {
        let data = try observations(series, through: series.count, cancellation: cancellation)
        let coefficients = try estimate(.linear, data: data, cancellation: cancellation).coefficients
        return (coefficients[0], coefficients[1])
    }

    private typealias Observation = (t: Int, y: Double)

    private static func observations(_ actual: [Double?], through limit: Int,
                                     cancellation: () throws -> Void) throws -> [Observation] {
        try actual.prefix(limit).enumerated().compactMap { row, value in
            if row % 4_096 == 0 { try cancellation() }
            guard let value else { return nil }
            guard value.isFinite else { throw Statistics.rangeError }
            return (row + 1, value)
        }
    }

    private struct Equation {
        let model: Model
        let coefficients: [Double]
        var numerator = 1.0

        func value(at period: Int) throws -> Double {
            let t = Double(period), p = coefficients
            let value: Double
            switch model {
            case .linear: value = p[0] + t * p[1]
            case .quadratic: value = p[0] + t * (p[1] + t * p[2])
            case .growth:
                guard p[0] > 0, p[1] > 0 else { throw SigmaError.invalid("Коэффициенты экспоненты должны быть положительными.") }
                value = exp(log(p[0]) + t * log(p[1]))
            case .sCurve:
                guard p[2] > 0 else { throw SigmaError.invalid("Основание степени S-кривой должно быть положительным.") }
                let exponential = p[1] == 0 ? 0 : copysign(exp(log(abs(p[1])) + t * log(p[2])), p[1])
                let denominator = p[0] + exponential
                guard denominator > 0 else { throw SigmaError.invalid("В выбранном диапазоне S-кривая имеет разрыв.") }
                value = numerator / denominator
            }
            guard value.isFinite else { throw Statistics.rangeError }
            return value
        }
    }

    private static func estimate(_ model: Model, data: [Observation], cancellation: () throws -> Void) throws -> Equation {
        guard data.count >= model.coefficientCount, let first = data.first, let last = data.last else {
            throw SigmaError.invalid("Слишком мало наблюдений для выбранной модели тренда.")
        }
        if model == .growth || model == .sCurve {
            guard data.allSatisfy({ $0.y > 0 }) else {
                throw SigmaError.invalid("Для экспоненты и S-кривой нужны положительные наблюдения.")
            }
        }
        if model == .sCurve { return try fitSCurve(data, cancellation: cancellation) }

        let center = Double(first.t + last.t) / 2
        let span = Double(last.t - first.t) / 2
        let columns = model.coefficientCount
        let yScale = model == .growth ? 1 : (data.lazy.map { abs($0.y) }.max() ?? 0)
        if yScale == 0 { return Equation(model: model, coefficients: Array(repeating: 0, count: columns)) }
        var design = MixedMatrix(rows: data.count, columns: columns)
        var response = MixedMatrix(rows: data.count, columns: 1)
        for (row, observation) in data.enumerated() {
            if row % 4_096 == 0 { try cancellation() }
            let x = (Double(observation.t) - center) / span
            design[row, 0] = 1
            design[row, 1] = x
            if columns == 3 { design[row, 2] = x * x }
            response[row, 0] = model == .growth ? log(observation.y) : observation.y / yScale
        }
        guard let inverse = design.multiply(design, transpose: true).inversePositiveDefinite() else {
            throw SigmaError.invalid("Не удалось оценить коэффициенты тренда.")
        }
        let p = inverse.matrix.multiply(design.multiply(response, transpose: true)).values
        let ratio = center / span
        let quadratic = columns == 3 ? p[2] : 0
        let intercept = p[0] - ratio * (p[1] - ratio * quadratic)
        let slope = (p[1] - 2 * ratio * quadratic) / span
        var coefficients = model == .growth ? [exp(intercept), exp(slope)] : [intercept * yScale, slope * yScale]
        if columns == 3 { coefficients.append(quadratic / span / span * yScale) }
        guard coefficients.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        return Equation(model: model, coefficients: coefficients)
    }

    private static func fitSCurve(_ data: [Observation], cancellation: () throws -> Void) throws -> Equation {
        let first = data[0].t, last = data[data.count - 1].t
        let width = (last - first + 1) / 3
        let failure = SigmaError.invalid("Для ряда не удалось оценить S-кривую.")
        guard width > 0 else { throw failure }
        // Three sums of reciprocal observations on equally spaced time blocks.
        // shortcut: trim up to two leading periods, confirm the placement on an uneven vendor fixture.
        let start = last - 3 * width + 1
        let minimum = data.lazy.map(\.y).min()!, maximum = data.lazy.map(\.y).max()!
        var blocks = [[Double]](repeating: [], count: 3)
        var sums = [0.0, 0.0, 0.0]
        for (row, observation) in data.enumerated() where observation.t >= start {
            if row % 4_096 == 0 { try cancellation() }
            let offset = observation.t - start, block = offset / width
            blocks[block].append(Double(offset) / Double(width))
            sums[block] += minimum / observation.y
        }
        guard blocks.allSatisfy({ !$0.isEmpty }) else { throw failure }
        let means = zip(sums, blocks).map { $0 / Double($1.count) }
        let firstDifference = means[1] - means[0], secondDifference = means[2] - means[1]
        let target = secondDifference / firstDifference
        guard target.isFinite, target > 0 else { throw failure }

        func exponentialTerms(_ rate: Double) throws -> [Double] {
            try blocks.map { values in
                var sum = 0.0
                for (index, x) in values.enumerated() {
                    if index % 4_096 == 0 { try cancellation() }
                    sum += rate == 0 ? x : expm1(rate * x) / rate
                }
                return sum / Double(values.count)
            }
        }

        let rate: Double
        if blocks.allSatisfy({ $0.count == width }) {
            rate = log(target)
        } else {
            // Missing values preserve the time index. The ratio of the two
            // exponential differences increases with rate on disjoint blocks.
            var lower = -64.0, upper = 64.0
            for _ in 0..<60 {
                let trial = (lower + upper) / 2
                let terms = try exponentialTerms(trial)
                let ratio = (terms[2] - terms[1]) / (terms[1] - terms[0])
                if ratio < target { lower = trial } else { upper = trial }
            }
            rate = (lower + upper) / 2
        }
        let terms = try exponentialTerms(rate)
        let delta = (terms[1] - terms[0]) * rate
        let b = firstDifference / delta
        let a = means[0] - b * (1 + terms[0] * rate)
        guard a.isFinite, b.isFinite, b != 0 else { throw failure }
        let logBase = rate / Double(width)
        let numerator = pow(10, floor(log10(maximum)) + 1)
        let amount = numerator / minimum
        let coefficients = [a * amount, b * exp(-logBase * Double(start)) * amount, exp(logBase)]
        guard numerator > 0, numerator.isFinite, coefficients.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        return Equation(model: .sCurve, coefficients: coefficients, numerator: numerator)
    }
}
