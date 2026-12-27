import Foundation

public enum ParametricGrowth {
    public static let title = "Параметрическая кривая роста"
    public typealias Estimate = RepairableGrowth.Estimate
    public typealias Input = RepairableGrowth.Input

    public enum Method: String, Codable, CaseIterable, Sendable {
        case maximumLikelihood = "Максимальное правдоподобие"
        case conditional = "Условное максимальное правдоподобие"
        case leastSquares = "Наименьшие квадраты"
    }

    public enum Storage: String, CaseIterable, Sendable {
        case parameters = "PARAMETERS"
        case parameterErrors = "SSEPARAMETERS"
        case parameterLimits = "CLPARAMETERS"
        case cumulative = "MCF"
        case cumulativeLimits = "CLMCF"
        case rate = "ROCOF"
        case rateLimits = "CLROCOF"

        var isLimit: Bool { self == .parameterLimits || self == .cumulativeLimits || self == .rateLimits }
        var isRate: Bool { self == .rate || self == .rateLimits }
        var isParameter: Bool { self == .parameters || self == .parameterErrors || self == .parameterLimits }
    }

    public struct Options: Codable, Equatable, Sendable {
        public var data = RepairableGrowth.Options()
        public var method = Method.maximumLikelihood
        public var fixedShape: Double?
        public var starts: [Double] = []
        public var iterations = 20
        public var showSteps = false
        public var duanePlot = true
        public var tttPlot = true
        public var bySystem = false

        public init() {}

        var valid: Bool {
            data.valid && (1...10_000).contains(iterations) && starts.count <= 50
                && starts.allSatisfy { $0.isFinite && $0 > 0 }
                && (fixedShape.map { $0 > 0 && $0.isFinite } ?? true)
                && (method != .conditional || fixedShape == nil)
                && (starts.isEmpty || (method == .maximumLikelihood && fixedShape == nil))
        }

        var alpha: Double { (1 - data.confidence) / (data.side == .twoSided ? 2 : 1) }
        var critical: Double { -Statistics.normalQuantile(alpha) }
    }

    public struct Step: Codable, Equatable, Sendable {
        public let shape: Double
        public let scale: Double
        public let logLikelihood: Double
    }

    public struct Test: Codable, Equatable, Sendable {
        public let name: String
        public let statistic: Double
        public let degrees: Int?
        public let p: Double

        var valid: Bool { statistic.isFinite && (0...1).contains(p) && (degrees.map { $0 > 0 } ?? true) }
    }

    public struct PlotPoint: Codable, Equatable, Sendable {
        public let x: Double
        public let y: Double

        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    public struct Prediction: Equatable, Sendable {
        public let cumulative: Estimate
        public let rate: Estimate?
    }

    fileprivate struct Covariance: Codable, Equatable, Sendable {
        let shape: Double
        let cross: Double
        let rate: Double

        func error(shape first: Double, rate second: Double) -> Double {
            sqrt(max(0, first * first * shape + 2 * first * second * cross + second * second * rate))
        }

        var valid: Bool { shape.isFinite && shape >= 0 && cross.isFinite && rate.isFinite && rate >= 0 }
    }

    public struct Model: Codable, Equatable, Sendable {
        public let shape: Estimate
        public let scale: Estimate
        public let steps: [Step]
        fileprivate let anchor: Double
        fileprivate let logRate: Double
        fileprivate let covariance: Covariance?

        public func prediction(at time: Double, options: Options) -> Prediction? {
            prediction(at: time, critical: options.critical, side: options.data.side)
        }

        func prediction(at time: Double, critical: Double, side: ReliabilityDistributionID.ConfidenceSide) -> Prediction? {
            guard time.isFinite, time >= 0 else { return nil }
            let beta = shape.value
            if time == 0 {
                let zero = estimate(0, relativeError: covariance.map { _ in 0 }, critical: critical, side: side)
                guard beta >= 1 else { return Prediction(cumulative: zero, rate: nil) }
                let rate = beta == 1 ? exp(logRate - anchor) : 0
                let error = beta == 1 && covariance?.shape == 0 ? covariance.map { sqrt($0.rate) } : nil
                return Prediction(cumulative: zero, rate: estimate(rate, relativeError: error, critical: critical, side: side))
            }
            let x = log(time) - anchor
            let logMean = logRate + beta * x
            let mean = exp(logMean), rate = exp(log(beta) + logMean - log(time))
            guard mean.isFinite, rate.isFinite else { return nil }
            let cumulative = estimate(mean, relativeError: covariance?.error(shape: x, rate: 1), critical: critical, side: side)
            let intensity = estimate(rate, relativeError: covariance?.error(shape: x + 1 / beta, rate: 1), critical: critical, side: side)
            guard cumulative.valid, intensity.valid else { return nil }
            return Prediction(cumulative: cumulative, rate: intensity)
        }

