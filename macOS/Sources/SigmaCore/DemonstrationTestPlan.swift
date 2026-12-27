import Foundation

public enum DemonstrationTestPlan {
    public static let title = "Демонстрационный план испытаний"
    private static let maximumCount = Int(Int32.max)
    private static let curveSteps = 100

    public enum Distribution: String, CaseIterable, Codable, Sendable {
        case weibull = "WEIBULL", exponential = "EXPONENTIAL", smallestExtreme = "SEXTREMEVALUE"
        case normal = "NORMAL", lognormal = "LNORMAL", logistic = "LOGISTIC", loglogistic = "LLOGISTIC"

        public var title: String { capability?.title ?? "Нормальное" }
        public var usesRatio: Bool { usesScale || usesLogLocation }
        public var parameterTitle: String {
            if usesScale { return "Масштаб" }
            return usesLogLocation ? "Логарифмическое положение" : "Параметр положения"
        }

        fileprivate var usesScale: Bool { self == .weibull || self == .exponential }
        fileprivate var usesLogLocation: Bool { self == .lognormal || self == .loglogistic }
        private var capability: CapabilityDistribution? { CapabilityDistribution(rawValue: rawValue) }

        private func fit(_ parameter: Double, assumed: Double) -> CapabilityDistribution.Fit? {
            guard let capability else { return nil }
            switch self {
            case .weibull: return .init(capability, [assumed, parameter])
            case .exponential: return .init(capability, [parameter])
            default: return .init(capability, [parameter, assumed])
            }
        }

        fileprivate func tails(_ time: Double, parameter: Double, assumed: Double) throws -> (lower: Double, upper: Double) {
            if let fitted = fit(parameter, assumed: assumed) { return try fitted.tails(time) }
            let z = (time - parameter) / assumed / sqrt(2)
            return (erfc(-z) / 2, erfc(z) / 2)
        }

        fileprivate func quantile(_ p: Double, parameter: Double, assumed: Double) throws -> Double {
            if let fitted = fit(parameter, assumed: assumed) { return try fitted.quantile(p) }
            return parameter + assumed * Statistics.normalQuantile(p)
        }

        fileprivate func parameter(for goal: Goal, assumed: Double) throws -> Double {
            let parameter: Double
            switch goal {
            case .parameter(let target):
                parameter = target
            case .meanTime(let mean):
                guard mean > 0, mean.isFinite else { throw DemonstrationTestPlan.invalidGoal }
                switch self {
                case .weibull: parameter = exp(log(mean) - lgamma(1 + 1 / assumed))
                case .smallestExtreme: parameter = mean + 0.5772156649015329 * assumed
                case .lognormal: parameter = log(mean) - assumed * assumed / 2
                case .loglogistic:
                    guard assumed < 1 else {
                        throw SigmaError.invalid("Для логлогистического распределения MTTF конечна при масштабе меньше 1.")
                    }
                    let angle = Double.pi * assumed
                    parameter = log(mean) - log(angle / sin(angle))
                default: parameter = mean
                }
            case let .percentile(probability, time):
                guard probability > 0, probability < 1 else { throw DemonstrationTestPlan.invalidGoal }
                parameter = try parameterAt(time: time, failure: probability, survival: 1 - probability, assumed: assumed)
            case let .reliability(probability, time):
                guard probability > 0, probability < 1 else { throw DemonstrationTestPlan.invalidGoal }
                parameter = try parameterAt(time: time, failure: 1 - probability, survival: probability, assumed: assumed)
            }
            guard parameter.isFinite, !usesScale || parameter > 0 else { throw DemonstrationTestPlan.invalidGoal }
            return parameter
        }

        private func parameterAt(time: Double, failure: Double, survival: Double, assumed: Double) throws -> Double {
            guard time > 0, time.isFinite else { throw DemonstrationTestPlan.invalidGoal }
            switch self {
            case .weibull, .exponential:
                let logSurvival = failure < 0.5 ? log1p(-failure) : log(survival)
                return exp(log(time) - log(-logSurvival) / (self == .weibull ? assumed : 1))
            case .lognormal:
                let z = failure <= 0.5 ? Statistics.normalQuantile(failure) : -Statistics.normalQuantile(survival)
                return log(time) - assumed * z
            case .loglogistic:
                return log(time) - assumed * (log(failure) - log(survival))
            case .normal:
                let z = failure <= 0.5 ? Statistics.normalQuantile(failure) : -Statistics.normalQuantile(survival)
                return time - assumed * z
            case .logistic:
                return time - assumed * (log(failure) - log(survival))
            case .smallestExtreme:
                let logSurvival = failure < 0.5 ? log1p(-failure) : log(survival)
                return time - assumed * log(-logSurvival)
            }
        }
    }

