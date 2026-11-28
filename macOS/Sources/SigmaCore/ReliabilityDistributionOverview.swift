import Foundation

public enum ReliabilityDistributionOverview {
    public static let title = "Обзор распределения времени до отказа"
    public static let intervalTitle = "Обзор распределения с интервальным цензурированием"
    public typealias Analysis = ReliabilityDistributionID

    public enum Mode: Codable, Equatable, Sendable {
        case parametric(Analysis.Model)
        case kaplanMeier
        case actuarial(Intervals)
        case turnbull
        case intervalActuarial

        public var name: String {
            switch self {
            case .parametric(let model): model.name
            case .kaplanMeier: "Каплан — Мейер"
            case .actuarial, .intervalActuarial: "Таблица дожития"
            case .turnbull: "Тёрнбулл"
            }
        }
    }

    public enum Intervals: Codable, Equatable, Sendable {
        case regular(end: Double, step: Double)
        case endpoints([Double])

        func boundaries() throws -> [Double] {
            switch self {
            case .regular(let end, let step):
                let count = max(1, ceil(end / step))
                guard end.isFinite, step.isFinite, end > 0, step > 0,
                      count >= 1, count <= Double(WorkbookReading.maxCells) else { throw badIntervals }
                let edges = (1...Int(count)).map { min(end, Double($0) * step) }
                return [0] + edges.filter { $0 < end } + [end]
            case .endpoints(let values):
                guard let first = values.first, let last = values.last, first >= 0, last > 0,
                      values.count <= WorkbookReading.maxCells, last.isFinite,
                      zip(values, values.dropFirst()).allSatisfy({ $0 < $1 }) else { throw badIntervals }
                return first == 0 ? values : [0] + values
            }
        }
    }

    public struct Reading: Codable, Equatable, Sendable {
        public let time: Double
        public let survival: Double
        public let density: Double?
        public let hazard: Double?
    }

    public struct RiskRow: Codable, Equatable, Sendable {
        public let start: Double
        public let end: Double?
        public let atRisk: Int
        public let failures: Int
        public let withdrawn: Int
        public let survival: Double
        public let standardError: Double
        public let lower: Double?
        public let upper: Double?
        public let hazard: Double?
    }

    public struct TurnbullRow: Codable, Equatable, Sendable {
        public let start: Double?
        public let end: Double?
        public let probability: Double
        public let probabilityError: Double?
        public let survival: Double
        public let standardError: Double?
        public let lower: Double?
        public let upper: Double?

        var valid: Bool {
            (start?.isFinite ?? true) && (end?.isFinite ?? true)
                && (start ?? -.infinity) <= (end ?? .infinity) && (start != nil || end != nil)
                && (0...1).contains(probability) && (0...1).contains(survival)
                && [standardError, probabilityError].compactMap { $0 }.allSatisfy { $0.isFinite && $0 >= 0 }
                && (lower.map { (0...survival).contains($0) } ?? true)
                && (upper.map { (survival...1).contains($0) } ?? true)
        }
    }

    public struct Sample: Codable, Equatable, Sendable {
        public let name: String
        public let failures: Int
        public let censored: Int
        public let missing: Int
        public let range: ClosedRange<Double>
        public let fit: Analysis.Sample?
        public let curve: [Reading]
        public let riskTable: [RiskRow]
        public let censoredPoints: [Analysis.Point]?
        public internal(set) var intervalCounts: IntervalReliability.Counts? = nil
        public internal(set) var turnbullTable: [TurnbullRow]? = nil
        public internal(set) var competingFits: [Analysis.Sample]? = nil

        public func evaluate(at time: Double) -> Reading? {
            if let model = fit?.candidates.first { return FittedCurve(model)?.reading(at: time) }
            if let competingFits {
                let curves = competingFits.compactMap { $0.candidates.first.flatMap(FittedCurve.init) }
                return combinedReading(curves, at: time)
            }
            guard time.isFinite, let turnbullTable, time <= range.upperBound else { return nil }
            let last = turnbullTable.last { ($0.end ?? .infinity) <= time }
            return Reading(time: time, survival: last?.survival ?? 1, density: nil, hazard: nil)
        }
        func quantile(_ probability: Double) -> Double? {
            fit?.candidates.first.flatMap(FittedCurve.init)?.quantile(probability)
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let mode: Mode
        public let inputs: [String]
        public let options: Analysis.Options
        public let samples: [Sample]

        public var reportTitle: String { samples.first?.intervalCounts == nil ? title : intervalTitle }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: reportTitle, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                        inputs: inputs, metrics: [], reliabilityDistributionOverview: self)
        }