        var valid: Bool {
            shape.valid && shape.value > 0 && scale.valid && scale.value > 0 && anchor.isFinite && logRate.isFinite
                && (covariance?.valid ?? true)
                && steps.allSatisfy { $0.shape > 0 && $0.shape.isFinite && $0.scale > 0 && $0.scale.isFinite && $0.logLikelihood.isFinite }
        }
    }

    public struct Unit: Codable, Equatable, Sendable {
        public let name: String
        public let horizon: Double
        public let failures: Int
        public let timeTruncated: Bool
        public let model: Model?
        public let empirical: [PlotPoint]
        public let ttt: [PlotPoint]
    }

    public struct Curve: Codable, Equatable, Sendable {
        public let name: String
        public let model: Model
        public let units: [Unit]
        public let intervals: Bool
        public let omittedRows: Int
        public let events: [RepairableGrowth.Event]
        public let tests: [Test]
        public let empirical: [PlotPoint]
        public let ttt: [PlotPoint]
        let timesForStorage: [Double?]
    }

    public struct Result: Codable, Equatable, Sendable {
        public let options: Options
        public let inputs: [String]
        public let curves: [Curve]
        public let comparisons: [Test]

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                        inputs: inputs, metrics: [], parametricGrowth: self)
        }

        public func columns(for output: Storage, cancellation: () throws -> Void = {}) throws -> [Column] {
            let critical = options.critical, side = options.data.side
            let boundsCount = output.isLimit && side == .twoSided ? 2 : 1
            let longest = output.isParameter ? 2 : curves.map { $0.timesForStorage.count }.max() ?? 0
            guard longest <= WorkbookReading.maxCells / max(1, curves.count * boundsCount) else { throw Statistics.rangeError }
            var columns: [Column] = []
            for (index, curve) in curves.enumerated() {
                let estimates: [Estimate?]
                if output.isParameter {
                    estimates = [curve.model.shape, curve.model.scale]
                } else {
                    estimates = try curve.timesForStorage.enumerated().map { row, time in
                        if row.isMultiple(of: 256) { try cancellation() }
                        guard let time, let fit = curve.model.prediction(at: time, critical: critical, side: side) else { return nil }
                        return output.isRate ? fit.rate : fit.cumulative
                    }
                }
                var series: [[Double?]] = []
                if output.isLimit {
                    if side != .upper { series.append(estimates.map { $0?.lower }) }
                    if side != .lower { series.append(estimates.map { $0?.upper }) }
                } else if output == .parameterErrors {
                    series.append(estimates.map { $0?.standardError })
                } else {
                    series.append(estimates.map { $0?.value })
                }
                for (bound, values) in series.enumerated() {
                    let suffix = index * boundsCount + bound + 1
                    columns.append(Column(id: "", name: output.rawValue + String(suffix), kind: .numeric,
                                          values: values.map { $0.map(Cell.number) ?? .missing }, storedRowCount: values.count))
                }
            }
            guard columns.allSatisfy({ $0.values.contains(where: { $0 != .missing }) }) else {
                throw SigmaError.invalid("Для \(output.rawValue) отсутствуют оценки.")
            }
            let rows = columns.map { $0.values.count }.max() ?? 0
            for index in columns.indices {
                columns[index].values += Array(repeating: .missing, count: rows - columns[index].values.count)
            }
            return columns
        }