    public enum Goal: Codable, Equatable, Sendable {
        case parameter(Double)
        case percentile(probability: Double, time: Double)
        case reliability(probability: Double, time: Double)
        case meanTime(Double)
    }

    public enum Request: Codable, Equatable, Sendable {
        case sampleSizes([Int])
        case testingTimes([Double])

        fileprivate var count: Int {
            switch self {
            case .sampleSizes(let sizes): sizes.count
            case .testingTimes(let times): times.count
            }
        }
    }

    public struct Options: Codable, Equatable, Sendable {
        public var distribution: Distribution = .weibull
        public var assumedParameter = 1.0
        public var confidence = 0.95
        public var showGraph = false
        public var overlayFailures = false
        public var xMinimum: Double?
        public var xMaximum: Double?

        public init() {}
    }

    public struct Point: Codable, Equatable, Sendable {
        public let improvement: Double
        public let passing: Double
    }

    public enum Unavailable: String, Codable, Equatable, Sendable {
        case tooFewUnits, nonpositiveDuration, beyondNumericRange

        public var title: String {
            switch self {
            case .tooFewUnits: "Объём должен превышать число допустимых отказов"
            case .nonpositiveDuration: "Расчётное время неположительно"
            case .beyondNumericRange: "Результат вне диапазона расчёта"
            }
        }
    }

    public struct Row: Codable, Equatable, Sendable {
        public let maxFailures: Int
        public let sampleSize: Int?
        public let time: Double?
        public let confidence: Double?
        public let unavailable: Unavailable?
        public let curve: [Point]
    }

    public struct Result: Codable, Equatable, Sendable {
        public let goal: Goal
        public let request: Request
        public let options: Options
        public let targetParameter: Double
        public let rows: [Row]