        func validate() throws {
            guard options.valid, !inputs.isEmpty, !samples.isEmpty else { throw badResult }
            if case .actuarial(let intervals) = mode { _ = try intervals.boundaries() }
            if case .parametric(let model) = mode, options.models != [model] { throw badResult }
            for sample in samples {
                guard (0...WorkbookReading.maxCells).contains(sample.failures),
                      (0...(WorkbookReading.maxCells - sample.failures)).contains(sample.censored),
                      sample.failures + sample.censored > 0, sample.missing >= 0,
                      sample.range.lowerBound.isFinite, sample.range.upperBound.isFinite else { throw badResult }
                if let counts = sample.intervalCounts {
                    guard (0...sample.failures).contains(counts.exact),
                          (0...(sample.failures - counts.exact)).contains(counts.left),
                          counts.interval == sample.failures - counts.exact - counts.left,
                          counts.right == sample.censored else { throw badResult }
                }
                switch mode {
                case .parametric:
                    guard sample.riskTable.isEmpty, sample.turnbullTable == nil, sample.curve.allSatisfy({ point in
                              point.time.isFinite && (0...1).contains(point.survival)
                              && (point.density.map { $0 >= 0 && $0.isFinite } ?? true)
                              && (point.hazard.map { $0 >= 0 && $0.isFinite } ?? true)
                          }), sample.censoredPoints?.allSatisfy({
                              $0.time.isFinite && (0..<1).contains($0.probability) && $0.probability > 0
                          }) ?? true else { throw badResult }
                    if let fit = sample.fit {
                        guard sample.competingFits == nil, fit.name == sample.name, fit.failures == sample.failures,
                              fit.censored == sample.censored, fit.missing == sample.missing,
                              fit.intervalCounts == sample.intervalCounts else { throw badResult }
                        try Analysis.Result(options: options, inputs: inputs, samples: [fit]).validate()
                    } else {
                        guard sample.intervalCounts != nil, let components = sample.competingFits, !components.isEmpty,
                              Set(components.map(\.name)).count == components.count else { throw badResult }
                        for fit in components {
                            guard fit.candidates.count == 1, fit.candidates.first?.issue == nil, fit.intervalCounts != nil else {
                                throw badResult
                            }
                            var componentOptions = options
                            componentOptions.models = fit.candidates.map(\.model)
                            try Analysis.Result(options: componentOptions, inputs: inputs, samples: [fit]).validate()
                        }
                    }
                case .turnbull:
                    guard sample.intervalCounts != nil, sample.fit == nil, sample.competingFits == nil, sample.curve.isEmpty, sample.riskTable.isEmpty,
                          let table = sample.turnbullTable, !table.isEmpty, table.allSatisfy(\.valid),
                          abs(table.reduce(0.0) { $0 + $1.probability } - 1) < 1e-8,
                          zip(table, table.dropFirst()).allSatisfy({ lhs, rhs in
                              (lhs.end ?? .infinity) < (rhs.end ?? .infinity) && lhs.survival >= rhs.survival
                          }) else { throw badResult }
                case .kaplanMeier, .actuarial, .intervalActuarial:
                    guard (mode == .intervalActuarial) == (sample.intervalCounts != nil),
                          sample.fit == nil, sample.competingFits == nil, sample.curve.isEmpty, sample.turnbullTable == nil, !sample.riskTable.isEmpty,
                          sample.riskTable.allSatisfy({ row in
                              row.start.isFinite && (row.end.map { $0.isFinite && $0 >= row.start } ?? true)
                              && row.atRisk > 0 && (0...row.atRisk).contains(row.failures)
                              && (0...(row.atRisk - row.failures)).contains(row.withdrawn)
                              && (0...1).contains(row.survival) && row.standardError.isFinite && row.standardError >= 0
                              && (row.lower.map { (0...1).contains($0) } ?? true)
                              && (row.upper.map { (0...1).contains($0) } ?? true)
                              && (row.hazard.map { $0 >= 0 && $0.isFinite } ?? true)
                          }) else { throw badResult }
                }
            }
        }
    }

    private static let badIntervals = SigmaError.invalid("Укажите возрастающие границы интервалов или положительный шаг и конечное время.")
    private static let badResult = SigmaError.invalid("Повреждён отчёт обзора распределения времени до отказа.")

    public static func run(_ inputs: [Analysis.Input], by group: Column? = nil,
                           mode: Mode = .parametric(.weibull), options suppliedOptions: Analysis.Options = .init(),
                           showCensored: Bool = false, cancellation: () throws -> Void = {}) throws -> Result {
        let (names, data) = try Analysis.prepare(inputs, by: group, cancellation: cancellation)
        return try runPrepared(data, names: names, mode: mode, options: suppliedOptions, showCensored: showCensored,
                               cancellation: cancellation)
    }

    static func runPrepared(_ data: [Analysis.PreparedSample], names: [String], mode: Mode,
                            options suppliedOptions: Analysis.Options, showCensored: Bool, times: [Double]? = nil,
                            cancellation: () throws -> Void) throws -> Result {
        var options = suppliedOptions
        if case .parametric(let model) = mode { options.models = [model] }
        guard options.valid else { throw SigmaError.invalid("Проверьте распределение, уровень доверия и границы оси.") }
        let critical = -Statistics.normalQuantile((1 - options.confidence) / (options.confidenceSide == .twoSided ? 2 : 1))
        let intervals: [Double] = try {
            if case .actuarial(let scheme) = mode { return try scheme.boundaries() }
            return []
        }()
        let samples = try data.map { sample -> Sample in
            try cancellation()
            guard let first = sample.records.first?.time, let last = sample.records.last?.time else { throw badResult }
            let fit: Analysis.Sample?, curve: [Reading], table: [RiskRow], marks: [Analysis.Point]?
            switch mode {
            case .parametric:
                let analysis = try Analysis.fit(sample, options: options, times: times, cancellation: cancellation)
                fit = analysis
                table = []
                let model = analysis.candidates.first.flatMap(FittedCurve.init)
                curve = try readings(model, observed: first...last, options: options)
                marks = showCensored ? model.map { markers(sample, model: $0) } : nil
            case .kaplanMeier:
                fit = nil; curve = []; marks = nil
                table = try kaplanMeier(sample, critical: critical, side: options.confidenceSide, cancellation: cancellation)
            case .actuarial:
                fit = nil; curve = []; marks = nil
                table = try actuarial(sample, boundaries: intervals, critical: critical,
                                      side: options.confidenceSide, cancellation: cancellation)
            case .turnbull, .intervalActuarial:
                throw SigmaError.invalid("Укажите столбцы начала и конца интервалов.")
            }
            return Sample(name: sample.name, failures: sample.failures, censored: sample.censored,
                          missing: sample.missing, range: first...last, fit: fit, curve: curve,
                          riskTable: table, censoredPoints: marks)
        }
        return Result(mode: mode, inputs: names, options: options, samples: samples)
    }

    static func readings(_ model: FittedCurve?, observed: ClosedRange<Double>, options: Analysis.Options) throws -> [Reading] {
        guard let model else { return [] }
        return try readings(in: model.domain(observed: observed), options: options, at: model.reading)
    }

    static func readings(in extent: ClosedRange<Double>, options: Analysis.Options,
                         at reading: (Double) -> Reading?) throws -> [Reading] {
        let lower = options.xMinimum ?? extent.lowerBound, upper = options.xMaximum ?? extent.upperBound
        guard upper > lower, (upper - lower).isFinite else {
            throw SigmaError.invalid("Укажите границы графика, охватывающие часть наблюдаемого диапазона.")
        }
        return (0...200).compactMap { reading(lower + (upper - lower) * Double($0) / 200) }
    }

    static func combinedReading(_ curves: [FittedCurve], at time: Double) -> Reading? {
        guard !curves.isEmpty else { return nil }
        var survival = 1.0, hazard: Double? = 0
        for curve in curves {
            guard let part = curve.reading(at: time) else { return nil }
            survival *= part.survival
            if let a = hazard, let b = part.hazard, (a + b).isFinite { hazard = a + b }
            else { hazard = nil }
        }
        return Reading(time: time, survival: survival, density: hazard.map { survival * $0 }, hazard: hazard)
    }

    struct FittedCurve {
        let theta: Double
        let location: Double
        let scale: Double
        let family: EstimationTestPlan.Family
        let logarithmic: Bool
        let exponential: Bool

        init?(_ fit: Analysis.Candidate) {
            guard fit.issue == nil else { return nil }
            self.init(model: fit.model, parameters: fit.parameters)
        }

        init?(model: Analysis.Model, parameters: [Double]) {
            guard Analysis.models.contains(model) else { return nil }
            exponential = model == .exponential || model == .shiftedExponential
            let shifted = model.nested != nil
            guard parameters.count == (exponential ? 1 : 2) + (shifted ? 1 : 0),
                  parameters.allSatisfy(\.isFinite) else { return nil }
            let first = parameters[0]
            theta = shifted ? parameters[parameters.count - 1] : 0
            family = Analysis.family(model)
            logarithmic = Analysis.usesLogTime(model)
            if exponential {
                location = log(first); scale = 1
            } else {
                if model == .weibull || model == .shiftedWeibull {
                    location = log(parameters[1]); scale = 1 / first
                } else { location = first; scale = parameters[1] }
            }
            guard location.isFinite, scale > 0, scale.isFinite else { return nil }
        }

        func cumulativeHazard(at time: Double) -> Double {
            let elapsed = time - theta
            if logarithmic && elapsed <= 0 { return 0 }
            if exponential { return elapsed * exp(-location) }
            let z = ((logarithmic ? log(elapsed) : elapsed) - location) / scale
            if z == .infinity { return .infinity }
            return Analysis.terms(z, failure: false, family: family).0
        }

        func quantile(_ probability: Double) -> Double? {
            let transformed = location + scale * family.quantile(probability)
            let result = logarithmic ? theta + exp(transformed) : transformed
            return result.isFinite ? result : nil
        }

        func logSurvivalVariance(at time: Double, covariance: [[Double]]) -> Double? {
            let elapsed = time - theta
            if logarithmic && elapsed <= 0 { return 0 }
            let z = ((logarithmic ? log(elapsed) : elapsed) - location) / scale
            let hazard = Analysis.terms(z, failure: false, family: family).1
            if hazard == 0 { return 0 }
            let gradient = [hazard / scale, hazard * z, hazard / (scale * elapsed)]
            var variance = 0.0
            for i in covariance.indices {
                for j in covariance.indices { variance += gradient[i] * gradient[j] * covariance[i][j] }
            }
            return variance.isFinite && variance >= 0 ? variance : nil
        }

        func domain(observed: ClosedRange<Double>) -> ClosedRange<Double> {
            let y = location + scale * family.quantile(0.995)
            let right = logarithmic ? exp(y) + theta : y
            let low = min(logarithmic ? theta : 0, observed.lowerBound)
            let high = right.isFinite && (right - low).isFinite ? max(right, observed.upperBound) : observed.upperBound
            return low...high
        }

        func reading(at time: Double) -> Reading? {
            guard time.isFinite else { return nil }
            let elapsed = time - theta
            if logarithmic && elapsed <= 0 {
                let initial: Double? = if elapsed < 0 { 0 }
                    else if exponential { exp(-location) }
                    else if family == .extreme, scale > 1 { nil }
                    else if family == .extreme, scale == 1 { exp(-location) }
                    else if family == .logistic, scale > 1 { nil }
                    else if family == .logistic, scale == 1 { exp(-location) }
                    else { 0 }
                let finite = initial.flatMap { $0.isFinite ? $0 : nil }
                return Reading(time: time, survival: 1, density: finite, hazard: finite)
            }
            if exponential {
                let hazard = exp(-location)
                let survival = exp(-elapsed * hazard)
                return Reading(time: time, survival: survival, density: survival * hazard, hazard: hazard)
            }
            let transformed = logarithmic ? log(elapsed) : elapsed
            let z = (transformed - location) / scale
            let tail = Analysis.terms(z, failure: false, family: family)
            let survival = exp(-tail.0)
            guard (0...1).contains(survival) else { return nil }
            let jacobian = log(scale) + (logarithmic ? transformed : 0)
            let density = exp(-Analysis.terms(z, failure: true, family: family).0 - jacobian)
            let hazard = exp(log(tail.1) - jacobian)
            return Reading(time: time, survival: survival, density: density.isFinite ? density : nil,
                           hazard: hazard.isFinite ? hazard : nil)
        }
    }

    struct Survival {
        var remaining: Int
        var estimate = 1.0
        var greenwood = 0.0
        let critical: Double
        let side: Analysis.ConfidenceSide

        mutating func lifeInterval(start: Double, end: Double?, failures: Int, withdrawals: Int) -> RiskRow {
            let exposure = Double(remaining) - Double(withdrawals) / 2
            let q = Double(failures) / exposure
            let hazard = end.map { 2 * q / ((2 - q) * ($0 - start)) }.flatMap { $0.isFinite ? $0 : nil }
            return row(start: start, end: end, failures: failures, withdrawals: withdrawals, exposure: exposure, hazard: hazard)
        }

        mutating func row(start: Double, end: Double?, failures: Int, withdrawals: Int,
                          exposure: Double, hazard: Double?) -> RiskRow {
            if failures > 0 {
                let survivors = max(0, exposure - Double(failures))
                estimate *= survivors / exposure
                if survivors > 0 { greenwood += (Double(failures) / exposure) / survivors }
            }
            let error = estimate * sqrt(greenwood)
            let row = RiskRow(start: start, end: end, atRisk: remaining, failures: failures, withdrawn: withdrawals,
                              survival: estimate, standardError: error,
                              lower: side == .upper ? nil : max(0, estimate - critical * error),
                              upper: side == .lower ? nil : min(1, estimate + critical * error), hazard: hazard)
            remaining -= failures + withdrawals
            return row
        }
    }

    private static func kaplanMeier(_ sample: Analysis.PreparedSample, critical: Double, side: Analysis.ConfidenceSide,
                                    cancellation: () throws -> Void) throws -> [RiskRow] {
        let records = sample.records
        var survival = Survival(remaining: sample.failures + sample.censored, critical: critical, side: side)
        var output: [RiskRow] = []
        var offset = 0
        while offset < records.count {
            try cancellation()
            let time = records[offset].time
            var failures = 0, withdrawals = 0
            while offset < records.count, records[offset].time == time {
                let record = records[offset]
                if record.failure { failures += record.weight }
                else { withdrawals += record.weight }
                offset += 1
            }
            let hazard = failures > 0 ? 1 / Double(survival.remaining - failures + 1) : nil
            output.append(survival.row(start: time, end: time, failures: failures, withdrawals: withdrawals,
                                       exposure: Double(survival.remaining), hazard: hazard))
        }
        return output
    }

    private static func actuarial(_ sample: Analysis.PreparedSample, boundaries: [Double], critical: Double,
                                  side: Analysis.ConfidenceSide, cancellation: () throws -> Void) throws -> [RiskRow] {
        guard let first = sample.records.first?.time, first >= 0 else { throw badIntervals }
        var output: [RiskRow] = []
        var survival = Survival(remaining: sample.failures + sample.censored, critical: critical, side: side)
        var offset = 0, deferredFailures = 0
        func interval(_ start: Double, _ end: Double?) -> RiskRow {
            var failures = deferredFailures, withdrawals = 0
            deferredFailures = 0
            while offset < sample.records.count {
                let row = sample.records[offset]
                // At a boundary, group a failure with the next interval and a withdrawal with the preceding one.
                if let end, row.time > end { break }
                if row.failure, row.time == end { deferredFailures += row.weight }
                else if row.failure { failures += row.weight }
                else { withdrawals += row.weight }
                offset += 1
            }
            return survival.lifeInterval(start: start, end: end, failures: failures, withdrawals: withdrawals)
        }
        for (start, end) in zip(boundaries, boundaries.dropFirst()) {
            try cancellation()
            guard survival.remaining > 0 else { break }
            output.append(interval(start, end))
        }
        if let last = boundaries.last, survival.remaining > 0 {
            output.append(interval(last, nil))
        }
        return output
    }

    private static func markers(_ sample: Analysis.PreparedSample, model: FittedCurve) -> [Analysis.Point] {
        var previous: Double?
        return sample.records.compactMap { row in
            guard !row.failure, row.time != previous, let estimate = model.reading(at: row.time) else { return nil }
            previous = row.time
            let failure = 1 - estimate.survival
            return failure > 0 && failure < 1 ? Analysis.Point(time: row.time, probability: failure) : nil
        }
    }
}