        var exportTables: [MinitabProjectTable] {
            var tables = [MinitabProjectTable(section: title, title: "Параметры модели",
                                               headers: ["Выборка", "Параметр", "Оценка", "SE", "Нижняя граница", "Верхняя граница"],
                                               rows: curves.flatMap { curve in
                [[Cell.text(curve.name), .text("Форма")] + curve.model.shape.estimateCells,
                 [Cell.text(curve.name), .text("Масштаб")] + curve.model.scale.estimateCells]
            })]
            func tests(_ items: [Test], section: String) {
                guard !items.isEmpty else { return }
                tables.append(.init(section: section, title: "Критерии", headers: ["Критерий", "Статистика", "DF", "p"],
                                    rows: items.map { [.text($0.name), .number($0.statistic),
                                                       $0.degrees.map { .number(Double($0)) } ?? .missing, .number($0.p)] }))
            }
            for curve in curves {
                tables.append(.init(section: curve.name, title: "Системы", headers: ["Система", "Наработка", "Отказов", "Окончание"],
                                    rows: curve.units.map { [.text($0.name), .number($0.horizon), .number(Double($0.failures)),
                                                              .text($0.timeTruncated ? "По времени" : "По отказу")] }))
                tests(curve.tests, section: curve.name)
                if options.showSteps, !curve.model.steps.isEmpty {
                    tables.append(.init(section: curve.name, title: "Итерации", headers: ["Форма", "Масштаб", "LogLikelihood"],
                                        rows: curve.model.steps.map { [.number($0.shape), .number($0.scale), .number($0.logLikelihood)] }))
                }
            }
            tests(comparisons, section: "Сравнение кривых")
            return tables
        }