        public var graphDomain: ClosedRange<Double> {
            (try? DemonstrationTestPlan.bounds(goal, options)) ?? 0...1
        }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: DemonstrationTestPlan.title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: [], metrics: [], demonstrationTestPlan: self)
        }

        func validate() throws {
            let target = try DemonstrationTestPlan.targetParameter(goal, options: options)
            let graphBounds = try DemonstrationTestPlan.bounds(goal, options)
            guard targetParameter.isFinite,
                  abs(targetParameter - target) <= max(abs(target), 1) * 1e-12,
                  request.count > 0, !rows.isEmpty, rows.count.isMultiple(of: request.count),
                  rows.count <= DemonstrationTestPlan.rowLimit(options),
                  rows.allSatisfy({ row in
                      (0..<maximumCount).contains(row.maxFailures)
                      && (row.sampleSize.map { (1...maximumCount).contains($0) } ?? true)
                      && (row.time.map { $0 > 0 && $0.isFinite } ?? true)
                      && (row.confidence.map { (0...1).contains($0) } ?? true)
                      && (row.unavailable != nil || (row.sampleSize ?? 0) > row.maxFailures && row.time != nil && row.confidence != nil)
                      && (row.curve.isEmpty || options.showGraph && row.unavailable == nil
                          && row.curve.count <= curveSteps + 3)
                      && row.curve.allSatisfy({
                          graphBounds.contains($0.improvement) && (0...1).contains($0.passing)
                      })
                  }) else { throw SigmaError.invalid("Повреждён демонстрационный план испытаний.") }
        }
    }

    private static let invalidGoal = SigmaError.invalid("Проверьте целевой параметр, время и вероятность для испытания.")

    private static func rowLimit(_ options: Options) -> Int {
        WorkbookReading.maxCells / (options.showGraph ? 2 * (curveSteps + 3) + 4 : 4)
    }

    public static func run(goal: Goal, maxFailures: [Int], request: Request, options: Options = Options(),
                           cancellation: () throws -> Void = {}) throws -> Result {
        let target = try targetParameter(goal, options: options)
        let graphBounds = try bounds(goal, options)
        guard !maxFailures.isEmpty, maxFailures.allSatisfy({ (0..<maximumCount).contains($0) }),
              request.count > 0, request.count <= rowLimit(options) / maxFailures.count else {
            throw SigmaError.invalid("Проверьте число допустимых отказов и число вариантов испытания.")
        }
        switch request {
        case .sampleSizes(let sizes):
            guard sizes.allSatisfy({ (1...maximumCount).contains($0) }) else {
                throw SigmaError.invalid("Введите положительные целые объёмы выборки.")
            }
        case .testingTimes(let times):
            guard times.allSatisfy({ $0 > 0 && $0.isFinite }) else {
                throw SigmaError.invalid("Введите положительное время испытания.")
            }
        }

        var rows: [Row] = []
        for failures in maxFailures {
            for index in 0..<request.count {
                try cancellation()
                let estimate: (Int?, Double?, Unavailable?)
                switch request {
                case .sampleSizes(let sizes):
                    let size = sizes[index]
                    if size <= failures {
                        estimate = (size, nil, .tooFewUnits)
                    } else {
                        let critical = try criticalFailureProbability(size: size, failures: failures, alpha: 1 - options.confidence)
                        let time = try options.distribution.quantile(critical, parameter: target, assumed: options.assumedParameter)
                        if !time.isFinite { estimate = (size, nil, .beyondNumericRange) }
                        else if time <= 0 { estimate = (size, nil, .nonpositiveDuration) }
                        else { estimate = (size, time, nil) }
                    }
                case .testingTimes(let times):
                    let time = times[index]
                    let tails = try options.distribution.tails(time, parameter: target, assumed: options.assumedParameter)
                    let size = try minimumSize(failures: failures, tails: tails, alpha: 1 - options.confidence)
                    estimate = (size, time, size == nil ? .beyondNumericRange : nil)
                }

                var actual: Double?, curve: [Point] = []
                if let size = estimate.0, let time = estimate.1 {
                    let tails = try options.distribution.tails(time, parameter: target, assumed: options.assumedParameter)
                    actual = 1 - (try passing(size: size, failures: failures, tails: tails))
                    if options.showGraph {
                        curve = try graph(size: size, failures: failures, time: time, target: target,
                                          goal: goal, range: graphBounds, options: options)
                    }
                }
                rows.append(Row(maxFailures: failures, sampleSize: estimate.0, time: estimate.1,
                                confidence: actual, unavailable: estimate.2, curve: curve))
            }
        }
        return Result(goal: goal, request: request, options: options, targetParameter: target, rows: rows)
    }

    private static func targetParameter(_ goal: Goal, options: Options) throws -> Double {
        guard options.confidence > 0, options.confidence < 1,
              options.assumedParameter > 0, options.assumedParameter.isFinite else {
            throw SigmaError.invalid("Укажите положительный параметр распределения и уровень доверия между 0 и 1.")
        }
        return try options.distribution.parameter(for: goal, assumed: options.assumedParameter)
    }

    private static func bounds(_ goal: Goal, _ options: Options) throws -> ClosedRange<Double> {
        guard options.showGraph else { return 0...1 }
        let usesRatio = options.distribution.usesRatio
        let defaultLow: Double, defaultHigh: Double
        if case .reliability(let probability, _) = goal {
            defaultLow = usesRatio ? 1 : 0
            defaultHigh = usesRatio ? 1 / probability : 1 - probability
        } else {
            defaultLow = 0
            defaultHigh = usesRatio ? 10 : 4 * options.assumedParameter
        }
        let low = options.xMinimum ?? defaultLow
        let high = options.xMaximum ?? defaultHigh
        guard low.isFinite, high.isFinite, (high - low).isFinite, high > low,
              !usesRatio || low >= 0 else {
            throw SigmaError.invalid("Проверьте границы оси улучшения. Отношение не может быть отрицательным.")
        }
        return low...high
    }

    private static func passing(size n: Int, failures m: Int, tails: (lower: Double, upper: Double)) throws -> Double {
        if m >= n || tails.lower <= 0 { return 1 }
        if tails.upper <= 0 { return 0 }
        if m == 0 {
            let logSurvival = tails.lower <= 0.5 ? log1p(-tails.lower) : log(tails.upper)
            return exp(Double(n) * logSurvival)
        }
        if tails.lower <= Double(m + 1) / Double(n + 1) {
            return 1 - (try ToleranceFactors.betaProbability(tails.lower, a: m + 1, b: n - m))
        }
        return try ToleranceFactors.betaProbability(tails.upper, a: n - m, b: m + 1)
    }

    private static func criticalFailureProbability(size: Int, failures: Int, alpha: Double) throws -> Double {
        if failures == 0 { return -expm1(log(alpha) / Double(size)) }
        var low = 0.0, high = 1.0
        for _ in 0..<72 {
            let p = low + (high - low) / 2
            if try passing(size: size, failures: failures, tails: (p, 1 - p)) > alpha { low = p }
            else { high = p }
        }
        return low + (high - low) / 2
    }

    private static func minimumSize(failures: Int, tails: (lower: Double, upper: Double), alpha: Double) throws -> Int? {
        if tails.lower <= 0 { return nil }
        let limit = alpha + 8 * alpha.ulp
        var low = failures + 1, high = low
        while try passing(size: high, failures: failures, tails: tails) > limit {
            if high == maximumCount { return nil }
            low = high + 1
            high = min(maximumCount, high * 2)
        }
        // Keep the first integer for which the chance of passing under the goal is at most alpha.
        while low < high {
            let mid = low + (high - low) / 2
            if try passing(size: mid, failures: failures, tails: tails) > limit { low = mid + 1 }
            else { high = mid }
        }
        return high
    }

    private static func graph(size: Int, failures: Int, time: Double, target: Double,
                              goal: Goal, range: ClosedRange<Double>, options: Options) throws -> [Point] {
        let distribution = options.distribution
        let baseline = distribution.usesRatio ? 1.0 : 0
        var low = range.lowerBound, high = range.upperBound
        if case .reliability(let probability, _) = goal {
            low = max(low, distribution.usesRatio ? 0 : -probability)
            high = min(high, distribution.usesRatio ? 1 / probability : 1 - probability)
        }
        guard low < high else { return [] }
        let width = high - low
        var points = Set((0..<curveSteps).map { low + width * (Double($0) / Double(curveSteps)) })
        points.insert(high)
        if (low...high).contains(baseline) { points.insert(baseline) }
        return try points.sorted().map { x in
            let parameter: Double
            if case .reliability(let probability, let goalTime) = goal {
                let reliability = distribution.usesRatio ? probability * x : probability + x
                if reliability <= 0 { return Point(improvement: x, passing: 0) }
                if reliability >= 1 { return Point(improvement: x, passing: 1) }
                parameter = try distribution.parameter(for: .reliability(probability: reliability, time: goalTime),
                                                       assumed: options.assumedParameter)
            } else {
                if distribution.usesRatio, x == 0 { return Point(improvement: x, passing: 0) }
                parameter = distribution.usesScale ? target * x : target + (distribution.usesRatio ? log(x) : x)
            }
            let tails = try distribution.tails(time, parameter: parameter, assumed: options.assumedParameter)
            return Point(improvement: x, passing: try passing(size: size, failures: failures, tails: tails))
        }
    }
}