        func validate() throws {
            func points(_ values: [PlotPoint]) -> Bool {
                values.allSatisfy { $0.x >= 0 && $0.x.isFinite && $0.y >= 0 && $0.y.isFinite }
                    && zip(values, values.dropFirst()).allSatisfy { $0.x <= $1.x && $0.y <= $1.y }
            }
            guard options.valid, !inputs.isEmpty, (1...50).contains(curves.count), comparisons.allSatisfy(\.valid) else { throw invalid }
            for curve in curves {
                guard curve.model.valid, (1...WorkbookReading.maxCells).contains(curve.units.count),
                      (0...WorkbookReading.maxCells).contains(curve.omittedRows),
                      !curve.events.isEmpty, curve.events.count <= WorkbookReading.maxCells,
                      curve.events.allSatisfy({ $0.start >= 0 && $0.start.isFinite && $0.time >= $0.start
                          && $0.time.isFinite && $0.cost >= 0 && $0.cost.isFinite && (!$0.retired || $0.cost == 0) }),
                      curve.units.allSatisfy({ $0.horizon > 0 && $0.horizon.isFinite && $0.failures >= 0
                          && ($0.model?.valid ?? true) && points($0.empirical) && points($0.ttt) }),
                      curve.tests.allSatisfy(\.valid), points(curve.empirical), points(curve.ttt),
                      curve.timesForStorage.count <= WorkbookReading.maxCells,
                      curve.timesForStorage.allSatisfy({ $0.map { $0.isFinite && $0 >= 0 } ?? true }) else { throw invalid }
            }
        }
    }

    private typealias Row = RepairableGrowth.Row

    private struct History {
        let id: Cell
        let horizon: Double
        let stoppedOnFailure: Bool
        let rows: [Row]
        let failures: Int
        let conditionalCount: Int
        let logRatios: Double
    }

    private struct Profile {
        let value: Double
        let score: Double
        let derivative: Double
        let logRate: Double
    }

    public static func run(_ inputs: [Input], by group: Column? = nil, options: Options = .init(),
                           cancellation: () throws -> Void = {}) throws -> Result {
        guard options.valid, inputs.allSatisfy({ $0.systemsAtRisk == nil }),
              options.method != .conditional || inputs.allSatisfy({ $0.end == nil }),
              options.starts.isEmpty || options.starts.count == 1 || options.starts.count == inputs.count else { throw invalid }
        let (names, samples) = try RepairableGrowth.prepare(inputs, by: group, options: options.data, cancellation: cancellation)
        var curves: [Curve] = [], allHistories: [[History]] = [], normalized = 0
        for sample in samples {
            try cancellation()
            let rows = try RepairableGrowth.observations(sample, timeTruncated: options.data.timeTruncated,
                                                        requireExplicitRetirements: false)
            let histories = try histories(rows, intervals: sample.intervals, cancellation: cancellation)
            let initial = options.starts.isEmpty ? 1 : options.starts[options.starts.count == 1 ? 0 : sample.sourceIndex]
            let model = try fit(histories, intervals: sample.intervals, initial: initial, options: options, cancellation: cancellation)
            let units = try histories.map { history in
                try cancellation()
                let individual: Model?
                if options.bySystem && histories.count > 1 {
                    do { individual = try fit([history], intervals: sample.intervals, initial: initial, options: options, cancellation: cancellation) }
                    catch is SigmaError { individual = nil }
                } else { individual = nil }
                let plots = individual == nil ? nil : try plotData(history.rows, histories: [history], intervals: sample.intervals,
                                                                    cancellation: cancellation)
                return Unit(name: history.id.text, horizon: history.horizon, failures: history.failures,
                            timeTruncated: !history.stoppedOnFailure, model: individual,
                            empirical: plots?.empirical ?? [], ttt: plots?.ttt ?? [])
            }
            let plots = try plotData(rows, histories: histories, intervals: sample.intervals, cancellation: cancellation)
            var tests = try trend(histories, ratios: plots.ratios, intervals: sample.intervals)
            if options.method != .leastSquares, histories.count > 1 {
                let units = histories.map { [$0] }
                if let equal = try equality(units, intervals: sample.intervals, options: options) { tests.append(equal) }
            }
            let size = (rows.map(\.rowIndex).max() ?? -1) + 1
            guard size <= WorkbookReading.maxCells - normalized else { throw invalid }
            normalized += size
            var times = Array<Double?>(repeating: nil, count: size)
            for row in rows { times[row.rowIndex] = row.time }
            curves.append(Curve(name: sample.name, model: model, units: units, intervals: sample.intervals,
                                omittedRows: sample.omitted, events: rows.map(RepairableGrowth.event), tests: tests,
                                empirical: plots.empirical, ttt: plots.ttt, timesForStorage: times))
            allHistories.append(histories)
        }
        var comparisons: [Test] = []
        if curves.count > 1, Set(curves.map(\.intervals)).count == 1, options.method != .leastSquares,
           let equal = try equality(allHistories, intervals: curves[0].intervals, options: options) {
            comparisons = [equal]
        }
        let result = Result(options: options, inputs: names, curves: curves, comparisons: comparisons)
        try result.validate()
        return result
    }

    private static func histories(_ rows: [Row], intervals: Bool,
                                  cancellation: () throws -> Void) throws -> [History] {
        let systems = Dictionary(grouping: rows, by: \.system)
        var total = 0
        return try systems.keys.sorted(by: Cell.levelPrecedes).map { id in
            try cancellation()
            let rows = systems[id]!
            guard let horizon = rows.last?.time, horizon > 0 else { throw invalid }
            let stopped = !intervals && !rows.contains(where: \.retired)
            let events = rows.filter { !$0.retired }
            var number = 0, previous = 0.0, logRatios = 0.0
            for (i, row) in events.enumerated() {
                if i.isMultiple(of: 256) { try cancellation() }
                guard let frequency = Int(exactly: row.cost), frequency >= (intervals ? 0 : 1),
                      row.time > 0, !intervals || (row.start < row.time && row.start >= previous),
                      frequency <= WorkbookReading.maxCells - total else { throw invalid }
                number += frequency
                total += frequency
                previous = row.time
                logRatios += Double(frequency) * logRatio(horizon, row.time)
            }
            guard !stopped || number > 0 else { throw invalid }
            return History(id: id, horizon: horizon, stoppedOnFailure: stopped, rows: rows, failures: number,
                           conditionalCount: number - (stopped ? 1 : 0), logRatios: logRatios)
        }
    }

    private static func fit(_ histories: [History], intervals: Bool, initial: Double, options: Options,
                            cancellation: () throws -> Void) throws -> Model {
        let count = Double(histories.reduce(0) { $0 + $1.failures })
        guard count > 0, let maximum = histories.map(\.horizon).max() else { throw invalid }
        let anchor = log(maximum)
        let horizons = histories.map { log($0.horizon) - anchor }
        let failures = histories.flatMap(\.rows).filter { !$0.retired && $0.cost > 0 }
        let eventLogSum = failures.reduce(0.0) { $0 + $1.cost * (log($1.time) - anchor) }
        let intervalLogs = intervals ? failures.map {
            (log($0.time) - anchor, logRatio($0.time, $0.start), $0.cost)
        } : []
        let logCountFactorial = intervals ? failures.reduce(0) { $0 + lgamma($1.cost + 1) } : 0

        func profile(_ beta: Double) throws -> Profile {
            var denominator = 0.0, first = 0.0, second = 0.0
            for x in horizons {
                let w = exp(beta * x)
                denominator += w
                first += w * x
                second += w * x * x
            }
            let mean = first / denominator, variance = max(0, second / denominator - mean * mean)
            let logRate = log(count / denominator)
            var value = count * logRate - count - logCountFactorial, score = -count * mean, derivative = -count * variance
            if intervals {
                for (index, interval) in intervalLogs.enumerated() {
                    if index.isMultiple(of: 256) { try cancellation() }
                    let (end, width, frequency) = interval
                    let part = intervalTerms(beta, width: width)
                    value += frequency * (beta * end + part.logWidth)
                    score += frequency * (end + part.first)
                    derivative += frequency * part.second
                }
            } else {
                value += count * (log(beta) - anchor) + (beta - 1) * eventLogSum
                score += count / beta + eventLogSum
                derivative -= count / (beta * beta)
            }
            return Profile(value: value, score: score, derivative: derivative, logRate: logRate)
        }

        func scale(_ beta: Double, _ logRate: Double) -> Double { exp(anchor - logRate / beta) }
        var steps: [Step] = []
        let beta: Double, logRate: Double, covariance: Covariance?
        var conditionalShape: Estimate?
        switch options.method {
        case .maximumLikelihood:
            if let fixed = options.fixedShape {
                beta = fixed
                if options.showSteps {
                    let fit = try profile(beta)
                    steps.append(Step(shape: beta, scale: scale(beta, fit.logRate), logLikelihood: fit.value))
                }
            } else {
                var trial = initial, low = 0.0, high = Double.infinity, converged = false
                for _ in 0..<options.iterations {
                    try cancellation()
                    let current = try profile(trial)
                    if options.showSteps {
                        steps.append(Step(shape: trial, scale: scale(trial, current.logRate), logLikelihood: current.value))
                    }
                    if abs(current.score * trial) <= 1e-11 * count {
                        converged = true
                        break
                    }
                    if current.score > 0 { low = trial } else { high = trial }
                    let next = trial - current.score / current.derivative
                    if next.isFinite, next > low, next < high, next / trial <= 8, next / trial >= 0.125 {
                        trial = next
                    } else {
                        trial = high.isFinite ? low + (high - low) / 2 : trial * 2
                    }
                }
                guard converged else { throw SigmaError.invalid("Оценка формы не сошлась. Проверьте данные или увеличьте число итераций.") }
                beta = trial
            }
            logRate = try profile(beta).logRate
            covariance = try information(histories, beta: beta, anchor: anchor, logRate: logRate, intervals: intervals,
                                         fixed: options.fixedShape != nil, cancellation: cancellation)
        case .conditional:
            let m = Double(histories.reduce(0) { $0 + $1.conditionalCount })
            let sum = histories.reduce(0) { $0 + $1.logRatios }
            guard m > 0, sum > 0 else { throw invalid }
            beta = m / sum
            logRate = try profile(beta).logRate
            covariance = nil
            let lower = options.data.side == .upper ? nil : try ChiSquare.quantile(options.alpha, df: 2 * m) / (2 * sum)
            let upper = options.data.side == .lower ? nil : try ChiSquare.quantile(1 - options.alpha, df: 2 * m) / (2 * sum)
            let error = m > 2 ? m * beta / ((m - 1) * sqrt(m - 2)) : nil
            conditionalShape = Estimate(value: beta, standardError: error, lower: lower, upper: upper)
        case .leastSquares:
            let xy = histories.flatMap { history -> [(Double, Double, Double)] in
                var cumulative = 0.0
                return history.rows.compactMap { row in
                    guard !row.retired, row.cost > 0 else { return nil }
                    cumulative += row.cost
                    let x = log(row.time) - anchor
                    return (x, log(cumulative) - x, row.cost)
                }
            }
            let xMean = xy.reduce(0) { $0 + $1.0 * $1.2 } / count
            let yMean = xy.reduce(0) { $0 + $1.1 * $1.2 } / count
            if let fixed = options.fixedShape { beta = fixed }
            else {
                let variance = xy.reduce(0) { $0 + $1.2 * pow($1.0 - xMean, 2) }
                guard variance > 0 else { throw invalid }
                beta = 1 + xy.reduce(0) { $0 + $1.2 * ($1.0 - xMean) * ($1.1 - yMean) } / variance
            }
            logRate = yMean - (beta - 1) * xMean
            covariance = nil
        }
        guard beta > 0, beta.isFinite else { throw invalid }
        let critical = options.critical
        let shapeError = options.fixedShape == nil ? covariance.map { sqrt($0.shape) / beta } : nil
        let scaleError = covariance?.error(shape: logRate / (beta * beta), rate: -1 / beta)
        let shapeEstimate = conditionalShape ?? estimate(beta, relativeError: shapeError, critical: critical, side: options.data.side)
        let scaleEstimate = estimate(scale(beta, logRate), relativeError: scaleError, critical: critical, side: options.data.side)
        let model = Model(shape: shapeEstimate, scale: scaleEstimate, steps: steps, anchor: anchor, logRate: logRate, covariance: covariance)
        guard model.valid else { throw invalid }
        return model
    }

    private static func logRatio(_ end: Double, _ start: Double) -> Double {
        guard start > 0 else { return .infinity }
        let relative = (end - start) / start
        return relative.isFinite ? log1p(relative) : log(end) - log(start)
    }

    private static func intervalTerms(_ beta: Double, width: Double) -> (logWidth: Double, first: Double, second: Double) {
        guard width.isFinite else { return (0, 0, 0) }
        let z = beta * width, mass = -expm1(-z), other = exp(-z)
        let first = width * other / mass
        return (log(mass), first, -first * (width / mass))
    }

    private static func information(_ histories: [History], beta: Double, anchor: Double, logRate: Double,
                                    intervals: Bool, fixed: Bool, cancellation: () throws -> Void) throws -> Covariance {
        var curvature = 0.0, first = 0.0, second = 0.0, total = 0.0
        for history in histories {
            try cancellation()
            let logEnd = log(history.horizon) - anchor
            if intervals {
                // Include observation gaps as zero-count intervals in the exposure from zero to retirement.
                var previous = 0.0
                func add(_ start: Double, _ end: Double) {
                    guard end > start else { return }
                    let x = log(end) - anchor
                    let part = intervalTerms(beta, width: logRatio(end, start))
                    let expected = exp(logRate + beta * x + part.logWidth), slope = x + part.first
                    total += expected
                    first += expected * slope
                    second += expected * slope * slope
                }
                for row in history.rows where !row.retired {
                    add(previous, row.start)
                    add(row.start, row.time)
                    previous = row.time
                }
                add(previous, history.horizon)
            } else if history.stoppedOnFailure {
                let n = Double(history.failures)
                let (psi, trigamma) = gammaLogMoments(history.failures + 1)
                let mean = (psi - logRate) / beta
                total += n
                first += n * mean
                second += n * (mean * mean + trigamma / (beta * beta))
                curvature += n / (beta * beta)
            } else {
                let expected = exp(logRate + beta * logEnd)
                total += expected
                first += expected * logEnd
                second += expected * logEnd * logEnd
                curvature += expected / (beta * beta)
            }
        }
        guard total > 0, total.isFinite else { throw invalid }
        if fixed { return Covariance(shape: 0, cross: 0, rate: 1 / total) }
        let mean = first / total, marginal = curvature + second - first * mean
        guard marginal > 0, marginal.isFinite else { throw invalid }
        return Covariance(shape: 1 / marginal, cross: -mean / marginal, rate: 1 / total + mean * mean / marginal)
    }

    private static func gammaLogMoments(_ shape: Int) -> (Double, Double) {
        var x = Double(shape), mean = 0.0, variance = 0.0
        while x < 10 {
            mean -= 1 / x
            variance += 1 / (x * x)
            x += 1
        }
        let inv = 1 / x, sq = inv * inv
        mean += log(x) - inv / 2 - sq * (1.0 / 12 - sq * (1.0 / 120 - sq * (1.0 / 252 - sq / 240)))
        variance += inv + sq / 2 + inv * sq * (1.0 / 6 - sq * (1.0 / 30 - sq * (1.0 / 42 - sq / 30)))
        return (mean, variance)
    }

    private static func estimate(_ value: Double, relativeError: Double?, critical: Double,
                                 side: ReliabilityDistributionID.ConfidenceSide) -> Estimate {
        guard let relativeError else { return Estimate(value: value, standardError: nil, lower: nil, upper: nil) }
        let span = critical * relativeError
        return Estimate(value: value, standardError: value * relativeError,
                        lower: side == .upper ? nil : value * exp(-span),
                        upper: side == .lower ? nil : value * exp(span))
    }

    private struct PlotData {
        let empirical: [PlotPoint]
        let ttt: [PlotPoint]
        let ratios: [(time: Double, frequency: Int)]
    }

    private static func plotData(_ rows: [Row], histories: [History], intervals: Bool,
                                 cancellation: () throws -> Void) throws -> PlotData {
        let ends = histories.map(\.horizon).sorted()
        let unit = ends.last ?? 1
        let exposure = ends.reduce(0) { $0 + $1 / unit }
        let eventsAtTimes: [(time: Double, count: Int)]
        if intervals {
            var spread: [(Double, Int)] = []
            for row in rows where !row.retired && row.cost > 0 {
                try cancellation()
                for i in 0..<Int(row.cost) {
                    if i.isMultiple(of: 256) { try cancellation() }
                    let position = (Double(i) + 0.5) / row.cost
                    spread.append((row.start + position * (row.time - row.start), 1))
                }
            }
            eventsAtTimes = spread.sorted { $0.0 < $1.0 }
        } else {
            eventsAtTimes = rows.compactMap { $0.retired ? nil : ($0.time, Int($0.cost)) }
        }
        var atRisk = ends.count, completed = 0.0, mean = 0.0, events = 0
        var empirical: [PlotPoint] = [], ttt: [PlotPoint] = [], ratios: [(Double, Int)] = []
        let total = Double(histories.reduce(0) { $0 + $1.failures })
        for (index, event) in eventsAtTimes.enumerated() {
            if index.isMultiple(of: 256) { try cancellation() }
            while atRisk > 0, ends[ends.count - atRisk] < event.time {
                completed += ends[ends.count - atRisk] / unit
                atRisk -= 1
            }
            mean += Double(event.count) / Double(atRisk)
            empirical.append(PlotPoint(x: event.time, y: mean))
            let ratio = min(1, (completed + Double(atRisk) * (event.time / unit)) / exposure)
            events += event.count
            ttt.append(PlotPoint(x: Double(events) / total, y: ratio))
            ratios.append((ratio, event.count))
        }
        if histories.contains(where: { $0.stoppedOnFailure && $0.horizon == ends.last }), let last = ratios.popLast(), last.1 > 1 {
            ratios.append((last.0, last.1 - 1))
        }
        return PlotData(empirical: empirical, ttt: ttt, ratios: ratios)
    }

    private static func trend(_ histories: [History], ratios: [(time: Double, frequency: Int)], intervals: Bool) throws -> [Test] {
        func mil(_ name: String, _ statistic: Double, _ count: Int) throws -> Test {
            let df = 2 * count
            let tails = try ChiSquare.gammaTails(max(0, statistic) / 2, shape: Double(count))
            return Test(name: name, statistic: statistic, degrees: df, p: 2 * min(tails.lower, tails.upper))
        }
        if intervals {
            let total = ratios.reduce(0) { $0 + $1.frequency }
            guard total > 0 else { return [] }
            return [try mil("MIL-Hdbk-189", -2 * ratios.reduce(0) { $0 + Double($1.frequency) * log($1.time) }, total)]
        }
        let pooledCount = histories.reduce(0) { $0 + $1.conditionalCount }
        let pooledLog = histories.reduce(0) { $0 + $1.logRatios }
        let unit = histories.map(\.horizon).max() ?? 1
        var laplaceNumerator = 0.0, laplaceVariance = 0.0
        for history in histories {
            let end = history.horizon / unit
            let sum = history.rows.reduce(0.0) { $0 + ($1.retired ? 0 : $1.cost * ($1.time / unit)) }
            let count = Double(history.conditionalCount)
            laplaceNumerator += sum - (history.stoppedOnFailure ? end : 0) - count * end / 2
            laplaceVariance += count * end * end / 12
        }
        let multiple = histories.count > 1
        var tests: [Test] = []
        func normal(_ name: String, _ z: Double) -> Test { Test(name: name, statistic: z, degrees: nil, p: erfc(abs(z) / sqrt(2))) }
        if pooledCount > 0 {
            tests.append(try mil(multiple ? "MIL-Hdbk-189 · объединённый" : "MIL-Hdbk-189", 2 * pooledLog, pooledCount))
            tests.append(normal(multiple ? "Лаплас · объединённый" : "Лаплас", laplaceNumerator / sqrt(laplaceVariance)))
        }
        let n = ratios.reduce(0) { $0 + $1.frequency }
        guard n > 0 else { return tests }
        let count = Double(n)
        if multiple {
            tests.append(try mil("MIL-Hdbk-189 · TTT", -2 * ratios.reduce(0) { $0 + Double($1.frequency) * log($1.time) }, n))
            tests.append(normal("Лаплас · TTT", (ratios.reduce(0) { $0 + Double($1.frequency) * $1.time } - count / 2) / sqrt(count / 12)))
        }
        var position = 0.0, sum = 0.0
        for (ratio, frequency) in ratios {
            let weight = Double(frequency)
            if ratio == 1 {
                // Encode a saturated tail with a finite statistic so the report remains serializable.
                sum = -.greatestFiniteMagnitude
                break
            }
            sum += weight * ((2 * position + weight) * log(ratio) + (2 * (count - position) - weight) * log1p(-ratio))
            position += weight
        }
        let ad = max(0, -count - sum / count)
        tests.append(Test(name: "Андерсон — Дарлинг", statistic: ad, degrees: nil, p: andersonDarlingTail(ad, count: count)))
        return tests
    }

    private static func andersonDarlingTail(_ z: Double, count: Double) -> Double {
        guard z > 0 else { return 1 }
        if count == 1 { return 1 - sqrt(max(0, 1 - 4 * exp(-z - 1))) }
        guard z < 100 else { return 0 }
        // Marsaglia & Marsaglia (2004), doi:10.18637/jss.v009.i02.
        func polynomial(_ coefficients: [Double], at x: Double) -> Double {
            coefficients.reversed().reduce(0) { $0 * x + $1 }
        }
        let cdf = z < 2
            ? exp(-1.2337141 / z) / sqrt(z) * polynomial([2.00012, 0.247105, -0.0649821, 0.0347962, -0.011672, 0.00168691], at: z)
            : exp(-exp(polynomial([1.0776, -2.30695, 0.43424, -0.082433, 0.008056, -0.0003146], at: z)))
        let cutoff = 0.01265 + 0.1757 / count
        let correction: Double
        if cdf > 0.8 {
            correction = polynomial([-130.2137, 745.2337, -1705.091, 1950.646, -1116.360, 255.7844], at: cdf) / count
        } else if cdf < cutoff {
            let x = cdf / cutoff
            correction = sqrt(x) * (1 - x) * (49 * x - 102) * (0.0037 / (count * count) + 0.00078 / count + 0.00006) / count
        } else {
            correction = polynomial([-0.00022633, 6.54034, -14.6538, 14.458, -8.259, 1.91864], at: (cdf - cutoff) / (0.8 - cutoff))
                * (0.04213 + 0.01365 / count) / count
        }
        return min(1, max(0, 1 - cdf - correction))
    }

    private static func equality(_ groups: [[History]], intervals: Bool, options: Options) throws -> Test? {
        let df = groups.count - 1
        if let beta = options.fixedShape {
            let anchor = log(groups.flatMap { $0 }.map(\.horizon).max()!)
            let totals = groups.map { group in
                (Double(group.reduce(0) { $0 + $1.failures }), group.reduce(0.0) { $0 + exp(beta * (log($1.horizon) - anchor)) })
            }
            let total = totals.reduce(0) { $0 + $1.0 }, exposure = totals.reduce(0) { $0 + $1.1 }
            guard total > 0, totals.allSatisfy({ $0.1 > 0 }) else { return nil }
            let statistic = max(0, 2 * totals.reduce(0) { $0 + ($1.0 > 0 ? $1.0 * log($1.0 * exposure / ($1.1 * total)) : 0) })
            return Test(name: beta == 1 ? "Равенство средней наработки между отказами" : "Равенство масштабов",
                        statistic: statistic, degrees: df, p: try ChiSquare.survival(statistic, df: df))
        }
        guard !intervals else { return nil }
        let totals = groups.map { group in
            (Double(group.reduce(0) { $0 + $1.conditionalCount }), group.reduce(0.0) { $0 + $1.logRatios })
        }
        guard totals.allSatisfy({ $0.0 > 0 && $0.1 > 0 }) else { return nil }
        let count = totals.reduce(0) { $0 + $1.0 }, exposure = totals.reduce(0) { $0 + $1.1 }
        let correction = 1 + (totals.reduce(0) { $0 + 1 / $1.0 } - 1 / count) / (6 * Double(df))
        let statistic = max(0, 2 * (totals.reduce(0) { $0 + $1.0 * log($1.0 / $1.1) } - count * log(count / exposure)) / correction)
        return Test(name: "Равенство форм", statistic: statistic, degrees: df, p: try ChiSquare.survival(statistic, df: df))
    }

    private static let invalid = SigmaError.invalid("Проверьте времена и частоты отказов, интервалы, выбытие и настройки параметрической кривой.")
}