extension DemonstrationTestPlan.Result {
    var exportTables: [MinitabProjectTable] {
        var settings: [[Cell]] = [
            [.text("Распределение"), .text(options.distribution.title)],
            [.text(options.distribution.parameterTitle), .number(targetParameter)],
            [.text("Целевое доверие, %"), .number(100 * options.confidence)]
        ]
        if options.distribution != .exponential {
            settings.append([.text(options.distribution == .weibull ? "Форма" : "Масштаб"), .number(options.assumedParameter)])
        }
        switch goal {
        case .parameter: break
        case .meanTime(let value): settings.append([.text("Целевое MTTF"), .number(value)])
        case .percentile(let p, let time):
            settings += [[.text("Целевой процентиль, %"), .number(p * 100)], [.text("Время"), .number(time)]]
        case .reliability(let p, let time):
            settings += [[.text("Целевая надёжность, %"), .number(p * 100)], [.text("Время"), .number(time)]]
        }
        let title: String
        switch request {
        case .sampleSizes: title = "Необходимое время испытаний"
        case .testingTimes: title = "Необходимый объём выборки"
        }
        let headers = ["Допустимо отказов", "Объём выборки", "Время на изделие", "Достигнутое доверие, %", "Примечание"]
        let values = rows.map { row -> [Cell] in
            [.number(Double(row.maxFailures)), row.sampleSize.map { .number(Double($0)) } ?? .missing,
             row.time.map(Cell.number) ?? .missing, row.confidence.map { .number(100 * $0) } ?? .missing,
             row.unavailable.map { .text($0.title) } ?? .missing]
        }
        return [.init(section: nil, title: "Условия испытаний", headers: ["Показатель", "Значение"], rows: settings),
                .init(section: nil, title: title, headers: headers, rows: values)]
    }
}
